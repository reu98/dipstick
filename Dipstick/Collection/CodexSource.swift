import Foundation

/// Reads Codex's rate limits by talking to `codex app-server`: one JSON object per line.
nonisolated enum CodexSource {
    private static let exitLimit = Duration.seconds(2)

    static func read(_ path: String, _ searchPath: [String]) async -> ReadResult {
        let input = Pipe()
        // Writing to a Codex that has exited must fail, not end the app with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (lines, continuation) = AsyncStream<Data>.makeStream()
        let process = Task {
            _ = try? await ChildProcess.run(path, arguments: ["app-server"], searchPath: searchPath, input: input) { line in
                if let line { continuation.yield(line) } else { continuation.finish() }
            }
            continuation.finish()
        }
        return await withTaskCancellationHandler {
            let result = await converse(lines, input.fileHandleForWriting)
            try? input.fileHandleForWriting.close()
            let limit = Task {
                try await Task.sleep(for: exitLimit)
                process.cancel()
            }
            await process.value
            limit.cancel()
            return result
        } onCancel: {
            process.cancel()
        }
    }

    private static func converse(_ lines: AsyncStream<Data>, _ input: FileHandle) async -> ReadResult {
        var lines = lines.makeAsyncIterator()

        func send(_ message: String) -> Bool {
            (try? input.write(contentsOf: Data((message + "\n").utf8))) != nil
        }

        /// The line answering the request; nil when the output ends first.
        func answer(to id: Int) async -> Data? {
            while let line = await lines.next() {
                guard let header = try? JSONDecoder().decode(Header.self, from: line),
                      header.method == nil, header.id == id else { continue }
                return line
            }
            return nil
        }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"dipstick","title":"Dipstick","version":"\#(version)"}}}"#),
              let initialized = await answer(to: 1), decode(Empty.self, initialized)?.result != nil,
              send(#"{"method":"initialized"}"#),
              send(#"{"id":2,"method":"account/read","params":{"refreshToken":false}}"#),
              let accountLine = await answer(to: 2), let account = decode(AccountResult.self, accountLine)?.result
        else { return .failure }
        guard let type = account.account?.type else { return .unavailable(reason: "not signed in", groups: []) }
        guard send(#"{"id":3,"method":"account/rateLimits/read"}"#), let line = await answer(to: 3),
              let answer = try? JSONDecoder().decode(Answer<LimitsResult>.self, from: line)
        else { return .failure }
        // Error texts vary, so the account type tells a plan without limits from a failed request.
        if answer.error != nil { return type == "chatgpt" ? .failure : noPlanLimits }
        guard let limits = answer.result else { return .failure }
        return result(limits, readAt: .now)
    }

    private static let noPlanLimits = ReadResult.unavailable(reason: "no plan limits", groups: [])

    private static func result(_ limits: LimitsResult, readAt: Date) -> ReadResult {
        guard let bucket = limits.rateLimitsByLimitId?.codex ?? limits.rateLimits else { return .failure }
        if bucket.primary == nil, bucket.secondary == nil { return noPlanLimits }
        let timed: [(minutes: Int, window: LimitsResult.Window)] = [bucket.primary, bucket.secondary].compactMap { window in
            guard let window, let minutes = window.windowDurationMins, minutes > 0 else { return nil }
            return (minutes, window)
        }
        let windows = timed.sorted { $0.minutes < $1.minutes }.map { minutes, window in
            QuotaWindow(
                label: label(minutes),
                remainingPercent: 100 - window.usedPercent,
                resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) },
                paused: false
            )
        }
        guard !windows.isEmpty else { return .failure }
        return .success(groups: [QuotaGroup(windows: windows)], readAt: readAt)
    }

    private static func label(_ minutes: Int) -> String {
        switch minutes {
        case 300: "5h"
        case 10080: "Weekly"
        case _ where minutes.isMultiple(of: 1440): "\(minutes / 1440)d"
        case _ where minutes.isMultiple(of: 60): "\(minutes / 60)h"
        default: "\(minutes)m"
        }
    }

    /// Nil for an error answer and for one that cannot be decoded.
    private static func decode<Result: Decodable>(_ type: Result.Type, _ line: Data) -> Answer<Result>? {
        guard let answer = try? JSONDecoder().decode(Answer<Result>.self, from: line), answer.error == nil else { return nil }
        return answer
    }

    private struct Header: Decodable {
        let id: Int?
        let method: String?
    }

    private struct Answer<Result: Decodable>: Decodable {
        let result: Result?
        let error: Empty?
    }

    private struct Empty: Decodable {}

    private struct AccountResult: Decodable {
        /// Only the type: the account also holds an email address.
        struct Account: Decodable {
            let type: String
        }

        /// Null when signed out. A missing key is not the same, and fails the read.
        let account: Account?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            account = try container.decode(Account?.self, forKey: .account)
        }

        private enum CodingKeys: CodingKey {
            case account
        }
    }

    private struct LimitsResult: Decodable {
        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Int?
            let resetsAt: Double?
        }

        struct Bucket: Decodable {
            let primary: Window?
            let secondary: Window?
        }

        struct ByID: Decodable {
            let codex: Bucket?
        }

        let rateLimits: Bucket?
        let rateLimitsByLimitId: ByID?
    }
}
