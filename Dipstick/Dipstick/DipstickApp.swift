import ServiceManagement
import SwiftUI

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = AppController()
    private var hasFinishedLaunching = false
    private var opensSettingsAfterLaunch = false
    private var isFirstLaunch = false
    private var loginError: String?

    private lazy var settingsWindow: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(
            controller: controller, showsInstruction: isFirstLaunch, errorMessage: loginError
        )))
        window.title = "Dipstick"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = mainMenu()
        // NSApplication does not retain its delegate.
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything is written: a second instance only shows the first one.
        if let other = earlierInstance(), let url = other.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }
        hasFinishedLaunching = true
        setUpFirstLaunch()
        controller.start()
        if opensSettingsAfterLaunch || isFirstLaunch { showSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }

    private func earlierInstance() -> NSRunningApplication? {
        let current = NSRunningApplication.current
        // The process ID breaks a tie, so that two launched together do not both quit.
        func order(_ app: NSRunningApplication) -> (Date, pid_t) {
            (app.launchDate ?? .distantPast, app.processIdentifier)
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first { $0.processIdentifier != current.processIdentifier && order($0) < order(current) }
    }

    /// Turns "Open at Login" on once; after that the user's choice stands.
    private func setUpFirstLaunch() {
        let preferences = Preferences()
        guard !preferences.hasLaunched else { return }
        isFirstLaunch = true
        preferences.hasLaunched = true
        do {
            try SMAppService.mainApp.register()
        } catch {
            loginError = error.localizedDescription
            EventLog.write("open at login change failed")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "dipstick" && $0.host() == "settings" }) else { return }
        // In a cold start the link arrives first, and a window shown now would not come to the front.
        if hasFinishedLaunching {
            showSettings()
        } else {
            opensSettingsAfterLaunch = true
        }
    }

    private func showSettings() {
        NSApp.activate()
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    private static func mainMenu() -> NSMenu {
        let menu = NSMenu()
        func submenu(_ title: String, _ item: String, _ action: Selector, _ key: String) {
            let submenu = NSMenu(title: title)
            submenu.addItem(withTitle: item, action: action, keyEquivalent: key)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
        }
        submenu("Dipstick", "Quit Dipstick", #selector(NSApplication.terminate(_:)), "q")
        submenu("File", "Close", #selector(NSWindow.performClose(_:)), "w")
        return menu
    }
}
