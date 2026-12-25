import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let controller: AppController
    let showsInstruction: Bool
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var errorMessage: String?
    /// Also set after setup and removal, so that the window looks at the files again.
    @State private var becameKeyAt = Date.now
    @State private var confirmsSetup = false

    init(controller: AppController, showsInstruction: Bool, errorMessage: String?) {
        self.controller = controller
        self.showsInstruction = showsInstruction
        _errorMessage = State(initialValue: errorMessage)
    }

    private var collector: Collector { controller.collector }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsInstruction {
                Text("Right-click the desktop, choose Edit Widgets, then add Dipstick.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A reading turns stale with time alone: the beat's change or reopening the window catches it.
            providerList(at: max(collector.changedAt, becameKeyAt))
            claudeSetupButton(at: max(collector.changedAt, becameKeyAt))
            Divider()
            Toggle("Open at Login", isOn: openAtLogin)
            if loginStatus == .requiresApproval {
                Text("macOS needs your approval before Dipstick can open at login.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Login Items Settings…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Refresh Now") { controller.refreshNow() }
                    .disabled(collector.isReadingPath || !collector.hasDetected)
                Spacer()
                Button("Quit Dipstick") { NSApp.terminate(nil) }
            }
            #if DEBUG
            Divider()
            ForEach(SampleReadings.allCases, id: \.self) { sample in
                Button(sample.rawValue) { controller.load(sample) }
            }
            #endif
        }
        .toggleStyle(.switch)
        .frame(width: 300, alignment: .leading)
        .padding()
        // The user can change this in System Settings while the window is in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
            becameKeyAt = .now
        }
    }

    @ViewBuilder
    private func providerList(at now: Date) -> some View {
        let detected = ProviderSource.all.filter { collector.detected[$0.id] != nil }
        let rows = collector.store.snapshot(at: now).providers
        VStack(alignment: .leading, spacing: 8) {
            if detected.isEmpty {
                // Nothing is known before the first detection.
                if collector.hasDetected { Text("No providers found") }
            }
            ForEach(detected, id: \.id) { source in
                let row = rows.first { $0.id == source.id }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                        if let row {
                            Text(status(of: row, at: now))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Toggle(source.name, isOn: enabled(source.id))
                        .labelsHidden()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The time is only there to have the files read again when it moves.
    @ViewBuilder
    private func claudeSetupButton(at _: Date) -> some View {
        if collector.detected[ProviderSource.claude.id] != nil {
            if controller.claude.isInPlace {
                Button("Remove Claude Code Setup") {
                    changeSetup(controller.removeClaudeSetup, failure: "claude setup removal failed")
                }
            } else {
                Button("Set Up Claude Code…") { confirmsSetup = true }
                    .alert("Set up Claude Code?", isPresented: $confirmsSetup) {
                        Button("Set Up") { changeSetup(controller.setUpClaude, failure: "claude setup failed") }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(setupExplanation)
                    }
            }
        }
    }

    private var setupExplanation: String {
        let settings = controller.claude.settingsFile.path
        guard FileManager.default.fileExists(atPath: settings) else {
            return "Dipstick will create \(settings) with only \"statusLine\" in it."
        }
        return "Dipstick will change only \"statusLine\" in \(settings) and keep a backup, "
            + "\(controller.claude.backupFile.lastPathComponent), next to it. Your current status line keeps working."
    }

    private func changeSetup(_ change: () throws -> Void, failure: String) {
        do {
            try change()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            EventLog.write(failure)
        }
        becameKeyAt = .now
    }

    private func status(of row: QuotaProvider, at now: Date) -> String {
        let status: String? = switch row.status {
        case .ok: "up to date"
        case .stale: row.readAt.map { WidgetContent.asOf($0, now: now) }
        case .error, .unavailable: row.reason
        }
        let lastRead = row.readAt.map { "Last read " + WidgetContent.time(of: $0, now: now) }
        return [status, lastRead].compactMap { $0 }.joined(separator: " · ")
    }

    private func enabled(_ id: String) -> Binding<Bool> {
        Binding {
            !collector.disabled.contains(id)
        } set: {
            collector.setEnabled($0, for: id)
        }
    }

    private var openAtLogin: Binding<Bool> {
        Binding {
            // Waiting for approval still counts as on, so that it can be turned off again.
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { isOn in
            do {
                if isOn {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                EventLog.write("open at login change failed")
            }
            loginStatus = SMAppService.mainApp.status
        }
    }
}
