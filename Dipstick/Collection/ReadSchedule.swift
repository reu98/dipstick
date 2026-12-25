import Foundation

/// Decides whether a provider is read now, later or not at all. Gaps run from one start to the next.
nonisolated struct ReadSchedule {
    enum Cause: String {
        case launch, wake, beat, manual, change
    }

    enum Decision: Equatable {
        case skip, start
        case startAt(Date)
    }

    /// Beats are only nearly 5 minutes apart, so a routine read this close to its gap waits instead of being lost.
    private static let longestWait: TimeInterval = 30

    private(set) var beat = 0
    // Never cleared, so that turning a provider off and on cannot get around its gap.
    private var lastStart: [String: Date]

    init(lastStart: [String: Date] = [:]) {
        self.lastStart = lastStart
    }

    mutating func nextBeat() { beat += 1 }
    mutating func restartBeats() { beat = 0 }
    mutating func started(_ id: String, at time: Date) { lastStart[id] = time }

    func decide(_ source: ProviderSource, cause: Cause, isRunning: Bool, at now: Date) -> Decision {
        if cause == .beat {
            guard let interval = source.beatsPerRead, beat.isMultiple(of: interval) else { return .skip }
        }
        // Delayed even while a read runs: that one may have started before the change.
        if cause == .change {
            guard let last = lastStart[source.id], last <= now, now < last + source.changeGap else { return .start }
            return .startAt(last + source.changeGap)
        }
        if isRunning { return .skip }
        let isRoutine = cause == .wake || cause == .beat
        guard let last = lastStart[source.id], last <= now, let gap = isRoutine ? source.routineGap : source.manualGap
        else { return .start }
        let due = last + gap
        if now >= due { return .start }
        return isRoutine && due.timeIntervalSince(now) <= Self.longestWait ? .startAt(due) : .skip
    }
}
