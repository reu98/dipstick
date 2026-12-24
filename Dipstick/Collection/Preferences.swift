import Foundation

nonisolated struct Preferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var disabledProviders: Set<String> {
        get { Set(defaults.stringArray(forKey: "disabledProviders") ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: "disabledProviders") }
    }

    var hasLaunched: Bool {
        get { defaults.bool(forKey: "hasLaunched") }
        nonmutating set { defaults.set(newValue, forKey: "hasLaunched") }
    }

    /// When the last Antigravity read started, so that its gap holds across launches.
    var lastAgyRead: Date? {
        get { defaults.object(forKey: "lastAgyRead") as? Date }
        nonmutating set { defaults.set(newValue, forKey: "lastAgyRead") }
    }
}
