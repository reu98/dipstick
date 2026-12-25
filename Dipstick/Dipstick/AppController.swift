import AppKit
import WidgetKit

final class AppController {
    private(set) var claude = ClaudeSetup.standard
    private(set) lazy var collector = Collector(
        readDirectories: { [weak self] in
            let result = await LoginShell.read()
            EventLog.write("login shell run \(result.succeeded ? "succeeded" : "failed, searching common directories")")
            self?.use(result)
            return result.directories
        },
        sources: [
            ProviderSource.claude.id: { [weak self] _, _ in
                guard let setup = await self?.claude else { return .failure }
                return ClaudeSource.read(setup)
            },
            ProviderSource.codex.id: CodexSource.read,
            ProviderSource.agy.id: AgySource.read,
        ]
    )
    private var sample: QuotaStore?
    private var found: Set<String> = []
    private var statuses: [String: QuotaProvider.Status] = [:]
    private var activity: NSObjectProtocol?
    private var policy = ReloadPolicy()
    private var delayedRequest: Timer?
    private var requestWatcher: DispatchSourceFileSystemObject?
    private var claudeWatcher: DispatchSourceFileSystemObject?
    private var handledRequest = Date.distantPast

    func start() {
        // Keeps App Nap from delaying timers while still letting the Mac sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Keeping the widget up to date"
        )
        // A request left from before is covered by the write below.
        handledRequest = GroupContainer.shared?.refreshRequest(newerThan: .distantPast) ?? .distantPast
        collector.log = { EventLog.write($0) }
        collector.onChange = { [weak self] isManualRefresh in
            self?.logProviderChanges()
            self?.publish(userRefresh: isManualRefresh)
            self?.watchClaudeData()
        }
        watchRefreshRequests()
        watchSleep()
        Task {
            await collector.launch()
            // One that arrived while the shell was being read.
            handleRefreshRequest()
        }
    }

    func refreshNow() {
        sample = nil
        Task { await collector.refresh(rereadPath: true) }
    }

    func setUpClaude() throws {
        try claude.install()
        collector.read(ProviderSource.claude.id, because: .manual)
    }

    func removeClaudeSetup() throws {
        try claude.remove()
        collector.read(ProviderSource.claude.id, because: .manual)
    }

    /// Ends every timer and child process. The snapshot stays.
    func stop() {
        collector.stop()
        delayedRequest?.invalidate()
        requestWatcher?.cancel()
        claudeWatcher?.cancel()
    }

    #if DEBUG
    func load(_ sample: SampleReadings) {
        // A fresh store, or an older reading in the sample would not replace the previous one.
        self.sample = sample.store(at: .now)
        publish()
    }
    #endif

    private func use(_ shell: LoginShell.Result) {
        // A failed run says nothing about the variable, so the last value stays.
        if shell.succeeded {
            claude.configDirectory = shell.configDirectory.map { URL(filePath: $0) } ?? ClaudeSetup.defaultConfigDirectory
        }
        do {
            try claude.refreshHelper()
        } catch {
            EventLog.write("claude helper refresh failed")
        }
    }

    private func watchRefreshRequests() {
        requestWatcher = GroupContainer.shared.flatMap { container in
            watch(container.directory) { [weak self] in self?.handleRefreshRequest() }
        }
        if requestWatcher == nil { EventLog.write("cannot watch for refresh requests") }
    }

    /// Only while there is something to read; the directory appears with the setup.
    private func watchClaudeData() {
        let id = ProviderSource.claude.id
        guard collector.detected[id] != nil, !collector.disabled.contains(id) else {
            claudeWatcher?.cancel()
            claudeWatcher = nil
            return
        }
        if claudeWatcher == nil {
            claudeWatcher = watch(claude.dataDirectory) { [weak self] in
                self?.collector.read(id, because: .change)
            }
        }
    }

    /// Nil when the directory cannot be opened.
    private func watch(_ directory: URL, onWrite: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        // The directory, not the file: an atomic write replaces the file.
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onWrite() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func watchSleep() {
        // These are posted to the workspace's own center, not the default one.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [collector] _ in
            MainActor.assumeIsolated { collector.sleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [collector] _ in
            MainActor.assumeIsolated { collector.wake() }
        }
    }

    private func handleRefreshRequest() {
        // Left unhandled until there is something to refresh.
        guard collector.hasDetected else { return }
        // Our own snapshot writes land here too; only a newer request counts.
        guard let request = GroupContainer.shared?.refreshRequest(newerThan: handledRequest) else { return }
        handledRequest = request
        EventLog.write("refresh requested")
        sample = nil
        Task { await collector.refresh(rereadPath: false) }
    }

    private func publish(userRefresh: Bool = false) {
        guard collector.hasDetected else { return }
        let snapshot = (sample ?? collector.store).snapshot(at: .now)
        logStatusChanges(in: snapshot)
        do {
            guard let container = GroupContainer.shared else { throw CocoaError(.fileNoSuchFile) }
            try container.write(snapshot)
        } catch {
            EventLog.write("snapshot write failed: \(error.localizedDescription)")
            return
        }
        requestRedraw(for: snapshot, userRefresh: userRefresh)
    }

    private func requestRedraw(for snapshot: Snapshot, userRefresh: Bool) {
        delayedRequest?.invalidate()
        delayedRequest = nil
        switch policy.decide(snapshot, at: snapshot.generatedAt, userRefresh: userRefresh) {
        case .nothing:
            break
        case let .now(immediate):
            EventLog.write("redraw request, \(immediate ? "immediate" : "routine")")
            WidgetCenter.shared.reloadAllTimelines()
        case let .at(date):
            delayedRequest = Timer.scheduledTimer(withTimeInterval: max(0, date.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.publish() }
            }
        }
    }

    private func logProviderChanges() {
        let current = Set(collector.detected.keys)
        for id in current.subtracting(found).sorted() { EventLog.write("\(id) found") }
        for id in found.subtracting(current).sorted() { EventLog.write("\(id) gone") }
        found = current
    }

    private func logStatusChanges(in snapshot: Snapshot) {
        let current = Dictionary(uniqueKeysWithValues: snapshot.providers.map { ($0.id, $0.status) })
        for (id, status) in current where statuses[id] != status {
            EventLog.write("\(id) status \(status.rawValue)")
        }
        for id in statuses.keys where current[id] == nil {
            EventLog.write("\(id) removed")
        }
        statuses = current
    }
}
