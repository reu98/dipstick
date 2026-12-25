import Foundation
import Observation

/// Owns what is known about the providers, and decides when each one is read.
@MainActor @Observable
final class Collector {
    /// Reads one provider, given its CLI and the PATH for its children. It must end promptly when cancelled.
    typealias Source = @Sendable (_ path: String, _ searchPath: [String]) async -> ReadResult

    private(set) var store = QuotaStore()
    /// When the last change was reported; statuses that depend on time are worth evaluating again then.
    private(set) var changedAt = Date.now
    /// Provider ID to CLI path.
    private(set) var detected: [String: String] = [:]
    private(set) var hasDetected = false
    private(set) var isReadingPath = false
    /// Providers the user turned off, whether or not they are detected.
    private(set) var disabled: Set<String>
    /// Told whether this is the redraw that ends a manual refresh, which the widget should do at once.
    @ObservationIgnored var onChange: (_ isManualRefresh: Bool) -> Void = { _ in }
    @ObservationIgnored var log: (String) -> Void = { _ in }

    @ObservationIgnored private let readDirectories: () async -> [String]
    @ObservationIgnored private let sources: [String: Source]
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let providers: [ProviderSource]
    @ObservationIgnored private let timeLimit: Duration
    @ObservationIgnored private let wakeDelay: Duration
    @ObservationIgnored private let beatInterval: Duration

    @ObservationIgnored private var directories: [String] = []
    @ObservationIgnored private var schedule: ReadSchedule
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var delayed: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var beats: Task<Void, Never>?
    @ObservationIgnored private var waking: Task<Void, Never>?
    @ObservationIgnored private var pathRead: Task<[String], Never>?
    @ObservationIgnored private var isStopped = false

    init(
        readDirectories: @escaping () async -> [String],
        sources: [String: Source] = [:],
        preferences: Preferences = Preferences(),
        providers: [ProviderSource] = ProviderSource.all,
        timeLimit: Duration = .seconds(20),
        wakeDelay: Duration = .seconds(5),
        beatInterval: Duration = .seconds(5 * 60)
    ) {
        self.readDirectories = readDirectories
        self.sources = sources
        self.preferences = preferences
        schedule = ReadSchedule(lastStart: preferences.lastAgyRead.map { [ProviderSource.agy.id: $0] } ?? [:])
        disabled = preferences.disabledProviders
        self.providers = providers
        self.timeLimit = timeLimit
        self.wakeDelay = wakeDelay
        self.beatInterval = beatInterval
    }

    func launch() async {
        await readPath()
        guard !isStopped else { return }
        scan()
        readAll(.launch)
        notify(false)
        startBeats()
    }

    /// Does nothing before the first detection.
    func refresh(rereadPath: Bool) async {
        guard hasDetected else { return }
        if rereadPath { await readPath() }
        guard !isStopped else { return }
        scan()
        readAll(.manual)
        let reads = Array(running.values)
        if reads.isEmpty {
            notify(true)
        } else {
            notify(false)
            Task {
                for read in reads { await read.value }
                if !isStopped { notify(true) }
            }
        }
    }

    /// Takes effect at once. Turning a provider on reads it as a manual refresh would.
    func setEnabled(_ isEnabled: Bool, for id: String) {
        if isEnabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        preferences.disabledProviders = disabled
        guard hasDetected, !isStopped else { return }
        applyProviders()
        if isEnabled { readAll(.manual, only: id) }
        notify(false)
    }

    /// Does nothing before the first detection, after `stop()`, or for a provider that is off.
    func read(_ id: String, because cause: ReadSchedule.Cause) {
        guard hasDetected, !isStopped else { return }
        readAll(cause, only: id)
    }

    func beat() {
        guard hasDetected else { return }
        schedule.nextBeat()
        if schedule.beat.isMultiple(of: 2) { scan() }
        readAll(.beat)
        notify(false)
    }

    /// Reads in progress are left alone: their time limit counts sleep, so they end right after waking.
    func sleep() {
        beats?.cancel()
        waking?.cancel()
        delayed.values.forEach { $0.cancel() }
        delayed = [:]
    }

    func wake() {
        sleep()
        waking = Task {
            try? await Task.sleep(for: wakeDelay)
            guard !Task.isCancelled, hasDetected else { return }
            schedule.restartBeats()
            scan()
            readAll(.wake)
            notify(false)
            startBeats()
        }
    }

    func stop() {
        isStopped = true
        sleep()
        pathRead?.cancel()
        running.values.forEach { $0.cancel() }
        running = [:]
    }

    private func notify(_ isManualRefresh: Bool) {
        changedAt = .now
        onChange(isManualRefresh)
    }

    private func startBeats() {
        beats?.cancel()
        beats = Task { [weak self, beatInterval] in
            while (try? await Task.sleep(for: beatInterval)) != nil { self?.beat() }
        }
    }

    private func readPath() async {
        isReadingPath = true
        let task = Task { await readDirectories() }
        pathRead = task
        let found = await task.value
        if !isStopped { directories = found }
        isReadingPath = false
    }

    private func scan() {
        let found = ProviderDetector.detect(providers.map(\.id), in: directories)
        let isChange = !hasDetected || Set(found.keys) != Set(detected.keys)
        detected = found
        hasDetected = true
        if isChange { applyProviders() }
    }

    private func isActive(_ id: String) -> Bool { detected[id] != nil && !disabled.contains(id) }

    private func applyProviders() {
        store.setProviders(providers.filter { isActive($0.id) })
        for id in providers.map(\.id) where !isActive(id) {
            running.removeValue(forKey: id)?.cancel()
            delayed.removeValue(forKey: id)?.cancel()
        }
    }

    private func readAll(_ cause: ReadSchedule.Cause, only: String? = nil) {
        for provider in providers where isActive(provider.id) && sources[provider.id] != nil && (only ?? provider.id) == provider.id {
            let id = provider.id
            switch schedule.decide(provider, cause: cause, isRunning: running[id] != nil, at: .now) {
            case .skip:
                break
            case .start:
                delayed.removeValue(forKey: id)?.cancel()
                read(id, cause)
            case let .startAt(date):
                guard delayed[id] == nil else { break }
                delayed[id] = Task {
                    try? await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
                    guard !Task.isCancelled else { return }
                    delayed[id] = nil
                    read(id, cause)
                }
            }
        }
    }

    private func read(_ id: String, _ cause: ReadSchedule.Cause) {
        guard let source = sources[id], let path = detected[id] else { return }
        let start = Date.now
        schedule.started(id, at: start)
        if id == ProviderSource.agy.id { preferences.lastAgyRead = start }
        log("\(id) read started, \(cause.rawValue)")
        running[id] = Task { [directories, timeLimit] in
            let result = await Self.limited(timeLimit) { await source(path, directories) }
            // Cancelled means the provider is gone or the app is quitting.
            guard !Task.isCancelled else { return }
            running[id] = nil
            if result == nil {
                log("\(id) read timed out")
            } else if result == .failure {
                log("\(id) read failed")
            }
            store.apply(result ?? .failure, to: id)
            notify(false)
        }
    }

    /// Nil when the time limit passed first.
    private nonisolated static func limited(
        _ limit: Duration, _ read: @escaping @Sendable () async -> ReadResult
    ) async -> ReadResult? {
        await withTaskGroup(of: ReadResult?.self) { group in
            group.addTask { await read() }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
