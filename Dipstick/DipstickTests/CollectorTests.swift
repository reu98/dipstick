import Foundation
import Testing

@MainActor
struct CollectorTests {
    private final class Shell {
        var directories: [String]
        var reads = 0
        init(_ directories: [String]) { self.directories = directories }
    }

    private func collector(_ shell: Shell) -> Collector {
        Collector(readDirectories: { @MainActor in
            shell.reads += 1
            return shell.directories
        })
    }

    private func ids(_ collector: Collector) -> [String] {
        collector.store.snapshot(at: .now).providers.map(\.id)
    }

    @Test func nothingIsPublishedBeforeTheFirstDetection() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let collector = collector(Shell([directory.url.path]))
        var published = 0
        collector.onChange = { _ in published += 1 }

        collector.beat()
        await collector.refresh(rereadPath: false)
        #expect(published == 0)
        #expect(!collector.hasDetected)

        await collector.launch()
        #expect(published == 1)
        #expect(collector.hasDetected)
        #expect(ids(collector).isEmpty)
    }

    @Test func rowsAreAddedAndRemovedInFixedOrder() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        try directory.script("agy")
        let collector = collector(Shell([directory.url.path]))
        await collector.launch()
        #expect(ids(collector) == ["agy"])

        try directory.script("claude")
        let before = collector.changedAt
        collector.beat()
        #expect(collector.changedAt > before)
        collector.beat()
        #expect(ids(collector) == ["claude", "agy"])

        try FileManager.default.removeItem(atPath: directory.path("agy"))
        collector.beat()
        collector.beat()
        #expect(ids(collector) == ["claude"])
        #expect(collector.detected == ["claude": directory.path("claude")])
    }

    @Test func shellIsReadAtLaunchAndAgainOnlyWhenAsked() async throws {
        let first = try TemporaryDirectory(), second = try TemporaryDirectory()
        defer { first.remove(); second.remove() }
        try second.script("codex")
        let shell = Shell([first.url.path])
        let collector = collector(shell)
        await collector.launch()

        shell.directories = [second.url.path]
        collector.beat()
        await collector.refresh(rereadPath: false)
        #expect(shell.reads == 1)
        #expect(ids(collector).isEmpty)

        var changes: [Bool] = []
        collector.onChange = { changes.append($0) }
        await collector.refresh(rereadPath: true)
        #expect(changes == [true])
        #expect(shell.reads == 2)
        #expect(ids(collector) == ["codex"])
    }

    @Test func providerWithoutASourceHasNoDataYet() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        try directory.script("claude")
        let collector = collector(Shell([directory.url.path]))
        await collector.launch()
        let provider = try #require(collector.store.snapshot(at: .now).providers.first)
        #expect(provider.status == .unavailable)
        #expect(provider.reason == "no data yet")
    }
}
