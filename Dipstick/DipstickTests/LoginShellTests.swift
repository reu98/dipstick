import Foundation
import Testing

struct LoginShellTests {
    private let fallback = ["/fallback"]

    /// Stands in for the shell: it is given `-ilc` and the command as its second argument.
    private func read(_ body: String, timeLimit: Duration = .seconds(10)) async throws -> LoginShell.Result {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        return await LoginShell.read(shell: try directory.script("shell", body), timeLimit: timeLimit, fallback: fallback)
    }

    @Test func noiseAroundTheMarkersIsIgnored() async throws {
        let result = try await read("unset CLAUDE_CONFIG_DIR; echo welcome; PATH=/a:/b; eval \"$2\"; echo goodbye")
        #expect(result == LoginShell.Result(directories: ["/a", "/b"], succeeded: true))
    }

    @Test(arguments: ["echo /a:/b", "PATH=; eval \"$2\"", "PATH=/a; eval \"$2\"; exit 1", "exit 1"])
    func failureUsesTheFallback(body: String) async throws {
        #expect(try await read(body) == LoginShell.Result(directories: fallback, succeeded: false))
    }

    @Test(arguments: [
        ("export CLAUDE_CONFIG_DIR=/c", "/c"), ("export CLAUDE_CONFIG_DIR='/c d'", "/c d"),
        ("unset CLAUDE_CONFIG_DIR", nil), ("export CLAUDE_CONFIG_DIR=", nil), ("export CLAUDE_CONFIG_DIR=c/d", nil),
    ] as [(String, String?)])
    func configurationDirectory(setting: String, expected: String?) async throws {
        let result = try await read("\(setting); PATH=/a; echo noise; eval \"$2\"; echo noise")
        #expect(result == LoginShell.Result(directories: ["/a"], succeeded: true, configDirectory: expected))
    }

    @Test func theFallbackHasNoConfigurationDirectory() async throws {
        #expect(try await read("export CLAUDE_CONFIG_DIR=/c; eval \"$2\"; exit 1").configDirectory == nil)
    }

    @Test func hangUsesTheFallback() async throws {
        let result = try await read("sleep 30", timeLimit: .milliseconds(300))
        #expect(result == LoginShell.Result(directories: fallback, succeeded: false))
    }

    @Test func accountShellIsAnAbsolutePath() {
        #expect(LoginShell.accountShell.hasPrefix("/"))
    }
}
