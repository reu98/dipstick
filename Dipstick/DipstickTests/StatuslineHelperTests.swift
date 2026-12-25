import Foundation
import Testing

private final class HelperBundle {}

struct StatuslineHelperTests {
    /// A copy of the built helper in a directory of its own, since it writes next to itself.
    private struct Helper {
        let directory: TemporaryDirectory
        let home: URL
        var url: URL { home.appending(path: "claude-statusline") }
        var saved: URL { home.appending(path: "claude.json") }

        init() throws {
            directory = try TemporaryDirectory()
            home = directory.url.appending(path: "with space")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let built = Bundle(for: HelperBundle.self).bundleURL.deletingLastPathComponent().appending(path: "claude-statusline")
            try FileManager.default.copyItem(at: built, to: home.appending(path: "claude-statusline"))
        }

        func remove() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path)
            directory.remove()
        }

        func setUp(command: String) throws {
            let record = ["statusLine": ["type": "command", "command": command]]
            try JSONSerialization.data(withJSONObject: record).write(to: home.appending(path: "claude-setup.json"))
        }

        func start(_ input: Data, arguments: [String] = [], environment: [String: String] = [:]) throws -> (Process, Pipe) {
            let process = Process()
            process.executableURL = url
            process.arguments = arguments
            process.currentDirectoryURL = home
            var variables = ProcessInfo.processInfo.environment
            variables["DIPSTICK_STATUSLINE"] = nil
            process.environment = variables.merging(environment) { $1 }
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            try stdin.fileHandleForWriting.write(contentsOf: input)
            try stdin.fileHandleForWriting.close()
            return (process, stdout)
        }

        /// The output, after checking that the helper exited with 0.
        func run(_ input: Data, arguments: [String] = [], environment: [String: String] = [:]) throws -> String {
            let (process, stdout) = try start(input, arguments: arguments, environment: environment)
            let output = try stdout.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            #expect(process.terminationReason == .exit)
            #expect(process.terminationStatus == 0)
            return String(decoding: output, as: UTF8.self)
        }

        func run(_ input: String, environment: [String: String] = [:]) throws -> String {
            try run(Data(input.utf8), environment: environment)
        }

        var savedObject: [String: Any]? {
            (try? Data(contentsOf: saved)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }

    private static let line = "[Opus] · dipstick · ctx 12% · 5h 76% left · wk 58% left\n"
    private static let limits = #"{"rate_limits":{"five_hour":{"used_percentage":10}}}"#

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: try #require(Bundle(for: HelperBundle.self).url(forResource: name, withExtension: "json")))
    }

    @Test func savesTheNumbersAndPrintsTheDefaultLine() throws {
        let helper = try Helper()
        defer { helper.remove() }
        // The helper refuses reset times as far off as the ones in the fixture.
        let text = String(decoding: try fixture("claude-payload"), as: UTF8.self)
            .replacingOccurrences(of: "4102444800", with: "\(Self.soon)")
            .replacingOccurrences(of: "4103049600", with: "\(Self.later)")
        let input = Data(text.utf8)
        let before = Int(Date.now.timeIntervalSince1970)
        #expect(try helper.run(input) == Self.line)
        let saved = try #require(helper.savedObject)
        #expect(Set(saved.keys) == ["updated_at", "rate_limits"])
        let time = try #require(saved["updated_at"] as? Int)
        #expect(time >= before && time <= Int(Date.now.timeIntervalSince1970))
        let given = try #require(try JSONSerialization.jsonObject(with: input) as? [String: Any])
        #expect(saved["rate_limits"] as? NSDictionary == given["rate_limits"] as? NSDictionary)
    }

    @Test(arguments: [
        ("{}", "Dipstick"),
        (#"{"model":{"display_name":"Opus"}}"#, "[Opus]"),
        (#"{"workspace":{"current_dir":"/a/b c"}}"#, "b c"),
        (#"{"context_window":{"used_percentage":99.9}}"#, "ctx 99%"),
        (#"{"context_window":{"used_percentage":null}}"#, "Dipstick"),
        (#"{"rate_limits":{"five_hour":{"used_percentage":23.5}}}"#, "5h 76% left"),
        (#"{"rate_limits":{"seven_day":{"used_percentage":41.2}}}"#, "wk 58% left"),
        (#"{"context_window":{"used_percentage":150},"rate_limits":{"five_hour":{"used_percentage":-5},"seven_day":{"used_percentage":120}}}"#,
         "ctx 100% · 5h 100% left · wk 0% left"),
        (#"{"model":{"display_name":5},"workspace":{"current_dir":[]},"context_window":{"used_percentage":"1"},"rate_limits":{"five_hour":{"used_percentage":true},"seven_day":7}}"#,
         "Dipstick"),
        (#"{"model":"Opus","workspace":1,"context_window":null,"rate_limits":[]}"#, "Dipstick"),
        (#"{"model":{"display_name":"Op\nus"},"workspace":{"current_dir":"/a/di\rr"}}"#, "[Opus] · dir"),
    ]) func defaultLine(input: String, expected: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        #expect(try helper.run(input) == expected + "\n")
    }

    @Test(arguments: ["", "{", "[1]", "not json", #"{"rate_limits":null}"#, #"{"rate_limits":5}"#])
    func inputWithoutNumbersKeepsTheSavedFile(input: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        try Data("old".utf8).write(to: helper.saved)
        #expect(try helper.run(input) == "Dipstick\n")
        _ = try helper.run(try fixture("claude-payload-no-limits"))
        #expect(try String(contentsOf: helper.saved, encoding: .utf8) == "old")
    }

    @Test func aDirectoryThatCannotBeWrittenStillPrints() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: helper.home.path)
        #expect(try helper.run(try fixture("claude-payload")) == Self.line)
        #expect(helper.savedObject == nil)
    }

    @Test func runsAtOnceLeaveOneCompleteFile() async throws {
        let helper = try Helper()
        defer { helper.remove() }
        await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    _ = try helper.run(#"{"rate_limits":{"five_hour":{"used_percentage":\#(index)}}}"#)
                }
            }
        }
        #expect(helper.savedObject?["rate_limits"] != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: helper.home.path).sorted() == ["claude-statusline", "claude.json"])
    }

    private static let soon = Int(Date.now.timeIntervalSince1970) + 3600
    private static let later = soon + 3600

    private static func payload(_ five: (used: Int, resets: Int)?, _ week: (used: Int, resets: Int)?) -> String {
        let windows = [("five_hour", five), ("seven_day", week)].compactMap { name, window in
            window.map { #""\#(name)":{"used_percentage":\#($0.used),"resets_at":\#($0.resets)}"# }
        }
        return #"{"rate_limits":{\#(windows.joined(separator: ","))}}"#
    }

    private func expectSaved(_ helper: Helper, _ expected: String) throws {
        let given = try #require(try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? [String: Any])
        #expect(helper.savedObject?["rate_limits"] as? NSDictionary == given["rate_limits"] as? NSDictionary)
    }

    @Test func olderNumbersLeaveTheSavedFile() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload((63, Self.soon), (59, Self.later)))
        let saved = try Data(contentsOf: helper.saved)
        // Lower use of the same window, an earlier window, and a window that is gone.
        _ = try helper.run(Self.payload((17, Self.soon), (54, Self.later)))
        _ = try helper.run(Self.payload((90, Self.soon - 60), nil))
        _ = try helper.run(Self.payload(nil, (44, Self.later)))
        #expect(try Data(contentsOf: helper.saved) == saved)
    }

    @Test func eachWindowKeepsTheNewerNumbers() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload((63, Self.soon), (59, Self.later)))
        _ = try helper.run(Self.payload((64, Self.soon), (44, Self.later)))
        try expectSaved(helper, Self.payload((64, Self.soon), (59, Self.later)))
        _ = try helper.run(Self.payload((2, Self.later), nil))
        try expectSaved(helper, Self.payload((2, Self.later), (59, Self.later)))
    }

    private static func report(_ session: String, api: Int, week: Int?) -> String {
        let limits = week.map { "," + payload(nil, ($0, later)).dropFirst().dropLast() } ?? ""
        return #"{"session_id":"\#(session)","cost":{"total_api_duration_ms":\#(api)}\#(limits)}"#
    }

    @Test func anEarlyResetIsSavedAndIdleSessionsDoNotUndoIt() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.report("idle", api: 100, week: 72))
        _ = try helper.run(Self.report("active", api: 100, week: 72))
        _ = try helper.run(Self.report("active", api: 200, week: 0))
        _ = try helper.run(Self.report("idle", api: 100, week: 72))
        _ = try helper.run(Self.report("idle, first seen now", api: 100, week: 72))
        try expectSaved(helper, Self.payload(nil, (0, Self.later)))
        _ = try helper.run(Self.report("active", api: 300, week: 1))
        _ = try helper.run(Self.report("active", api: 400, week: 0))
        _ = try helper.run(Self.report("active", api: 400, week: 0))
        try expectSaved(helper, Self.payload(nil, (0, Self.later)))
    }

    @Test func aRepeatedReportDoesNotReplaceCurrentNumbers() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.report("idle", api: 100, week: 10))
        _ = try helper.run(Self.report("active", api: 100, week: 20))
        _ = try helper.run(Self.report("active", api: 200, week: 20))
        _ = try helper.run(Self.report("idle", api: 100, week: 10))
        // Less time than before, as after a resume, does not show an API call either.
        _ = try helper.run(Self.report("idle", api: 50, week: 10))
        try expectSaved(helper, Self.payload(nil, (20, Self.later)))
        _ = try helper.run(Self.report("idle", api: 60, week: 10))
        try expectSaved(helper, Self.payload(nil, (10, Self.later)))
    }

    @Test func theFirstNumbersOfANewSessionAreCurrent() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload(nil, (72, Self.later)))
        _ = try helper.run(Self.report("new", api: 0, week: nil))
        try expectSaved(helper, Self.payload(nil, (72, Self.later)))
        _ = try helper.run(Self.report("new", api: 100, week: 0))
        try expectSaved(helper, Self.payload(nil, (0, Self.later)))
    }

    @Test func sessionsNotSeenForLongAreForgotten() throws {
        let helper = try Helper()
        defer { helper.remove() }
        let sessions = helper.home.appending(path: "claude-sessions.json")
        try Data(#"{"old":{"api_ms":1,"seen_at":5},"broken":7}"#.utf8).write(to: sessions)
        _ = try helper.run(Self.report("new", api: 100, week: 1))
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: sessions)) as? [String: Any]
        #expect(saved.map { Array($0.keys) } == ["new"])
    }

    @Test func aSavedWindowPastItsResetIsDropped() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try Data(Self.payload((63, 1), (59, Self.later)).utf8).write(to: helper.saved)
        _ = try helper.run(Self.payload(nil, (60, Self.later)))
        try expectSaved(helper, Self.payload(nil, (60, Self.later)))
    }

    @Test func aGivenWindowPastItsResetIsNotSaved() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload((95, Self.soon - 3601), (59, Self.later)))
        try expectSaved(helper, Self.payload(nil, (59, Self.later)))
    }

    /// The helper uses the real clock, so the cases keep 5 minutes from the limit of 8 days.
    private static let limit = Int(Date.now.timeIntervalSince1970) + 8 * 86400

    private static func report(fiveResets: String, week: Int) -> String {
        #"{"rate_limits":{"five_hour":{"used_percentage":70,"resets_at":\#(fiveResets)},"seven_day":{"used_percentage":\#(week),"resets_at":\#(later)}}}"#
    }

    @Test func aResetJustInsideTheLimitIsSaved() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload((63, Self.limit - 300), nil))
        try expectSaved(helper, Self.payload((63, Self.limit - 300), nil))
    }

    @Test(arguments: ["\(limit + 300)", "1e300"]) func aResetBeyondTheLimitKeepsTheSavedWindow(resets: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.payload((63, Self.soon), (59, Self.later)))
        _ = try helper.run(Self.report(fiveResets: resets, week: 60))
        try expectSaved(helper, Self.payload((63, Self.soon), (60, Self.later)))
    }

    @Test func aSavedResetBeyondTheLimitIsReplaced() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try Data(Self.report(fiveResets: "1e300", week: 59).utf8).write(to: helper.saved)
        _ = try helper.run(Self.payload((10, Self.soon), (59, Self.later)))
        try expectSaved(helper, Self.payload((10, Self.soon), (59, Self.later)))
    }

    @Test func aResetBeyondTheLimitIsNotSavedWithoutASavedFile() throws {
        let helper = try Helper()
        defer { helper.remove() }
        _ = try helper.run(Self.report(fiveResets: "1e300", week: 59))
        try expectSaved(helper, Self.payload(nil, (59, Self.later)))
    }

    @Test func onlyNewNumbersGetANewTime() throws {
        let helper = try Helper()
        defer { helper.remove() }
        // The first window is past its reset, so a report without it still brings nothing new.
        for five in [(used: 40, resets: Self.soon), (used: 40, resets: 1)] {
            let limits = Self.payload(five, (59, Self.later)).dropFirst()
            try Data((#"{"updated_at":5,"# + limits).utf8).write(to: helper.saved)
            _ = try helper.run(Self.payload(five, (59, Self.later)))
            _ = try helper.run(Self.payload(nil, (59, Self.later)))
            #expect(helper.savedObject?["updated_at"] as? Int == 5)
        }
        _ = try helper.run(Self.payload(nil, (60, Self.later)))
        #expect(try #require(helper.savedObject?["updated_at"] as? Int) > 5)
    }

    @Test(arguments: ["null", "7", #"{"used_percentage":0,"resets_at":null}"#, #"{"resets_at":9999999999}"#])
    func anUnusableWindowDoesNotSpoilTheOther(window: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        let week = #""seven_day":{"used_percentage":41,"resets_at":\#(Self.later)}"#
        _ = try helper.run(#"{"rate_limits":{"five_hour":\#(window),\#(week)}}"#)
        try expectSaved(helper, Self.payload(nil, (41, Self.later)))
    }

    @Test func thePreviousCommandGetsTheSameInputDirectoryAndEnvironment() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: #"/bin/cat > received; printf '%s|%s|%s' "$PWD" "$MARK" "$DIPSTICK_STATUSLINE""#)
        let input = try fixture("claude-payload")
        let output = try helper.run(input, environment: ["MARK": "here"])
        let fields = output.split(separator: "|").map(String.init)
        #expect(fields.count == 3)
        #expect(URL(filePath: fields.first ?? "/").resolvingSymlinksInPath().path == helper.home.resolvingSymlinksInPath().path)
        #expect(Array(fields.dropFirst()) == ["here", "1"])
        #expect(try Data(contentsOf: helper.home.appending(path: "received")) == input)
    }

    @Test func outputOfThePreviousCommandIsUnchanged() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: #"printf '\033[31mred\033[0m\nsecond'"#)
        #expect(try helper.run("{}") == "\u{1B}[31mred\u{1B}[0m\nsecond")
    }

    @Test func aLargeInputReachesACommandThatReadsItAndOneThatDoesNot() throws {
        let helper = try Helper()
        defer { helper.remove() }
        let input = Data(repeating: UInt8(ascii: "x"), count: 1_000_000)
        try helper.setUp(command: "/bin/cat")
        #expect(try helper.run(input).utf8.count == input.count)
        try helper.setUp(command: "echo ignored")
        #expect(try helper.run(input) == "ignored\n")
    }

    @Test(arguments: ["echo partial; exit 3", "/no/such/command", "true"])
    func aCommandThatGivesNothingUsesTheDefaultLine(command: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: command)
        #expect(try helper.run(try fixture("claude-payload")) == Self.line)
    }

    @Test(arguments: [
        "not json", "{}", #"{"statusLine":"echo no"}"#, #"{"statusLine":{"type":"command","command":5}}"#,
        #"{"statusLine":{"type":"text","command":"echo no"}}"#,
    ]) func aRecordWithoutACommandUsesTheDefaultLine(record: String) throws {
        let helper = try Helper()
        defer { helper.remove() }
        try Data(record.utf8).write(to: helper.home.appending(path: "claude-setup.json"))
        #expect(try helper.run("{}") == "Dipstick\n")
    }

    @Test func theArgumentChoosesThePreviousCommand() throws {
        let helper = try Helper()
        defer { helper.remove() }
        let record = #"{"statusLine":{"type":"command","command":"echo old"},"/a":{"statusLine":{"type":"command","command":"echo a"}},"/b":{}}"#
        try Data(record.utf8).write(to: helper.home.appending(path: "claude-setup.json"))
        #expect(try helper.run("{}") == "old\n")
        for (name, expected) in [("/a", "a\n"), ("/b", "Dipstick\n"), ("/none", "Dipstick\n")] {
            #expect(try helper.run(Data("{}".utf8), arguments: [name]) == expected)
        }
    }

    @Test func theCommandDoesNotRunInsideItself() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: "echo again")
        #expect(try helper.run("{}", environment: ["DIPSTICK_STATUSLINE": "1"]) == "Dipstick\n")
    }

    @Test func numbersAreSavedBeforeTheCommandStarts() throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: "/bin/cat claude.json")
        #expect(try helper.run(Self.limits).contains("updated_at"))
        try helper.setUp(command: "/bin/cat")
        #expect(try helper.run("{broken") == "{broken")
    }

    @Test func terminationEndsTheCommandAndItsChild() async throws {
        let helper = try Helper()
        defer { helper.remove() }
        try helper.setUp(command: "sleep 30 & echo $$ $! > pids; wait")
        let (process, _) = try helper.start(Data(Self.limits.utf8))
        let pidFile = helper.home.appending(path: "pids")
        var pids: [pid_t] = []
        for _ in 0..<600 where pids.count < 2 {
            try await Task.sleep(for: .milliseconds(10))
            pids = ((try? String(contentsOf: pidFile, encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        }
        try #require(pids.count == 2)
        process.terminate()
        process.waitUntilExit()
        for _ in 0..<600 where pids.contains(where: { kill($0, 0) == 0 }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!pids.contains { kill($0, 0) == 0 })
        #expect(helper.savedObject != nil)
    }
}
