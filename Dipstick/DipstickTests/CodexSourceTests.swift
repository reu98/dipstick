import Foundation
import Testing

@Suite(.serialized)
struct CodexSourceTests {
    private static let initialized = #"{"id":1,"result":{"userAgent":"codex"}}"#
    private static let chatGPT = #"{"id":2,"result":{"account":{"type":"chatgpt"},"requiresOpenaiAuth":true}}"#
    private static let primary = #"{"usedPercent":25.5,"windowDurationMins":300,"resetsAt":1800000000}"#
    private static let secondary = #"{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1800600000}"#

    private static func limits(_ bucket: String) -> String { #"{"id":3,"result":{"rateLimits":\#(bucket)}}"# }

    private static func window(minutes: String) -> String {
        limits(#"{"primary":{"usedPercent":10,\#(minutes)"resetsAt":null},"secondary":null}"#)
    }

    /// A script that plays the server. It logs its arguments and every line it gets to `received`.
    private struct Server {
        let directory: TemporaryDirectory

        init() throws { directory = try TemporaryDirectory() }

        func read(_ body: String) async throws -> ReadResult {
            let log = directory.path("received")
            let path = try directory.script("codex", """
            echo "$@" > '\(log)'
            next() { read -r line || return 1; printf '%s\\n' "$line" >> '\(log)'; }
            say() { printf '%s\\n' "$1"; }
            \(body)
            """)
            return await CodexSource.read(path, ["/usr/bin", "/bin"])
        }

        var received: [String] {
            let text = (try? String(contentsOfFile: directory.path("received"), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map(String.init)
        }
    }

    /// Answers each request in turn, then waits for its input to close.
    private func conversation(
        _ answers: [String] = [initialized, chatGPT], limits: String? = nil, then: String = "while next; do :; done"
    ) -> String {
        var steps = ["next", "say '\(answers[0])'"]
        if answers.count > 1 { steps += ["next", "next", "say '\(answers[1])'"] }
        if let limits { steps += ["next", "say '\(limits)'"] }
        return (steps + [then]).joined(separator: "\n")
    }

    private func read(_ body: String) async throws -> ReadResult {
        let server = try Server()
        defer { server.directory.remove() }
        return try await server.read(body)
    }

    private func windows(_ result: ReadResult) throws -> [QuotaWindow] {
        guard case let .success(groups, _) = result else {
            Issue.record("expected numbers, got \(result)")
            return []
        }
        #expect(groups.count == 1)
        #expect(groups.first?.label == nil)
        return try #require(groups.first).windows
    }

    private let both = [
        QuotaWindow(label: "5h", remainingPercent: 74.5, resetsAt: Date(timeIntervalSince1970: 1_800_000_000), paused: false),
        QuotaWindow(label: "Weekly", remainingPercent: 60, resetsAt: Date(timeIntervalSince1970: 1_800_600_000), paused: false),
    ]

    @Test func theConversation() async throws {
        let server = try Server()
        defer { server.directory.remove() }
        let before = Date.now
        let result = try await server.read(
            conversation(limits: Self.limits(#"{"primary":\#(Self.primary),"secondary":\#(Self.secondary)}"#))
        )
        #expect(try windows(result) == both)
        guard case let .success(_, readAt) = result else { return }
        #expect(readAt >= before && readAt <= .now)

        let received = server.received
        try #require(received.count == 5)
        #expect(received[0] == "app-server")
        let sent = try received.dropFirst().map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary)
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        #expect(sent == [
            ["id": 1, "method": "initialize",
             "params": ["clientInfo": ["name": "dipstick", "title": "Dipstick", "version": version]]],
            ["method": "initialized"],
            ["id": 2, "method": "account/read", "params": ["refreshToken": false]],
            ["id": 3, "method": "account/rateLimits/read"],
        ])
    }

    @Test func theShorterWindowComesFirst() async throws {
        let limits = Self.limits(#"{"primary":\#(Self.secondary),"secondary":\#(Self.primary)}"#)
        #expect(try windows(try await read(conversation(limits: limits))) == both)
    }

    @Test(arguments: [
        (#"{"primary":\#(primary),"secondary":null}"#, ["5h"]),
        (#"{"secondary":\#(secondary)}"#, ["Weekly"]),
    ])
    func oneLimit(bucket: String, labels: [String]) async throws {
        let result = try await read(conversation(limits: Self.limits(bucket)))
        #expect(try windows(result).map(\.label) == labels)
    }

    @Test(arguments: [(300, "5h"), (10080, "Weekly"), (15, "15m"), (180, "3h"), (2880, "2d"), (90, "90m"), (1440, "1d")])
    func labels(minutes: Int, label: String) async throws {
        let result = try await read(conversation(limits: Self.window(minutes: #""windowDurationMins":\#(minutes),"#)))
        #expect(try windows(result) == [QuotaWindow(label: label, remainingPercent: 90, paused: false)])
    }

    @Test func onlyTheCodexBucketOfSeveral() async throws {
        let limits = #"{"id":3,"result":{"rateLimits":{"primary":\#(Self.secondary)},"#
            + #""rateLimitsByLimitId":{"other":{"primary":\#(Self.secondary)},"codex":{"primary":\#(Self.primary)}}}}"#
        #expect(try windows(try await read(conversation(limits: limits))) == [both[0]])
    }

    @Test func theSingleBucketWhenThereIsNoCodexOne() async throws {
        let limits = #"{"id":3,"result":{"rateLimits":{"primary":\#(Self.primary)},"#
            + #""rateLimitsByLimitId":{"other":{"primary":\#(Self.secondary)}}}}"#
        #expect(try windows(try await read(conversation(limits: limits))) == [both[0]])
    }

    @Test func otherLinesBetweenTheAnswersAreIgnored() async throws {
        let body = """
        next
        say 'starting up'
        say '{"method":"account/updated","params":{}}'
        say '{"id":1,"method":"server/request"}'
        say '{"id":"a","method":"server/request"}'
        say '{"id":9,"result":{}}'
        say '\(Self.initialized)'
        next
        next
        say '{"id":2,"method":"server/request"}'
        say '\(Self.chatGPT)'
        next
        say '{"id":3,"method":"server/request"}'
        say '\(Self.limits(#"{"primary":\#(Self.primary)}"#))'
        """
        #expect(try windows(try await read(body)) == [both[0]])
    }

    /// Hangs until killed, noting in `file` its own pid and its child's, and so when it got there.
    private static func hang(_ file: String) -> String {
        "sleep 30 >/dev/null & echo $$ $! > '\(file)'; wait"
    }

    private func pids(in file: String) async throws -> [pid_t] {
        for _ in 0..<1000 {
            if let line = try? String(contentsOfFile: file, encoding: .utf8), line.hasSuffix("\n") {
                return line.dropLast().split(separator: " ").compactMap { pid_t($0) }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private func areGone(_ pids: [pid_t]) async throws -> Bool {
        for _ in 0..<500 {
            if pids.allSatisfy({ kill($0, 0) != 0 }) { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Since the script wrote the file. Starting a new script can itself take seconds, so it is not counted.
    private func age(of file: String) throws -> TimeInterval {
        let attributes = try FileManager.default.attributesOfItem(atPath: file)
        return -(try #require(attributes[.modificationDate] as? Date)).timeIntervalSinceNow
    }

    @Test func aServerThatStaysAliveIsEndedAndItsNumbersKept() async throws {
        let server = try Server()
        defer { server.directory.remove() }
        let file = server.directory.path("pids")
        let result = try await server.read(conversation(
            limits: Self.limits(#"{"primary":\#(Self.primary)}"#),
            then: "while next; do :; done\n" + Self.hang(file)
        ))
        #expect(try age(of: file) < 3)
        #expect(try windows(result) == [both[0]])
        #expect(try await areGone(try await pids(in: file)))
    }

    private static let apiKey = #"{"id":2,"result":{"account":{"type":"apiKey"}}}"#
    private static let signedOut = #"{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}"#
    private static func error(_ id: Int) -> String { #"{"id":\#(id),"error":{"code":-32600,"message":"no"}}"# }

    @Test func signedOutDoesNotAskForTheLimits() async throws {
        let server = try Server()
        defer { server.directory.remove() }
        let result = try await server.read(conversation([Self.initialized, Self.signedOut]))
        #expect(result == .unavailable(reason: "not signed in", groups: []))
        #expect(server.received.count == 4)
        #expect(!server.received.contains { $0.contains("rateLimits") })
    }

    @Test(arguments: [
        (apiKey, error(3)),
        (chatGPT, limits(#"{"primary":null,"secondary":null}"#)),
        (chatGPT, limits("{}")),
    ])
    func noPlanLimits(account: String, answer: String) async throws {
        let result = try await read(conversation([Self.initialized, account], limits: answer))
        #expect(result == .unavailable(reason: "no plan limits", groups: []))
    }

    @Test(arguments: [
        error(3),
        #"{"id":3,"result":{}}"#,
        limits(#"{"primary":{"usedPercent":10},"secondary":{"usedPercent":10,"windowDurationMins":0}}"#),
        limits(#"{"primary":{"windowDurationMins":300}}"#),
        limits(#"{"primary":{"usedPercent":"10","windowDurationMins":300}}"#),
    ])
    func aChatGPTAccountWithoutNumbersIsAFailedRead(answer: String) async throws {
        #expect(try await read(conversation(limits: answer)) == .failure)
    }

    @Test(arguments: [
        "exit 0",
        "next",
        "next; say '\(error(1))'; while next; do :; done",
        "next; say '\(initialized)'; next; next",
        "next; say '\(initialized)'; next; next; say '\(error(2))'; while next; do :; done",
        "next; say '\(initialized)'; next; next; say '{\"id\":2,\"result\":{}}'; while next; do :; done",
        "next; say '\(initialized)'; next; next; say '\(chatGPT)'; next",
    ])
    func noUsableAnswer(body: String) async throws {
        #expect(try await read(body) == .failure)
    }

    @Test(arguments: [
        "exec >&-",
        "next; say '{\"id\":1}'",
        "next; say '\(initialized)'; next; next; say '{\"id\":2,\"result\":{\"account\":\"x\"}}'",
    ])
    func aBrokenServerThatStaysAliveIsEndedSoon(body: String) async throws {
        let server = try Server()
        defer { server.directory.remove() }
        let file = server.directory.path("pids")
        let result = try await server.read("sleep 30 >/dev/null & echo $$ $! > '\(file)'\n\(body)\nwait")
        #expect(result == .failure)
        #expect(try age(of: file) < 3)
        #expect(try await areGone(try await pids(in: file)))
    }

    @Test(arguments: [
        "next",
        "next; say '\(initialized)'; next; next",
        "next; say '\(initialized)'; next; next; say '\(chatGPT)'; next",
        "next; say '\(initialized)'; next; next; say '\(signedOut)'; while next; do :; done",
    ])
    func cancellationEndsTheServerAndItsChild(steps: String) async throws {
        let server = try Server()
        defer { server.directory.remove() }
        let file = server.directory.path("pids")
        let task = Task { try await server.read(steps + "\n" + Self.hang(file)) }
        let processes = try await pids(in: file)
        #expect(processes.count == 2)
        task.cancel()
        _ = try await task.value
        #expect(try await areGone(processes))
    }
}
