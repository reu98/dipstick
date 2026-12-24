import Foundation
import Testing

struct ReloadPolicyTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot(
        _ percent: Double? = 50, weekly: Double = 80, reset: TimeInterval = 600,
        status: QuotaProvider.Status = .ok, providers: [String] = ["claude"]
    ) -> Snapshot {
        Snapshot(generatedAt: start, providers: providers.map { id in
            QuotaProvider(id: id, name: id, status: status, groups: [QuotaGroup(windows: [
                QuotaWindow(label: "5h", remainingPercent: percent, resetsAt: start + reset, paused: false),
                QuotaWindow(label: "Weekly", remainingPercent: weekly, paused: false),
            ])])
        })
    }

    /// A policy that has made its first request and one routine request at `start`.
    private func settled(_ percent: Double? = 50) -> ReloadPolicy {
        var policy = ReloadPolicy()
        _ = policy.decide(snapshot(percent, weekly: 81), at: start)
        _ = policy.decide(snapshot(percent), at: start)
        return policy
    }

    @Test func firstSnapshotIsImmediate() {
        var policy = ReloadPolicy()
        #expect(policy.decide(snapshot(), at: start) == .now(immediate: true))
    }

    @Test func userRefreshIsImmediateEvenWithoutChanges() {
        var policy = settled()
        #expect(policy.decide(snapshot(), at: start + 1, userRefresh: true) == .now(immediate: true))
    }

    @Test func unchangedContentRequestsNothing() {
        var policy = settled()
        var later = snapshot()
        later.generatedAt = start + 3600
        #expect(policy.decide(later, at: start + 3600) == .nothing)
    }

    @Test func anUnchangedSnapshotAfterAnOutdatedOneIsImmediate() {
        var policy = settled()
        #expect(policy.decide(snapshot(), at: start + 5400) == .nothing)
        #expect(policy.decide(snapshot(), at: start + 10_801) == .now(immediate: true))
    }

    @Test func differencesWithinAMinuteOrAPercentAreNotChanges() {
        var policy = settled()
        #expect(policy.decide(snapshot(50.9, reset: 630), at: start + 500) == .nothing)
    }

    @Test func providerListAndStatusChangesAreImmediate() {
        var policy = settled()
        #expect(policy.decide(snapshot(providers: ["claude", "codex"]), at: start + 1) == .now(immediate: true))
        #expect(policy.decide(snapshot(status: .stale, providers: ["claude", "codex"]), at: start + 2) == .now(immediate: true))
    }

    @Test(arguments: zip([30.0, 29, 10, 9], [29.0, 30, 9, 10]))
    func crossingAThresholdIsImmediate(from: Double, to: Double) {
        var policy = settled(from)
        #expect(policy.decide(snapshot(to), at: start + 1) == .now(immediate: true))
    }

    @Test func routineChangesAreFiveMinutesApart() {
        var policy = settled()
        #expect(policy.decide(snapshot(49), at: start + 10) == .at(start + 300))
        // Several changes are folded into one request.
        #expect(policy.decide(snapshot(48, weekly: 70), at: start + 20) == .at(start + 300))
        #expect(policy.decide(snapshot(48, weekly: 70), at: start + 300) == .now(immediate: false))
        #expect(policy.decide(snapshot(47), at: start + 700) == .now(immediate: false))
    }

    @Test func aRevertedChangeRequestsNothing() {
        var policy = settled()
        #expect(policy.decide(snapshot(49), at: start + 10) == .at(start + 300))
        #expect(policy.decide(snapshot(), at: start + 20) == .nothing)
    }

    @Test func gainingOrLosingANumberIsRoutine() {
        var losing = settled(5)
        #expect(losing.decide(snapshot(nil), at: start + 10) == .at(start + 300))
        var gaining = settled(nil)
        #expect(gaining.decide(snapshot(5), at: start + 10) == .at(start + 300))
    }

    @Test func anImmediateRequestDoesNotMoveTheRoutineGap() {
        var policy = settled()
        #expect(policy.decide(snapshot(20), at: start + 200) == .now(immediate: true))
        #expect(policy.decide(snapshot(19), at: start + 210) == .at(start + 300))
    }

    private func single(
        _ percent: Double?, readAt: TimeInterval, reset: TimeInterval?, paused: Bool = false,
        status: QuotaProvider.Status = .ok
    ) -> Snapshot {
        Snapshot(generatedAt: start, providers: [
            QuotaProvider(id: "claude", name: "Claude", status: status, readAt: start + readAt, groups: [
                QuotaGroup(windows: [QuotaWindow(
                    label: "5h", remainingPercent: percent, resetsAt: reset.map { start + $0 }, paused: paused
                )]),
            ]),
        ])
    }

    @Test func anExpiredWindowGettingItsNumberBackIsRoutine() {
        var policy = ReloadPolicy()
        _ = policy.decide(single(40, readAt: 0, reset: 60), at: start)
        // The widget turns the cell into a dash by itself; nothing to ask for yet.
        #expect(policy.decide(single(40, readAt: 0, reset: 60), at: start + 300) == .nothing)
        #expect(policy.decide(single(40, readAt: 600, reset: 60), at: start + 600) == .now(immediate: false))
    }

    @Test func valuesOfAPausedWindowAreNotChanges() {
        var policy = ReloadPolicy()
        _ = policy.decide(single(40, readAt: 0, reset: 6000, paused: true), at: start)
        #expect(policy.decide(single(5, readAt: 1, reset: 9000, paused: true), at: start + 1) == .nothing)
    }

    @Test func valuesOfAnUnavailableProviderAreNotChanges() {
        var policy = ReloadPolicy()
        _ = policy.decide(single(40, readAt: 0, reset: 6000, status: .unavailable), at: start)
        #expect(policy.decide(single(5, readAt: 1, reset: nil, paused: true, status: .unavailable), at: start + 1) == .nothing)
    }

    @Test func aThresholdCrossedOverAResetIsImmediate() {
        var policy = ReloadPolicy()
        _ = policy.decide(single(5, readAt: 0, reset: 60), at: start)
        #expect(policy.decide(single(100, readAt: 600, reset: 18_600), at: start + 600) == .now(immediate: true))
    }

    @Test func theResetTimeOfAWindowWithoutANumberIsNotAChange() {
        var policy = ReloadPolicy()
        _ = policy.decide(single(nil, readAt: 0, reset: 6000), at: start)
        #expect(policy.decide(single(nil, readAt: 1, reset: 9000), at: start + 1) == .nothing)
    }
}
