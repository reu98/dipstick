import Foundation

nonisolated struct ProviderSource: Equatable {
    let id: String
    let name: String
    /// How long a reading stays fresh.
    let freshness: TimeInterval
    /// Beats from one read to the next; nil when the provider is not read on beats.
    var beatsPerRead: Int? = nil
    /// Least time between the starts of two scheduled reads.
    var routineGap: TimeInterval? = nil
    /// Least time between a read and one the user asked for, or one at launch.
    var manualGap: TimeInterval? = nil
    /// Least time between a read and one caused by a change of what it reads.
    var changeGap: TimeInterval = 30

    static let claude = ProviderSource(id: "claude", name: "Claude", freshness: 30 * 60, beatsPerRead: 2)
    static let codex = ProviderSource(id: "codex", name: "Codex", freshness: 12 * 60, beatsPerRead: 1)
    static let agy = ProviderSource(
        id: "agy", name: "Antigravity", freshness: 25 * 60,
        beatsPerRead: 2, routineGap: 10 * 60, manualGap: 60
    )

    /// In display order.
    static let all = [claude, codex, agy]
}

nonisolated enum ReadResult: Equatable {
    case success(groups: [QuotaGroup], readAt: Date)
    case failure
    /// The source knows there can be no reading. The groups name windows to draw as dashes.
    case unavailable(reason: String, groups: [QuotaGroup])
}

nonisolated struct QuotaStore {
    private struct State {
        var reading: (groups: [QuotaGroup], readAt: Date)?
        var latest: ReadResult?
    }

    private var sources: [ProviderSource] = []
    private var states: [String: State] = [:]

    /// The providers that are detected and on, in display order.
    mutating func setProviders(_ providers: [ProviderSource]) {
        sources = providers
        states = states.filter { id, _ in providers.contains { $0.id == id } }
    }

    mutating func apply(_ result: ReadResult, to id: String, at now: Date = .now) {
        guard sources.contains(where: { $0.id == id }) else { return }
        var state = states[id] ?? State()
        switch result {
        case let .success(groups, readAt):
            // A time in the future comes from a clock that was wrong, and would block every later reading.
            if readAt >= state.reading?.readAt ?? .distantPast || state.reading.map({ $0.readAt > now }) == true {
                state.reading = (limited(groups), readAt)
            }
            state.latest = result
        case .failure:
            state.latest = result
        case let .unavailable(reason, groups):
            state.latest = .unavailable(reason: reason, groups: limited(groups))
        }
        states[id] = state
    }

    func snapshot(at now: Date) -> Snapshot {
        Snapshot(generatedAt: now, providers: sources.map { provider(for: $0, at: now) })
    }

    private func provider(for source: ProviderSource, at now: Date) -> QuotaProvider {
        let state = states[source.id]
        let reading = state?.reading
        var provider = QuotaProvider(
            id: source.id, name: source.name, status: .ok,
            readAt: reading?.readAt, groups: reading?.groups ?? []
        )
        if case let .unavailable(reason, groups) = state?.latest {
            provider.status = .unavailable
            provider.reason = reason
            provider.groups = groups
        } else if let reading {
            if state?.latest == .failure {
                provider.status = .error
                provider.reason = "read error"
            } else if now.timeIntervalSince(reading.readAt) > source.freshness {
                provider.status = .stale
            }
        } else {
            provider.status = .unavailable
            provider.reason = "no data yet"
        }
        return provider
    }

    private func limited(_ groups: [QuotaGroup]) -> [QuotaGroup] {
        groups.map { group in
            var group = group
            for index in group.windows.indices {
                group.windows[index].remainingPercent = group.windows[index].remainingPercent.map { min(max($0, 0), 100) }
            }
            return group
        }
    }
}
