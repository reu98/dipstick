import Foundation
import Testing

struct PreferencesTests {
    @Test func defaultsAndPersistence() throws {
        let suite = "dipstick-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        #expect(preferences.disabledProviders.isEmpty)
        #expect(!preferences.hasLaunched)

        preferences.disabledProviders = ["codex", "agy"]
        preferences.hasLaunched = true

        let reread = Preferences(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reread.disabledProviders == ["codex", "agy"])
        #expect(reread.hasLaunched)
    }
}
