import Foundation
import Testing

struct ReadScheduleTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A schedule that last read the source at `start` and is at the given beat.
    private func schedule(_ source: ProviderSource, beat: Int = 2) -> ReadSchedule {
        var schedule = ReadSchedule()
        schedule.started(source.id, at: start)
        for _ in 0..<beat { schedule.nextBeat() }
        return schedule
    }

    private func decide(
        _ source: ProviderSource, _ cause: ReadSchedule.Cause, after: TimeInterval, running: Bool = false, beat: Int = 2
    ) -> ReadSchedule.Decision {
        schedule(source, beat: beat).decide(source, cause: cause, isRunning: running, at: start + after)
    }

    @Test func intervalsOfTheProviders() {
        #expect(ProviderSource.all.map(\.beatsPerRead) == [2, 1, 2])
        #expect(ProviderSource.all.map(\.routineGap) == [nil, nil, 600])
        #expect(ProviderSource.all.map(\.manualGap) == [nil, nil, 60])
    }

    @Test func beatsSkipAProviderThatIsNotDue() {
        #expect(decide(.claude, .beat, after: 3600, beat: 1) == .skip)
        #expect(decide(.claude, .beat, after: 3600, beat: 2) == .start)
        #expect(decide(.codex, .beat, after: 300, beat: 1) == .start)
        #expect(decide(.agy, .beat, after: 3600, beat: 1) == .skip)
        #expect(decide(.agy, .beat, after: 3600, beat: 2) == .start)
    }

    @Test(arguments: [ReadSchedule.Cause.launch, .wake, .beat, .manual])
    func aRunningReadIsNotDoubled(cause: ReadSchedule.Cause) {
        #expect(decide(.codex, cause, after: 3600, running: true) == .skip)
    }

    @Test(arguments: [ReadSchedule.Cause.launch, .wake, .beat, .manual])
    func aProviderNeverReadStarts(cause: ReadSchedule.Cause) {
        var schedule = ReadSchedule()
        schedule.nextBeat()
        schedule.nextBeat()
        #expect(schedule.decide(.agy, cause: cause, isRunning: false, at: start) == .start)
    }

    @Test(arguments: [ReadSchedule.Cause.launch, .wake, .manual])
    func providersWithoutGapsStartAtOnce(cause: ReadSchedule.Cause) {
        #expect(decide(.claude, cause, after: 1) == .start)
        #expect(decide(.codex, cause, after: 1) == .start)
    }

    @Test(arguments: [false, true])
    func aChangeWaitsOutItsGap(running: Bool) {
        #expect(decide(.claude, .change, after: 1, running: running) == .startAt(start + 30))
        #expect(decide(.claude, .change, after: 29.9, running: running) == .startAt(start + 30))
    }

    @Test(arguments: [30.0, -3600])
    func aChangeAfterItsGapStartsAtOnce(after: TimeInterval) {
        #expect(decide(.claude, .change, after: after) == .start)
    }

    @Test func aChangeToAProviderNeverReadStartsAtOnce() {
        #expect(ReadSchedule().decide(.claude, cause: .change, isRunning: false, at: start) == .start)
    }

    @Test(arguments: [ReadSchedule.Cause.launch, .manual])
    func manualGapBoundary(cause: ReadSchedule.Cause) {
        #expect(decide(.agy, cause, after: 59.9) == .skip)
        #expect(decide(.agy, cause, after: 60) == .start)
    }

    @Test(arguments: [ReadSchedule.Cause.wake, .beat])
    func routineGapBoundaryAndWait(cause: ReadSchedule.Cause) {
        #expect(decide(.agy, cause, after: 569.9) == .skip)
        #expect(decide(.agy, cause, after: 570) == .startAt(start + 600))
        #expect(decide(.agy, cause, after: 599.9) == .startAt(start + 600))
        #expect(decide(.agy, cause, after: 600) == .start)
    }

    @Test(arguments: [(nil, true), (-59.0, false), (-60.0, true), (3600.0, true)] as [(TimeInterval?, Bool)])
    func aKnownStartAtLaunch(offset: TimeInterval?, starts: Bool) {
        let schedule = ReadSchedule(lastStart: offset.map { ["agy": start + $0] } ?? [:])
        #expect(schedule.decide(.agy, cause: .launch, isRunning: false, at: start) == (starts ? .start : .skip))
    }

    @Test(arguments: [ReadSchedule.Cause.launch, .wake, .beat, .manual])
    func aClockSetBackDoesNotBlockReads(cause: ReadSchedule.Cause) {
        #expect(decide(.agy, cause, after: -3600) == .start)
    }

    @Test func gapsAreKeptAcrossARestartOfTheBeats() {
        var schedule = schedule(.agy, beat: 3)
        schedule.restartBeats()
        #expect(schedule.beat == 0)
        #expect(schedule.decide(.agy, cause: .wake, isRunning: false, at: start + 100) == .skip)
        schedule.nextBeat()
        #expect(schedule.decide(.agy, cause: .beat, isRunning: false, at: start + 3600) == .skip)
    }

    @Test(arguments: [ProviderSource.codex, .agy])
    func aSimulatedDay(source: ProviderSource) {
        var schedule = ReadSchedule()
        var starts: [(time: Int, cause: ReadSchedule.Cause, afterSleep: Bool)] = []
        var runningUntil = 0
        var pending: (time: Int, cause: ReadSchedule.Cause)?
        var slept = false
        let sleeps = [10_800..<18_000, 36_000..<36_040, 54_000..<59_400]
        var nextBeat = 300
        var wakeRead: Int?

        func begin(_ cause: ReadSchedule.Cause, at time: Int) {
            #expect(time >= runningUntil, "overlapping reads")
            schedule.started(source.id, at: start + Double(time))
            starts.append((time, cause, slept))
            slept = false
            pending = nil
            // Every seventh read hangs until the time limit.
            runningUntil = time + (starts.count % 7 == 0 ? 20 : 3)
        }
        func request(_ cause: ReadSchedule.Cause, at time: Int) {
            switch schedule.decide(source, cause: cause, isRunning: time < runningUntil, at: start + Double(time)) {
            case .skip: break
            case .start: begin(cause, at: time)
            case let .startAt(date): pending = pending ?? (Int(date.timeIntervalSince(start).rounded(.up)), cause)
            }
        }

        request(.launch, at: 0)
        for time in 1...86_400 {
            if let sleep = sleeps.first(where: { $0.contains(time) }) {
                slept = true
                pending = nil
                wakeRead = sleep.upperBound + 5
                continue
            }
            if time == wakeRead {
                schedule.restartBeats()
                nextBeat = time + 300
                request(.wake, at: time)
            } else if time == nextBeat, wakeRead.map({ time > $0 }) ?? true {
                schedule.nextBeat()
                // Up to a second of jitter either way.
                nextBeat += 299 + schedule.beat % 3
                request(.beat, at: time)
            }
            // Refreshes through the day, some in bursts.
            if time % 2_820 == 0 || (20_000...20_090).contains(time) && time % 10 == 0 { request(.manual, at: time) }
            if let due = pending, time >= due.time { begin(due.cause, at: time) }
        }

        for (previous, read) in zip(starts, starts.dropFirst()) {
            let gap = Double(read.time - previous.time)
            if read.cause == .wake || read.cause == .beat {
                #expect(gap >= source.routineGap ?? 0)
            } else {
                #expect(gap >= source.manualGap ?? 0)
            }
            // Nothing scheduled is missing: at most one beat interval can be lost to a manual read.
            if !read.afterSleep {
                let interval = 300.0 * Double(source.beatsPerRead ?? 1)
                #expect(gap <= interval * 2 + 2, "gap of \(gap) before \(read.time)")
            }
        }
        #expect(starts.count > (source.beatsPerRead == 1 ? 200 : 100))
    }
}
