import Foundation
import Testing

struct ProviderDetectorTests {
    private func detect(_ directories: [String]) -> [String: String] {
        ProviderDetector.detect(["claude", "codex"], in: directories)
    }

    @Test func firstDirectoryWins() throws {
        let first = try TemporaryDirectory(), second = try TemporaryDirectory()
        defer { first.remove(); second.remove() }
        let claude = try first.script("claude")
        try second.script("claude")
        let codex = try second.script("codex")
        #expect(detect([first.url.path, second.url.path]) == ["claude": claude, "codex": codex])
    }

    @Test func linkIsKeptAsFound() throws {
        let real = try TemporaryDirectory(), bin = try TemporaryDirectory()
        defer { real.remove(); bin.remove() }
        try FileManager.default.createSymbolicLink(atPath: bin.path("claude"), withDestinationPath: try real.script("claude-1.0"))
        #expect(detect([bin.url.path]) == ["claude": bin.path("claude")])
    }

    @Test func directoriesAndNonExecutableFilesArePassedOver() throws {
        let first = try TemporaryDirectory(), second = try TemporaryDirectory()
        defer { first.remove(); second.remove() }
        try FileManager.default.createDirectory(atPath: first.path("claude"), withIntermediateDirectories: false)
        try first.script("codex", executable: false)
        let claude = try second.script("claude"), codex = try second.script("codex")
        #expect(detect([first.url.path, second.url.path]) == ["claude": claude, "codex": codex])
    }

    @Test func emptyAndRelativeEntriesAreIgnored() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        try directory.script("claude")
        let manager = FileManager.default
        let relative = String(repeating: "../", count: manager.currentDirectoryPath.split(separator: "/").count)
            + directory.url.path.dropFirst()
        #expect(detect(["", relative, "."]).isEmpty)
    }

    @Test func nothingFoundAndMovedCLI() throws {
        let first = try TemporaryDirectory(), second = try TemporaryDirectory()
        defer { first.remove(); second.remove() }
        let directories = [first.url.path, second.url.path]
        #expect(detect(directories).isEmpty)
        let claude = try first.script("claude")
        #expect(detect(directories) == ["claude": claude])
        try FileManager.default.moveItem(atPath: claude, toPath: second.path("claude"))
        #expect(detect(directories) == ["claude": second.path("claude")])
    }
}
