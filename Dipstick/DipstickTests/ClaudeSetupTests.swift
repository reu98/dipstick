import Foundation
import Testing

struct ClaudeSetupTests {
    private let files = FileManager.default

    /// Directories with a space and a quote in their names, and a stand-in for the helper.
    private struct Sandbox {
        let directory: TemporaryDirectory
        var setup: ClaudeSetup

        init(settings: String? = nil) throws {
            directory = try TemporaryDirectory()
            let config = directory.url.appending(path: "config")
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            try directory.script("helper", "echo helper ran")
            setup = ClaudeSetup(
                configDirectory: config,
                dataDirectory: directory.url.appending(path: "Application Support/it's Dipstick"),
                bundledHelper: directory.url.appending(path: "helper"),
                unlistedDirectory: directory.url.appending(path: "unlisted")
            )
            if let settings { try write(settings) }
        }

        var settings: URL { setup.configDirectory.appending(path: "settings.json") }
        var backup: URL { setup.configDirectory.appending(path: "settings.json.dipstick.bak") }
        var record: URL { setup.dataDirectory.appending(path: "claude-setup.json") }
        var helper: URL { setup.dataDirectory.appending(path: "claude-statusline") }

        func write(_ text: String, to url: URL? = nil) throws { try Data(text.utf8).write(to: url ?? settings) }
        func text(_ url: URL? = nil) throws -> String { try String(contentsOf: url ?? settings, encoding: .utf8) }
        func object(_ url: URL? = nil) throws -> NSDictionary {
            try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url ?? settings)) as? NSDictionary)
        }
        func mode(_ url: URL) throws -> Int {
            try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
        }
        /// The previous status line saved for this configuration directory.
        func entry() throws -> NSDictionary {
            let name = String(try #require(setup.command.split(separator: " ").last))
            return try #require(try object(record)[name] as? NSDictionary)
        }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        func remove() { directory.remove() }

        var ours: [String: String] { ["type": "command", "command": setup.command] }
    }

    private static let sample = "{\n  \"model\": \"x\",\n  \"statusLine\": {\"type\": \"command\", \"command\": \"echo mine\"}\n}\n"

    private func message(_ work: () throws -> Void) -> String? {
        do { try work() } catch { return error.localizedDescription }
        return nil
    }

    @Test func installChangesOnlyTheStatusLine() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: box.settings.path)
        try box.write("older", to: box.backup)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: box.backup.path)
        #expect(!box.setup.isInPlace)
        try box.setup.install()
        #expect(box.setup.isInPlace)
        #expect(try box.text() == Self.sample.replacingOccurrences(of: "\"echo mine\"", with: "\"\(box.setup.command.replacingOccurrences(of: #"\"#, with: #"\\"#))\""))
        #expect(try box.mode(box.settings) == 0o640)
        #expect(try box.text(box.backup) == Self.sample)
        #expect(try box.mode(box.backup) == 0o600)
        #expect(try box.entry() == ["statusLine": ["type": "command", "command": "echo mine"]])
        #expect(try box.mode(box.record) == 0o600)
        #expect(try Data(contentsOf: box.helper) == Data(contentsOf: box.setup.bundledHelper))
        #expect(try box.mode(box.helper) == 0o755)
    }

    @Test func aLinkStaysALink() throws {
        let box = try Sandbox()
        defer { box.remove() }
        let target = box.directory.url.appending(path: "real.json")
        try box.write("{}", to: target)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        try files.createSymbolicLink(at: box.settings, withDestinationURL: target)
        try box.setup.install()
        #expect(try box.mode(box.backup) == 0o600)
        #expect(try box.text(box.backup) == "{}")
        #expect(try box.mode(target) == 0o644)
        #expect(try files.destinationOfSymbolicLink(atPath: box.settings.path) == target.path)
        #expect(try box.object(target)["statusLine"] as? [String: String] == box.ours)
    }

    @Test func noPreviousValueGivesAnEmptyRecord() throws {
        let box = try Sandbox(settings: "{\"a\":1}")
        defer { box.remove() }
        try box.setup.install()
        #expect(try box.entry() == [:])
        #expect(try box.object()["a"] as? Int == 1)
        #expect(try box.object()["statusLine"] as? [String: String] == box.ours)
    }

    @Test func aMissingSettingsFileIsCreatedWithoutABackup() throws {
        let box = try Sandbox()
        defer { box.remove() }
        try box.setup.install()
        #expect(try box.object() == ["statusLine": box.ours])
        #expect(!box.exists(box.backup))
        #expect(try box.entry() == [:])
    }

    @Test func theCommandRunsInTheShell() throws {
        let box = try Sandbox()
        defer { box.remove() }
        try box.setup.install()
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", box.setup.command]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(String(decoding: data, as: UTF8.self) == "helper ran\n")
    }

    @Test func aSecondInstallDoesNothing() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.install()
        let installed = try box.text(), record = try box.text(box.record)
        try box.write("older", to: box.backup)
        try box.setup.install()
        #expect(try box.text() == installed)
        #expect(try box.text(box.record) == record)
        #expect(try box.text(box.backup) == "older")
    }

    @Test func aMissingConfigurationDirectory() throws {
        var box = try Sandbox()
        defer { box.remove() }
        box.setup.configDirectory = box.directory.url.appending(path: "none")
        #expect(message { try box.setup.install() } == "Claude Code's folder was not found. Open Claude Code once, then try again.")
        #expect(!box.exists(box.setup.configDirectory))
        #expect(!box.exists(box.setup.dataDirectory))
    }

    @Test(arguments: [
        "{\"a\":1,}", "// x\n{}", "[]", #"{"statusLine":1,"statusLine":2}"#,
        #"{"statusLine":{"type":"command","command":"a","command":"b"}}"#,
    ]) func aRefusedFileIsLeftAlone(settings: String) throws {
        let box = try Sandbox(settings: settings)
        defer { box.remove() }
        #expect(message { try box.setup.install() } == "\(box.settings.path) is not valid JSON, so nothing was changed.")
        #expect(try box.text() == settings)
        #expect(!box.exists(box.backup))
        #expect(!box.exists(box.setup.dataDirectory))
    }

    @Test func anUnreadableFileIsLeftAlone() throws {
        let box = try Sandbox(settings: "{}")
        defer { box.remove() }
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: box.settings.path)
        #expect(message { try box.setup.install() } != nil)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: box.settings.path)
        #expect(try box.text() == "{}")
        #expect(!box.exists(box.setup.dataDirectory))
    }

    @Test func aHelperThatCannotBeCopied() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try files.removeItem(at: box.setup.bundledHelper)
        #expect(message { try box.setup.install() } != nil)
        #expect(try box.text() == Self.sample)
    }

    @Test(arguments: [Self.sample, nil]) func aFileChangedMeanwhileIsLeftAlone(settings: String?) throws {
        let box = try Sandbox(settings: settings)
        defer { box.remove() }
        #expect(message { try box.setup.install(beforeWrite: { try box.write("{\"new\":1}") }) }
            == "\(box.settings.path) changed during setup. Try again.")
        #expect(try box.text() == "{\"new\":1}")
    }

    @Test func theHelperIsRefreshedOnlyWhenInPlace() throws {
        let box = try Sandbox(settings: "{}")
        defer { box.remove() }
        try box.setup.refreshHelper()
        #expect(!box.exists(box.setup.dataDirectory))
        try box.setup.install()
        try box.write("different", to: box.helper)
        try box.setup.refreshHelper()
        #expect(try Data(contentsOf: box.helper) == Data(contentsOf: box.setup.bundledHelper))
        try files.removeItem(at: box.helper)
        try box.setup.refreshHelper()
        #expect(try box.mode(box.helper) == 0o755)
    }

    @Test func otherStatusLineOptionsStay() throws {
        let settings = #"{"statusLine":{"padding":2,"type":"command","refreshInterval":5,"command":"echo mine","new":[1]}}"#
        let box = try Sandbox(settings: settings)
        defer { box.remove() }
        try box.setup.install()
        let command = try String(decoding: JSONEncoder.plain.encode(box.setup.command), as: UTF8.self)
        #expect(try box.text() == settings.replacingOccurrences(of: #""echo mine""#, with: command))
    }

    @Test(arguments: ["null", "\"text\"", "{}", #"{"type":"command"}"#, #"{"type":"command","command":1}"#, #"{"type":"x","command":"a","padding":1}"#])
    func anUnusableStatusLineIsRecordedAndReplaced(previous: String) throws {
        let box = try Sandbox(settings: "{\"statusLine\":\(previous)}")
        defer { box.remove() }
        try box.setup.install()
        #expect(try box.object()["statusLine"] as? [String: String] == box.ours)
        #expect(try box.text(box.record).hasSuffix(":{\"statusLine\":\(previous)}}"))
    }

    @Test func aStatusLineChangedByHandIsRecordedByTheNextInstall() throws {
        let box = try Sandbox(settings: "{}")
        defer { box.remove() }
        try box.setup.install()
        try box.write(#"{"statusLine":{"type":"command","command":"echo hand"}}"#)
        #expect(!box.setup.isInPlace)
        try box.setup.install()
        #expect(try box.entry() == ["statusLine": ["type": "command", "command": "echo hand"]])
    }

    @Test(arguments: JSONObjectTextTests.samples, [nil, #"{"type": "command", "command": "echo mine", "padding": 2}"#, "7"])
    func installThenRemoveGivesIdenticalBytes(sample: String, previous: String?) throws {
        var object = try JSONObjectText(Data(sample.utf8))
        if let previous { try object.set("statusLine", to: Data(previous.utf8)) }
        let settings = String(decoding: object.data, as: UTF8.self)
        let box = try Sandbox()
        defer { box.remove() }
        let target = box.directory.url.appending(path: "real.json")
        try box.write(settings, to: target)
        try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: target.path)
        try files.createSymbolicLink(at: box.settings, withDestinationURL: target)
        try box.setup.install()
        try box.setup.remove()
        #expect(try box.text(target) == settings)
        #expect(try box.mode(target) == 0o640)
        #expect(try files.destinationOfSymbolicLink(atPath: box.settings.path) == target.path)
    }

    @Test func removalKeepsLaterSettingsAndTheSavedFiles() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.install()
        let saved = box.setup.dataDirectory.appending(path: "claude.json")
        try box.write("saved", to: saved)
        let line = try #require(try JSONObjectText(Data(box.text().utf8)).value(of: "statusLine"))
        try box.write("{\"added\": true, \"statusLine\": \(String(decoding: line, as: UTF8.self)), \"model\": \"y\"}")
        try box.setup.remove()
        #expect(try box.text() == #"{"added": true, "statusLine": {"type": "command", "command": "echo mine"}, "model": "y"}"#)
        #expect(!box.exists(box.helper))
        #expect([box.backup, box.record, saved].allSatisfy(box.exists))
    }

    @Test func removingFromACreatedFileLeavesAnEmptyObject() throws {
        let box = try Sandbox()
        defer { box.remove() }
        try box.setup.install()
        try box.setup.remove()
        #expect(try box.object() == [:])
    }

    @Test(arguments: [nil, "not json", "[]"]) func removalWithoutARecord(record: String?) throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.install()
        let installed = try box.text()
        if let record { try box.write(record, to: box.record) } else { try files.removeItem(at: box.record) }
        #expect(message { try box.setup.remove() }
            == "The previous status line is unknown, so nothing was changed. See \(box.backup.path).")
        #expect(try box.text() == installed)
        #expect(box.exists(box.helper))
    }

    @Test func removalFromARefusedFile() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.install()
        try box.write("{,}")
        #expect(message { try box.setup.remove() } == "\(box.settings.path) is not valid JSON, so nothing was changed.")
        #expect(try box.text() == "{,}")
        #expect(box.exists(box.helper))
    }

    @Test func removalFromAFileChangedMeanwhile() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.install()
        #expect(message { try box.setup.remove(beforeWrite: { try box.write("{}") }) }
            == "\(box.settings.path) changed during setup. Try again.")
        #expect(try box.text() == "{}")
        #expect(box.exists(box.helper))
    }

    @Test func eachDirectoryKeepsItsOwnPreviousStatusLine() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        var other = box
        other.setup.configDirectory = box.directory.url.appending(path: "it's $HOME; é%20")
        try files.createDirectory(at: other.setup.configDirectory, withIntermediateDirectories: true)
        let otherSettings = Self.sample.replacingOccurrences(of: "echo mine", with: "echo other")
        try other.write(otherSettings)

        try box.setup.install()
        try other.setup.install()
        #expect(try box.entry() == ["statusLine": ["type": "command", "command": "echo mine"]])
        #expect(try other.entry() == ["statusLine": ["type": "command", "command": "echo other"]])
        try other.setup.remove()
        #expect(try other.text() == otherSettings)
        #expect(box.setup.isInPlace)
        #expect(box.exists(box.helper))
        try box.setup.remove()
        #expect(try box.text() == Self.sample)
        #expect(!box.exists(box.helper))
    }

    @Test func theHelperStaysWhileOtherSettingsCannotBeRead() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try files.createDirectory(at: box.setup.unlistedDirectory, withIntermediateDirectories: true)
        try box.write("{,}", to: box.setup.unlistedDirectory.appending(path: "settings.json"))
        try box.setup.install()
        try box.setup.remove()
        #expect(box.exists(box.helper))
    }

    @Test func aSetupWithoutADirectoryNameStillWorks() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        var old = box
        old.setup.configDirectory = box.setup.unlistedDirectory
        try files.createDirectory(at: old.setup.configDirectory, withIntermediateDirectories: true)
        try files.createDirectory(at: box.setup.dataDirectory, withIntermediateDirectories: true)
        let command = String(box.setup.command.prefix(upTo: try #require(box.setup.command.range(of: " /", options: .backwards)).lowerBound))
        try JSONSerialization.data(withJSONObject: ["statusLine": ["type": "command", "command": command]]).write(to: old.settings)
        try box.write(#"{"statusLine":{"type":"command","command":"echo old"}}"#, to: box.record)
        #expect(old.setup.isInPlace)

        try box.setup.install()
        try box.setup.remove()
        #expect(box.exists(box.helper))
        try old.setup.remove()
        #expect(try old.object() == ["statusLine": ["type": "command", "command": "echo old"]])
        #expect(!box.exists(box.helper))
    }

    @Test func removalWhenNotInPlaceDoesNothing() throws {
        let box = try Sandbox(settings: Self.sample)
        defer { box.remove() }
        try box.setup.remove()
        #expect(try box.text() == Self.sample)
        #expect(!box.exists(box.setup.dataDirectory))
    }
}

private extension JSONEncoder {
    static var plain: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }
}
