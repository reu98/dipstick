import Foundation
import WidgetKit

final class AppController {
    private var store = QuotaStore()
    private var statuses: [String: QuotaProvider.Status] = [:]
    private var activity: NSObjectProtocol?
    private var policy = ReloadPolicy()
    private var tick: Timer?
    private var delayedRequest: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    private var handledRequest = Date.distantPast

    func start() {
        // Keeps App Nap from delaying timers while still letting the Mac sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Keeping the widget up to date"
        )
        // A request left from before is covered by the write below.
        handledRequest = GroupContainer.shared?.refreshRequest(newerThan: .distantPast) ?? .distantPast
        publish()
        watchRefreshRequests()
        tick = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
    }

    #if DEBUG
    func load(_ sample: SampleReadings) {
        // A fresh store, or an older reading in the sample would not replace the previous one.
        store = sample.store(at: .now)
        publish()
    }
    #endif

    private func watchRefreshRequests() {
        // The directory, not the file: an atomic write replaces the file.
        let descriptor = GroupContainer.shared.map { open($0.directory.path, O_EVTONLY) } ?? -1
        guard descriptor >= 0 else {
            EventLog.write("cannot watch for refresh requests")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.handleRefreshRequest() }
        }
        source.resume()
        watcher = source
    }

    private func handleRefreshRequest() {
        // Our own snapshot writes land here too; only a newer request counts.
        guard let request = GroupContainer.shared?.refreshRequest(newerThan: handledRequest) else { return }
        handledRequest = request
        EventLog.write("refresh requested")
        publish(userRefresh: true)
    }

    private func publish(userRefresh: Bool = false) {
        let snapshot = store.snapshot(at: .now)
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
