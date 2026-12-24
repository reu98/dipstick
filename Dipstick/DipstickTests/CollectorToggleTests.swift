import Foundation
import Testing

@MainActor
struct CollectorToggleTests {
    private final class StandIn {
        var result: ReadResult?
        var starts = 0
        var cancellations = 0

        var source: Collector.Source {
            { _, _ in await self.read() }
        }

        private func read() async -> ReadResult {
            starts += 1
            while result == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            if Task.isCancelled { cancellations += 1 }
            return result ?? .failure
        }
    }

    private let directory: TemporaryDirectory
    private let suite = "dipstick-tests-\(UUID().uuidString)"
    private let preferences: Preferences

    init() throws {
        directory = try TemporaryDirectory()
        try directory.script("claude")
        try directory.script("codex")
        preferences = Preferences(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    private func cleanUp() {
        directory.remove()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func collector(_ sources: [String: StandIn] = [:], providers: [ProviderSource] = ProviderSource.all) -> Collector {
        let path = directory.url.path
        return Collector(
            readDirectories: { [path] }, sources: sources.mapValues(\.source),
            preferences: preferences, providers: providers
        )
    }

    private func ids(_ collector: Collector) -> [String] {
        collector.store.snapshot(at: .now).providers.map(\.id)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    @Test func turningOffRemovesTheRowAndDiscardsItsRead() async throws {
        defer { cleanUp() }
        let claude = StandIn()
        let collector = collector(["claude": claude])
        defer { collector.stop() }
        await collector.launch()
        try await until { claude.starts == 1 }
        var published = 0
        collector.onChange = { _ in published += 1 }

        collector.setEnabled(false, for: "claude")
        #expect(ids(collector) == ["codex"])
        #expect(collector.detected.keys.contains("claude"))
        try await until { claude.cancellations == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(published == 1)
        await collector.refresh(rereadPath: false)
        #expect(claude.starts == 1)
    }

    @Test func turningOnAddsTheRowAndReadsItWithinTheGaps() async throws {
        defer { cleanUp() }
        var slow = ProviderSource.codex
        slow.manualGap = 3600
        let claude = StandIn(), codex = StandIn()
        claude.result = .failure
        codex.result = .failure
        let collector = collector(["claude": claude, "codex": codex], providers: [.claude, slow])
        defer { collector.stop() }
        await collector.launch()
        try await until { claude.starts == 1 && codex.starts == 1 }

        for id in ["claude", "codex"] {
            collector.setEnabled(false, for: id)
            collector.setEnabled(true, for: id)
        }
        #expect(ids(collector) == ["claude", "codex"])
        try await until { claude.starts == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(codex.starts == 1)
    }

    @Test func theChoiceSurvivesARelaunchAndAMissingCLI() async throws {
        defer { cleanUp() }
        let first = collector()
        await first.launch()
        first.setEnabled(false, for: "claude")
        first.stop()

        let second = collector()
        defer { second.stop() }
        await second.launch()
        #expect(second.disabled == ["claude"])
        #expect(ids(second) == ["codex"])

        try FileManager.default.removeItem(atPath: directory.path("claude"))
        await second.refresh(rereadPath: false)
        try directory.script("claude")
        await second.refresh(rereadPath: false)
        #expect(ids(second) == ["codex"])
        #expect(second.detected.count == 2)
    }
}
