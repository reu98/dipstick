import Foundation
import Testing

struct ChildProcessTests {
    private func sh(_ command: String, searchPath: [String]? = nil, timeLimit: Duration? = .seconds(10)) async throws -> ChildProcess.Output {
        try await ChildProcess.run("/bin/sh", arguments: ["-c", command], searchPath: searchPath, timeLimit: timeLimit)
    }

    private func text(_ output: ChildProcess.Output) -> String { String(decoding: output.data, as: UTF8.self) }

    /// The pid a script wrote to the file, once it is there.
    private func pid(in file: String) async throws -> pid_t {
        for _ in 0..<500 {
            if let line = try? String(contentsOfFile: file, encoding: .utf8), line.hasSuffix("\n"),
               let pid = pid_t(line.dropLast()) { return pid }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private func isGone(_ pid: pid_t) async throws -> Bool {
        for _ in 0..<500 {
            if kill(pid, 0) != 0 { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test func outputAndExitCode() async throws {
        let output = try await sh("echo hello; exit 3")
        #expect(text(output) == "hello\n")
        #expect(output.status == 3)
    }

    @Test func programThatCannotStart() async {
        await #expect(throws: (any Error).self) { try await ChildProcess.run("/nonexistent/program") }
    }

    @Test func cancellationEndsTheChildAndItsChild() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let file = directory.path("pid")
        let task = Task { try await sh("sleep 30 & echo $! > '\(file)'; wait", timeLimit: nil) }
        let grandchild = try await pid(in: file)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await isGone(grandchild))
    }

    @Test func timeLimitEndsTheChildAndItsChild() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let file = directory.path("pid")
        await #expect(throws: ChildProcess.TimedOut.self) {
            try await sh("sleep 30 & echo $! > '\(file)'; wait", timeLimit: .seconds(1))
        }
        #expect(try await isGone(try await pid(in: file)))
    }

    @Test func shellThatIgnoresSIGTERM() async {
        await #expect(throws: ChildProcess.TimedOut.self) {
            try await sh("trap '' TERM; while :; do sleep 1; done", timeLimit: .milliseconds(300))
        }
    }

    @Test func exitWhileABackgroundJobKeepsTheOutputOpen() async throws {
        let output = try await sh("sleep 30 & echo $!", timeLimit: .seconds(5))
        let job = try #require(pid_t(text(output).dropLast()))
        kill(job, SIGKILL)
        #expect(output.status == 0)
    }

    @Test func outputLargerThanAPipeBuffer() async throws {
        let output = try await sh("head -c 1000000 /dev/zero")
        #expect(output.data.count == 1_000_000)
    }

    @Test func childSeesThePATHItWasGiven() async throws {
        let output = try await sh("printf %s \"$PATH\"", searchPath: ["/one", "/two"])
        #expect(text(output) == "/one:/two")
    }

    /// Lines in the order they arrived, with nil for the end of output.
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var received: [String?] = []

        var all: [String?] { lock.withLock { received } }
        func add(_ line: Data?) { lock.withLock { received.append(line.map { String(decoding: $0, as: UTF8.self) }) } }

        func waitFor(_ count: Int) async throws {
            for _ in 0..<500 where all.count < count { try await Task.sleep(for: .milliseconds(10)) }
            #expect(all.count >= count)
        }
    }

    @Test(arguments: [
        ("printf o; sleep 0.2; printf 'ne\\n'", ["one"]),
        ("printf 'one\\ntwo\\n\\nthree\\npartial'", ["one", "two", "", "three"]),
        ("echo last; exit 1", ["last"]),
    ])
    func eachCompleteLineThenNil(script: String, expected: [String]) async throws {
        let lines = Lines()
        _ = try await ChildProcess.run("/bin/sh", arguments: ["-c", script], timeLimit: .seconds(10)) { lines.add($0) }
        #expect(lines.all == expected + [nil])
    }

    @Test func nilArrivesOnceWhileTheProcessStaysAlive() async throws {
        let lines = Lines()
        let task = Task {
            try await ChildProcess.run("/bin/sh", arguments: ["-c", "echo one; exec >&-; sleep 30"]) { lines.add($0) }
        }
        try await lines.waitFor(2)
        #expect(lines.all == ["one", nil])
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(lines.all == ["one", nil])
    }

    @Test func aScriptAnswersWhatIsWrittenToItsInput() async throws {
        let input = Pipe(), lines = Lines()
        let task = Task {
            try await ChildProcess.run(
                "/bin/sh", arguments: ["-c", "while read -r line; do echo \"got $line\"; done"],
                input: input, timeLimit: .seconds(10)
            ) { lines.add($0) }
        }
        try input.fileHandleForWriting.write(contentsOf: Data("ping\n".utf8))
        try await lines.waitFor(1)
        #expect(lines.all == ["got ping"])
        try input.fileHandleForWriting.close()
        #expect(try await task.value.status == 0)
    }

    @Test func childReadingItsInputEndsWhenTheAppsEndCloses() async throws {
        let input = Pipe()
        let task = Task {
            try await ChildProcess.run("/bin/cat", input: input, timeLimit: .seconds(5))
        }
        try await Task.sleep(for: .milliseconds(200))
        try input.fileHandleForWriting.close()
        #expect(try await task.value.status == 0)
    }
}
