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

    private var requested: DisplayedContent?
    private var lastRoutine: Date?

    mutating func decide(_ snapshot: Snapshot, at now: Date, userRefresh: Bool = false) -> Decision {
        let content = DisplayedContent(snapshot)
        let immediate: Bool
        if userRefresh {
            immediate = true
        } else if content == requested {
            return .nothing
        } else if let requested, !content.isUrgent(after: requested) {
            if let lastRoutine, now < lastRoutine + Self.routineGap {
                return .at(lastRoutine + Self.routineGap)
            }
            immediate = false
        } else {
            immediate = true
        }
        requested = content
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

    init(_ snapshot: Snapshot) {
        func minute(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 60) }
        providers = snapshot.providers.map { provider in
            Provider(
                id: provider.id, name: provider.name, status: provider.status, reason: provider.reason,
                staleSince: provider.status == .stale ? provider.readAt.map(minute) : nil,
                groups: provider.groups.map { group in
                    Group(label: group.label, windows: group.windows.map {
                        Window(label: $0.label, percent: $0.remainingPercent.map { Int($0) },
                               resetMinute: $0.resetsAt.map(minute), paused: $0.paused)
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
