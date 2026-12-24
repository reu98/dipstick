import Foundation

/// Decides when the app asks the system to redraw the widget.
nonisolated struct ReloadPolicy {
    static let routineGap: TimeInterval = 5 * 60

    enum Decision: Equatable {
        /// Also cancels any pending request.
        case nothing
        case now(immediate: Bool)
        case at(Date)
    }

    private var requested: (snapshot: Snapshot, at: Date)?
    private var lastRoutine: Date?
    private var lastEvaluated: Date?

    mutating func decide(_ snapshot: Snapshot, at now: Date, userRefresh: Bool = false) -> Decision {
        // Both are read as of now: the widget expires windows of the snapshot it holds by itself.
        let content = DisplayedContent(snapshot, at: now)
        let held = requested.map { DisplayedContent($0.snapshot, at: now) }
        // By then the widget says it is not updating, whether or not a number changed.
        let wasOutdated = lastEvaluated.map { now.timeIntervalSince($0) > WidgetContent.outdatedAfter } ?? false
        lastEvaluated = now
        let immediate: Bool
        if userRefresh || wasOutdated {
            immediate = true
        } else if content == held {
            return .nothing
        // Levels are compared with those shown at that request: a window that expired since
        // then has none now, which would hide a threshold crossed over its reset.
        } else if let requested, !content.isUrgent(after: DisplayedContent(requested.snapshot, at: requested.at)) {
            if let lastRoutine, now < lastRoutine + Self.routineGap {
                return .at(lastRoutine + Self.routineGap)
            }
            immediate = false
        } else {
            immediate = true
        }
        requested = (snapshot, now)
        if !immediate { lastRoutine = now }
        return .now(immediate: immediate)
    }
}

/// The parts of a snapshot that can change what is drawn.
private nonisolated struct DisplayedContent: Equatable {
    struct Window: Equatable {
        let label: String
        let percent: Int?
        let resetMinute: Int?
        let paused: Bool

        var level: Int? {
            percent.map { $0 >= 30 ? 0 : $0 >= 10 ? 1 : 2 }
        }
    }

    struct Group: Equatable {
        let label: String?
        let windows: [Window]
    }

    struct Provider: Equatable {
        let id: String
        let name: String
        let status: QuotaProvider.Status
        let reason: String?
        let staleSince: Int?
        let groups: [Group]
    }

    let providers: [Provider]

    init(_ snapshot: Snapshot, at now: Date) {
        func minute(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 60) }
        providers = snapshot.providers.map { provider in
            Provider(
                id: provider.id, name: provider.name, status: provider.status, reason: provider.reason,
                staleSince: provider.status == .stale ? provider.readAt.map(minute) : nil,
                groups: provider.groups.map { group in
                    Group(label: group.label, windows: group.windows.map { window in
                        // Values the widget does not draw must not count as changes.
                        let unavailable = provider.status == .unavailable
                        let expired = window.resetsAt.map { $0 <= now && (provider.readAt ?? .distantPast) <= $0 } ?? false
                        let hidden = unavailable || window.paused || expired || window.remainingPercent == nil
                        return Window(
                            label: window.label,
                            percent: hidden ? nil : window.remainingPercent.map { Int($0) },
                            resetMinute: hidden ? nil : window.resetsAt.flatMap { $0 > now ? minute($0) : nil },
                            paused: !unavailable && window.paused
                        )
                    })
                }
            )
        }
    }

    /// The provider list or a status differs, or a window crossed a threshold.
    func isUrgent(after old: DisplayedContent) -> Bool {
        guard providers.map(\.id) == old.providers.map(\.id),
              providers.map(\.status) == old.providers.map(\.status) else { return true }
        return zip(providers, old.providers).contains { provider, oldProvider in
            provider.groups.contains { group in
                let oldWindows = oldProvider.groups.first { $0.label == group.label }?.windows ?? []
                return group.windows.contains { window in
                    guard let level = window.level,
                          let oldLevel = oldWindows.first(where: { $0.label == window.label })?.level
                    else { return false }
                    return level != oldLevel
                }
            }
        }
    }
}
