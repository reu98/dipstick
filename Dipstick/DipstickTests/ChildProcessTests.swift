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
