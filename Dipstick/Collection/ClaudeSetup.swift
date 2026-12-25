import Foundation

/// Points Claude Code's `statusLine` at a copy of the helper, and puts back what was there.
///
/// Errors never carry file content: a status line command may contain private values.
nonisolated struct ClaudeSetup: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    var configDirectory: URL
    let dataDirectory: URL
    let bundledHelper: URL
    /// Its setup may be from before commands named their directory, so the record does not list it.
    var unlistedDirectory = defaultConfigDirectory

    static var defaultConfigDirectory: URL { .homeDirectory.appending(path: ".claude") }

    static var standard: ClaudeSetup {
        ClaudeSetup(
            configDirectory: defaultConfigDirectory,
            dataDirectory: .applicationSupportDirectory.appending(path: "Dipstick"),
            bundledHelper: Bundle.main.url(forAuxiliaryExecutable: "claude-statusline")
                ?? Bundle.main.bundleURL.appending(path: "Contents/MacOS/claude-statusline")
        )
    }

    var settingsFile: URL { configDirectory.appending(path: "settings.json") }
    var backupFile: URL { configDirectory.appending(path: "settings.json.dipstick.bak") }
    private var recordFile: URL { dataDirectory.appending(path: "claude-setup.json") }
    private var helperFile: URL { dataDirectory.appending(path: "claude-statusline") }

    /// Quoted for the shell: the path contains a space.
    private var helperCommand: String { "'" + helperFile.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
    /// Names the record of this directory, so that each one keeps its own previous status line.
    var command: String { helperCommand + " " + Self.recordName(configDirectory.path) }

    /// The path in characters that the shell leaves alone.
    private static func recordName(_ path: String) -> String {
        let plain = CharacterSet(charactersIn: "/-._0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return path.addingPercentEncoding(withAllowedCharacters: plain) ?? path
    }

    var isInPlace: Bool {
        guard let settings = try? readSettings() else { return false }
        return isInPlace(settings.object)
    }

    /// `beforeWrite` runs just before the last check for a change, for tests.
    func install(beforeWrite: () throws -> Void = {}) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: configDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw Failure(errorDescription: "Claude Code's folder was not found. Open Claude Code once, then try again.") }
        let settings = try readSettings()
        guard !isInPlace(settings.object) else { return }

        let previous = try refusing { try settings.object.value(of: "statusLine") }
        var edited = settings.object
        try refusing { try edited.set("statusLine", to: statusLine(replacing: previous)) }
        try check(edited, against: settings.object)

        if let original = settings.original {
            try replace(backupFile, with: original, mode: settings.mode)
        }
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let empty = Data("{}".utf8)
        var record = try (try? JSONObjectText(contents(of: recordFile) ?? empty)) ?? JSONObjectText(empty)
        let entry = previous.map { Data(#"{"statusLine":"#.utf8) + $0 + Data("}".utf8) } ?? empty
        try record.set(Self.recordName(configDirectory.path), to: entry)
        try replace(recordFile, with: record.data, mode: 0o600)
        try copyHelper()
        try beforeWrite()
        try write(edited, over: settings)
    }

    func remove(beforeWrite: () throws -> Void = {}) throws {
        let settings = try readSettings()
        guard let command = ownCommand(settings.object) else { return }
        var edited = settings.object
        let record: JSONObjectText
        do {
            record = try JSONObjectText(Data(contentsOf: recordFile))
            var entry = record
            if command != helperCommand {
                guard let named = try record.value(of: String(command.dropFirst(helperCommand.count + 1)))
                else { throw JSONObjectText.Refused() }
                entry = try JSONObjectText(named)
            }
            if let previous = try entry.value(of: "statusLine") {
                try edited.set("statusLine", to: previous)
            } else {
                try edited.remove("statusLine")
            }
        } catch {
            throw Failure(errorDescription:
                "The previous status line is unknown, so nothing was changed. See \(backupFile.path).")
        }
        try check(edited, against: settings.object)
        try beforeWrite()
        try write(edited, over: settings)
        // Already gone is fine: no settings point at it.
        if !isUsedElsewhere(record) { try? FileManager.default.removeItem(at: helperFile) }
    }

    /// Whether other settings point at the helper, or cannot be read to tell.
    private func isUsedElsewhere(_ record: JSONObjectText) -> Bool {
        let names = (try? JSONSerialization.jsonObject(with: record.data) as? [String: Any])?.keys.map(\.self) ?? []
        let listed = names.filter { $0.hasPrefix("/") }.compactMap(\.removingPercentEncoding).map { URL(filePath: $0) }
        return (listed + [unlistedDirectory]).contains { directory in
            var other = self
            other.configDirectory = directory
            guard let settings = try? other.readSettings() else { return true }
            return other.isInPlace(settings.object)
        }
    }

    /// Brings the copy up to date with the app, only while Claude Code uses it.
    func refreshHelper() throws {
        guard isInPlace else { return }
        if FileManager.default.isExecutableFile(atPath: helperFile.path),
           try Data(contentsOf: helperFile) == Data(contentsOf: bundledHelper) { return }
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try copyHelper()
    }

    private struct Settings {
        /// Behind any links, so that writing keeps them.
        let file: URL
        /// Nil when there is no file.
        let original: Data?
        let object: JSONObjectText
        let mode: Int
    }

    private var resolvedSettingsFile: URL {
        var file = settingsFile
        for _ in 0..<32 {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path) else { break }
            file = URL(filePath: target, relativeTo: file.deletingLastPathComponent()).absoluteURL
        }
        return file
    }

    private func readSettings() throws -> Settings {
        let file = resolvedSettingsFile
        let original = try contents(of: file)
        let object = try refusing { try JSONObjectText(original ?? Data("{}".utf8)) }
        let mode = try original.map { _ in
            try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int ?? 0o600
        }
        return Settings(file: file, original: original, object: object, mode: mode ?? 0o644)
    }

    /// Nil when there is no file; any other problem is an error.
    private func contents(of file: URL) throws -> Data? {
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func refusing<T>(_ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch {
            throw Failure(errorDescription: "\(settingsFile.path) is not valid JSON, so nothing was changed.")
        }
    }

    private func isInPlace(_ settings: JSONObjectText) -> Bool { ownCommand(settings) != nil }

    /// The command in the settings if setup wrote it. It may name another directory: a folder can be moved, copied or linked.
    private func ownCommand(_ settings: JSONObjectText) -> String? {
        guard let value = try? settings.value(of: "statusLine"),
              let line = try? JSONSerialization.jsonObject(with: value) as? [String: Any],
              line["type"] as? String == "command", let command = line["command"] as? String
        else { return nil }
        if command == helperCommand { return command }
        guard command.hasPrefix(helperCommand + " /"),
              let path = command.dropFirst(helperCommand.count + 1).removingPercentEncoding,
              command == helperCommand + " " + Self.recordName(path)
        else { return nil }
        return command
    }

    /// The previous object with only its command replaced, if it was a usable one.
    private func statusLine(replacing previous: Data?) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let text = try encoder.encode(command)
        if let previous,
           let line = try? JSONSerialization.jsonObject(with: previous) as? [String: Any],
           line["type"] as? String == "command", line["command"] is String {
            var object = try JSONObjectText(previous)
            try object.set("command", to: text)
            return object.data
        }
        return Data(#"{"type":"command","command":"#.utf8) + text + Data("}".utf8)
    }

    /// A guard against a fault in the editing: nothing but `statusLine` may differ.
    private func check(_ edited: JSONObjectText, against original: JSONObjectText) throws {
        func others(_ object: JSONObjectText) throws -> NSDictionary {
            guard var members = try JSONSerialization.jsonObject(with: object.data) as? [String: Any]
            else { throw JSONObjectText.Refused() }
            members["statusLine"] = nil
            return members as NSDictionary
        }
        try refusing {
            guard try others(edited) == others(original) else { throw JSONObjectText.Refused() }
        }
    }

    private func write(_ edited: JSONObjectText, over settings: Settings) throws {
        guard try contents(of: settings.file) == settings.original else {
            throw Failure(errorDescription: "\(settingsFile.path) changed during setup. Try again.")
        }
        try replace(settings.file, with: edited.data, mode: settings.mode)
    }

    private func copyHelper() throws {
        try replace(helperFile, with: Data(contentsOf: bundledHelper), mode: 0o755)
    }

    /// By a rename: changing a signed program in place can get a running copy of it killed.
    private func replace(_ file: URL, with data: Data, mode: Int) throws {
        let temporary = file.deletingLastPathComponent().appending(path: ".dipstick-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        // Private from the start: the settings may contain keys.
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)
        guard rename(temporary.path, file.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
