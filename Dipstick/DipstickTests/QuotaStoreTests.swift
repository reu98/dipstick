import Foundation
import Testing

struct QuotaStoreTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func groups(_ percent: Double?) -> [QuotaGroup] {
        [QuotaGroup(windows: [QuotaWindow(label: "5h", remainingPercent: percent, paused: false)])]
    }

    private func success(_ percent: Double, age: TimeInterval = 0) -> ReadResult {
        .success(groups: groups(percent), readAt: now - age)
    }

    private func provider(_ results: ReadResult..., source: ProviderSource = .claude) -> QuotaProvider {
        var store = QuotaStore()
        store.setProviders([source])
        for result in results { store.apply(result, to: source.id, at: now) }
        return store.snapshot(at: now).providers[0]
    }

    private func percent(_ provider: QuotaProvider) -> Double? {
        provider.groups.first?.windows.first?.remainingPercent
    }

    @Test func unavailableResultWinsOverReading() {
        let result = provider(success(50), .unavailable(reason: "not signed in", groups: groups(nil)))
        #expect(result.status == .unavailable)
        #expect(result.reason == "not signed in")
        #expect(result.groups == groups(nil))
    }

    @Test func noReadingIsUnavailable() {
        for result in [provider(), provider(.failure)] {
            #expect(result.status == .unavailable)
            #expect(result.reason == "no data yet")
            #expect(result.readAt == nil)
            #expect(result.groups.isEmpty)
        }
    }

    @Test func failureKeepsEarlierReading() {
        let result = provider(success(50, age: 60), .failure)
        #expect(result.status == .error)
        #expect(result.reason == "read error")
        #expect(result.readAt == now - 60)
        #expect(percent(result) == 50)
    }

    @Test(arguments: zip([ProviderSource.claude, .codex, .agy], [30.0, 12, 25]))
    func freshnessBoundary(source: ProviderSource, minutes: Double) {
        let fresh = provider(success(50, age: minutes * 60), source: source)
        #expect(fresh.status == .ok)
        #expect(fresh.reason == nil)
        let old = provider(success(50, age: minutes * 60 + 1), source: source)
        #expect(old.status == .stale)
        #expect(old.reason == nil)
        #expect(percent(old) == 50)
    }

    @Test func olderSuccessDoesNotReplaceNewer() {
        let result = provider(success(50, age: 60), .failure, success(90, age: 120))
        #expect(result.status == .ok)
        #expect(result.readAt == now - 60)
        #expect(percent(result) == 50)
    }

    @Test func newerSuccessReplaces() {
        #expect(percent(provider(success(50, age: 60), success(40))) == 40)
    }

    @Test func aReadingFromTheFutureIsReplaced() {
        let result = provider(success(50, age: -60), success(40, age: 60))
        #expect(result.readAt == now - 60)
        #expect(percent(result) == 40)
    }

    @Test(arguments: zip([-5.0, 0.4, 80.2, 120], [0.0, 0.4, 80.2, 100]))
    func limitsPercent(input: Double, expected: Double) {
        #expect(percent(provider(success(input))) == expected)
        #expect(percent(provider(.unavailable(reason: "x", groups: groups(input)))) == expected)
    }

    @Test func providersAreIndependentAndOrdered() {
        var store = QuotaStore()
        store.setProviders([.claude, .codex])
        store.apply(success(50), to: "codex", at: now)
        store.apply(success(60), to: "claude", at: now)
        store.apply(.failure, to: "claude")
        let snapshot = store.snapshot(at: now)
        #expect(snapshot.generatedAt == now)
        #expect(snapshot.providers.map(\.name) == ["Claude", "Codex"])
        #expect(snapshot.providers.map(\.status) == [.error, .ok])
    }

    @Test func removingAProviderDropsItsState() {
        var store = QuotaStore()
        store.setProviders([.claude, .codex])
        store.apply(success(50), to: "claude")
        store.setProviders([.codex])
        store.apply(success(60), to: "claude", at: now)
        #expect(store.snapshot(at: now).providers.map(\.id) == ["codex"])
        store.setProviders([.claude, .codex])
        #expect(store.snapshot(at: now).providers[0].reason == "no data yet")
    }
}
