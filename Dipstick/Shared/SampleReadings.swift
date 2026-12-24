import Foundation

/// Fixed read results for checking the widget by eye, timed relative to `now`.
nonisolated enum SampleReadings: String, CaseIterable {
    case allProviders = "All providers"
    case thresholds = "Thresholds"
    case pausedWindow = "Paused window"
    case statuses = "Statuses"
    case resetSoon = "Reset soon"

    func results(at now: Date) -> [(source: ProviderSource, results: [ReadResult])] {
        func window(_ label: String, _ percent: Double?, resetsIn minutes: Double? = nil, paused: Bool = false) -> QuotaWindow {
            QuotaWindow(label: label, remainingPercent: percent, resetsAt: minutes.map { now + $0 * 60 }, paused: paused)
        }
        func pair(_ short: Double, _ weekly: Double, label: String? = nil) -> QuotaGroup {
            QuotaGroup(label: label, windows: [
                window("5h", short, resetsIn: 134), window("Weekly", weekly, resetsIn: 3 * 24 * 60),
            ])
        }
        func read(_ groups: QuotaGroup..., minutesAgo: Double = 0) -> ReadResult {
            .success(groups: groups, readAt: now - minutesAgo * 60)
        }

        let claude = read(pair(62.4, 81))
        let codex = read(pair(45, 70))
        let agy = read(pair(80.2, 84.1, label: "Gemini"), pair(55, 90, label: "Claude + GPT"))

        switch self {
        case .allProviders:
            return [(.claude, [claude]), (.codex, [codex]), (.agy, [agy])]
        case .thresholds:
            return [(.claude, [read(pair(30, 29))]), (.codex, [read(pair(9, 10))]), (.agy, [agy])]
        case .pausedWindow:
            let exhausted = QuotaGroup(label: "Claude + GPT", windows: [
                window("5h", nil, paused: true), window("Weekly", 0, resetsIn: 26 * 60),
            ])
            return [(.claude, [claude]), (.codex, [codex]), (.agy, [read(pair(80.2, 84.1, label: "Gemini"), exhausted)])]
        case .statuses:
            let partial = QuotaGroup(windows: [window("5h", 62.4, resetsIn: 134), window("Weekly", nil)])
            return [
                (.claude, [read(partial, minutesAgo: 40)]),
                (.codex, [codex, .failure]),
                (.agy, [.unavailable(reason: "not signed in", groups: [])]),
            ]
        case .resetSoon:
            let soon = QuotaGroup(windows: [window("5h", 12, resetsIn: 3), window("Weekly", 70, resetsIn: 61)])
            let later = QuotaGroup(windows: [window("5h", 45, resetsIn: 10), window("Weekly", 70, resetsIn: 26 * 60)])
            return [(.claude, [read(soon)]), (.codex, [read(later)])]
        }
    }

    func store(at now: Date) -> QuotaStore {
        let samples = results(at: now)
        var store = QuotaStore()
        store.setProviders(samples.map(\.source))
        for sample in samples {
            for result in sample.results { store.apply(result, to: sample.source.id) }
        }
        return store
    }
}
