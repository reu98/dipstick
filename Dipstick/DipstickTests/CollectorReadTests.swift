import Foundation
import Testing

@MainActor
struct CollectorReadTests {
    /// Answers with `result`, and holds the read while there is none.
    private final class StandIn {
        var result: ReadResult?
        var starts = 0
        var cancellations = 0
        var paths: [(String, [String])] = []

        init(_ result: ReadResult? = nil) { self.result = result }

        var source: Collector.Source {
            { path, searchPath in await self.read(path, searchPath) }
        }

        private func read(_ path: String, _ searchPath: [String]) async -> ReadResult {
            starts += 1
            paths.append((path, searchPath))
            while result == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            if Task.isCancelled { cancellations += 1 }
            return result ?? .failure
        }
    }

    private let success = ReadResult.success(
        groups: [QuotaGroup(windows: [QuotaWindow(label: "5h", remainingPercent: 50, paused: false)])],
        readAt: .now
    )

    private let directory: TemporaryDirectory

    private let suite = "dipstick-tests-\(UUID().uuidString)"
    private let preferences: Preferences

    init() throws {
        directory = try TemporaryDirectory()
        try directory.script("claude")
        preferences = Preferences(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    private func cleanUp() {
        directory.remove()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func collector(
        _ sources: [String: StandIn], providers: [ProviderSource] = ProviderSource.all,
        timeLimit: Duration = .seconds(20), wakeDelay: Duration = .seconds(5), beatInterval: Duration = .seconds(300)
    ) -> Collector {
        let path = directory.url.path
        return Collector(
            readDirectories: { [path] }, sources: sources.mapValues(\.source),
            preferences: preferences, providers: providers,
            timeLimit: timeLimit, wakeDelay: wakeDelay, beatInterval: beatInterval
        )
    }

    private func status(_ id: String, _ collector: Collector) -> QuotaProvider.Status? {
        collector.store.snapshot(at: .now).providers.first { $0.id == id }?.status
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    @Test func providersAreReadOnLaunchIndependently() async throws {
        defer { cleanUp() }
        try directory.script("agy")
        let claude = StandIn(), agy = StandIn(success)
        let collector = collector(["claude": claude, "agy": agy])
        defer { collector.stop() }
        await collector.launch()
        try await until { status("agy", collector) == .ok }
        #expect(claude.starts == 1)
        #expect(status("claude", collector) == .unavailable)
        #expect(claude.paths.first?.0 == directory.path("claude"))
        #expect(claude.paths.first?.1 == [directory.url.path])
    }

    @Test func aRunningReadIsNotDoubled() async throws {
        defer { cleanUp() }
        let claude = StandIn()
        let collector = collector(["claude": claude])
        defer { collector.stop() }
        await collector.launch()
        await collector.refresh(rereadPath: false)
        try await settle()
        #expect(claude.starts == 1)
    }

    @Test func aReadOverTheTimeLimitFailsWithoutARetry() async throws {
        defer { cleanUp() }
        let claude = StandIn(success)
        let collector = collector(["claude": claude], timeLimit: .milliseconds(50))
        defer { collector.stop() }
        await collector.launch()
        try await until { status("claude", collector) == .ok }
        claude.result = nil
        await collector.refresh(rereadPath: false)
        try await until { status("claude", collector) == .error }
        try await settle()
        #expect(claude.starts == 2)
        #expect(claude.cancellations == 1)
    }

    @Test func theResultOfAProviderThatDisappearedIsDiscarded() async throws {
        defer { cleanUp() }
        let claude = StandIn()
        let collector = collector(["claude": claude])
        defer { collector.stop() }
        var published = 0
        await collector.launch()
        try await until { claude.starts == 1 }
        try FileManager.default.removeItem(atPath: directory.path("claude"))
        collector.beat()
        collector.beat()
        collector.onChange = { _ in published += 1 }
        try await until { claude.cancellations == 1 }
        try await settle()
        #expect(published == 0)
        #expect(status("claude", collector) == nil)
    }

    @Test func manualRefreshSignalsOnceAfterAllRunningReads() async throws {
        defer { cleanUp() }
        try directory.script("codex")
        let claude = StandIn(), codex = StandIn(success)
        let collector = collector(["claude": claude, "codex": codex])
        defer { collector.stop() }
        var signals: [Bool] = []
        await collector.launch()
        try await until { status("codex", collector) == .ok }
        collector.onChange = { signals.append($0) }

        // Claude's read is from the launch and still running; Codex gets a new one.
        await collector.refresh(rereadPath: false)
        try await until { codex.starts == 2 }
        try await settle()
        #expect(!signals.contains(true))
        claude.result = success
        try await until { signals.contains(true) }
        try await settle()
        #expect(signals.filter { $0 }.count == 1)
        #expect(signals.last == true)
    }

    @Test func manualRefreshWithoutReadsSignalsAtOnce() async throws {
        defer { cleanUp() }
        let collector = collector([:])
        defer { collector.stop() }
        await collector.launch()
        var signals: [Bool] = []
        collector.onChange = { signals.append($0) }
        await collector.refresh(rereadPath: false)
        #expect(signals == [true])
    }

    @Test func onlyTheLastOfSeveralWakesCountsAfterADelay() async throws {
        defer { cleanUp() }
        let claude = StandIn(success)
        let collector = collector(["claude": claude], wakeDelay: .milliseconds(200))
        defer { collector.stop() }
        await collector.launch()
        try await until { claude.starts == 1 }

        try directory.script("codex")
        collector.sleep()
        collector.wake()
        collector.wake()
        try await settle()
        #expect(claude.starts == 1)
        try await until { claude.starts == 2 }
        #expect(status("codex", collector) != nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(claude.starts == 2)
    }

    @Test func theBeatDoesNotWaitForTheLaunchReads() async throws {
        defer { cleanUp() }
        let collector = collector(["claude": StandIn()], beatInterval: .milliseconds(20))
        defer { collector.stop() }
        await collector.launch()
        try directory.script("codex")
        try await until { status("codex", collector) != nil }
    }

    @Test func aReadThatIsSlightlyEarlyStartsLater() async throws {
        defer { cleanUp() }
        var claude = ProviderSource.claude
        claude.beatsPerRead = 1
        claude.routineGap = 0.3
        let standIn = StandIn(success)
        let collector = collector(["claude": standIn], providers: [claude])
        defer { collector.stop() }
        await collector.launch()
        try await until { status("claude", collector) == .ok }
        collector.beat()
        #expect(standIn.starts == 1)
        try await until { standIn.starts == 2 }
    }

    @Test(arguments: [(30.0, false), (90.0, true), (-3600.0, true)])
    func theRememberedAntigravityReadLimitsTheLaunch(age: TimeInterval, reads: Bool) async throws {
        defer { cleanUp() }
        try directory.script("codex")
        try directory.script("agy")
        preferences.lastAgyRead = Date.now - age
        let codex = StandIn(success), agy = StandIn(success)
        let collector = collector(["codex": codex, "agy": agy])
        defer { collector.stop() }
        await collector.launch()
        try await until { codex.starts == 1 }
        try await settle()
        #expect(agy.starts == (reads ? 1 : 0))
    }

    @Test func onlyAnAntigravityReadIsRemembered() async throws {
        defer { cleanUp() }
        try directory.script("codex")
        let first = collector(["claude": StandIn(success), "codex": StandIn(success)])
        await first.launch()
        first.stop()
        #expect(preferences.lastAgyRead == nil)

        try directory.script("agy")
        let agy = StandIn(success)
        let second = collector(["agy": agy])
        await second.launch()
        try await until { agy.starts == 1 }
        second.stop()

        let third = collector(["agy": agy])
        defer { third.stop() }
        await third.launch()
        try await settle()
        #expect(agy.starts == 1)
    }

    @Test func aRequestReadsOnlyThatProvider() async throws {
        defer { cleanUp() }
        try directory.script("codex")
        let claude = StandIn(success), codex = StandIn(success)
        let collector = collector(["claude": claude, "codex": codex])
        defer { collector.stop() }
        collector.read("claude", because: .manual)
        #expect(claude.starts == 0)
        await collector.launch()
        try await until { claude.starts == 1 && codex.starts == 1 }
        try await settle()
        collector.read("claude", because: .manual)
        try await until { claude.starts == 2 }
        #expect(codex.starts == 1)
        collector.stop()
        collector.read("claude", because: .manual)
        try await settle()
        #expect(claude.starts == 2)
    }

    @Test(arguments: [(false, false), (true, false), (false, true)])
    func changesInARow(manualRead: Bool, turnedOff: Bool) async throws {
        defer { cleanUp() }
        var provider = ProviderSource.claude
        provider.changeGap = 0.5
        let claude = StandIn(success)
        let collector = collector(["claude": claude], providers: [provider])
        defer { collector.stop() }
        await collector.launch()
        try await until { status("claude", collector) == .ok }
        try await Task.sleep(for: .milliseconds(600))
        for _ in 0..<3 { collector.read("claude", because: .change) }
        try await until { claude.starts == 2 }
        if manualRead { collector.read("claude", because: .manual) }
        if turnedOff { collector.setEnabled(false, for: "claude") }
        try await Task.sleep(for: .milliseconds(800))
        // The launch, the first change, and then either the delayed change or what replaced it.
        #expect(claude.starts == (turnedOff ? 2 : 3))
    }

    @Test func stopEndsEveryRead() async throws {
        defer { cleanUp() }
        try directory.script("codex")
        let claude = StandIn(), codex = StandIn()
        let collector = collector(["claude": claude, "codex": codex])
        await collector.launch()
        try await until { claude.starts == 1 && codex.starts == 1 }
        collector.stop()
        try await until { claude.cancellations == 1 && codex.cancellations == 1 }
    }

    @Test func stopEndsALoginShellRunInProgress() async throws {
        defer { cleanUp() }
        var started = false, cancelled = false, published = false
        let collector = Collector(readDirectories: { @MainActor in
            started = true
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            cancelled = true
            return []
        }, preferences: preferences)
        collector.onChange = { _ in published = true }
        let launch = Task { await collector.launch() }
        try await until { started }
        collector.stop()
        await launch.value
        #expect(cancelled)
        #expect(!published)
    }
}
