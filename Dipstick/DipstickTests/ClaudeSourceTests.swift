import Foundation
import Testing

private final class ClaudeFixtures {}

struct ClaudeSourceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_100)

    /// A setup in a temporary directory that is in place, unless told otherwise.
    private func read(saved: Data?, inPlace: Bool = true, settings: String? = nil) throws -> ReadResult {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let setup = ClaudeSetup(configDirectory: directory.url, dataDirectory: directory.url, bundledHelper: directory.url)
        let line = ["statusLine": ["type": "command", "command": inPlace ? setup.command : "other"]]
        let data = try settings.map { Data($0.utf8) } ?? JSONSerialization.data(withJSONObject: line)
        try data.write(to: directory.url.appending(path: "settings.json"))
        try saved?.write(to: directory.url.appending(path: "claude.json"))
        return ClaudeSource.read(setup, at: now)
    }

    private func read(_ text: String) throws -> ReadResult { try read(saved: Data(text.utf8)) }

    private func fixture() throws -> Data {
        try Data(contentsOf: try #require(Bundle(for: ClaudeFixtures.self).url(forResource: "claude-saved", withExtension: "json")))
    }

    private func window(_ label: String, _ percent: Double?, _ reset: TimeInterval?) -> QuotaWindow {
        QuotaWindow(label: label, remainingPercent: percent, resetsAt: reset.map { Date(timeIntervalSince1970: $0) }, paused: false)
    }

    private func success(_ windows: [QuotaWindow]) -> ReadResult {
        .success(groups: [QuotaGroup(windows: windows)], readAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private let noData = ReadResult.unavailable(reason: "no data yet", groups: [])
    private let notSetUp = ReadResult.unavailable(reason: "set up needed", groups: [])

    @Test func savedNumbersBecomeTwoWindows() throws {
        #expect(try read(saved: fixture()) == success([
            window("5h", 76.5, 1_800_003_600), window("Weekly", 100 - 41.2, 1_800_600_000),
        ]))
    }

    @Test func notSetUpDespiteAGoodSavedFile() throws {
        #expect(try read(saved: fixture(), inPlace: false) == notSetUp)
        #expect(try read(saved: fixture(), settings: "{") == notSetUp)
        #expect(try read(saved: fixture(), settings: "{}") == notSetUp)
        let missing = URL(filePath: "/no/such/directory")
        #expect(ClaudeSource.read(ClaudeSetup(configDirectory: missing, dataDirectory: missing, bundledHelper: missing)) == notSetUp)
    }

    @Test func aMissingSavedFileIsNoData() throws {
        #expect(try read(saved: nil) == noData)
    }

    @Test(arguments: [
        "", #"{"updated_at":1800000000,"rate_li"#, "[]",
        #"{"rate_limits":{}}"#, #"{"updated_at":1800000000}"#,
        #"{"updated_at":"1800000000","rate_limits":{}}"#, #"{"updated_at":true,"rate_limits":{}}"#,
        #"{"updated_at":1800000000,"rate_limits":[]}"#,
        #"{"updated_at":1800000101,"rate_limits":{}}"#,
        #"{"updated_at":1800000000,"rate_limits":{"five_hour":null}}"#,
        #"{"updated_at":1800000000,"rate_limits":{"five_hour":{"resets_at":1}}}"#,
        #"{"updated_at":1800000000,"rate_limits":{"five_hour":{"used_percentage":1}}}"#,
        #"{"updated_at":1800000000,"rate_limits":{"seven_day":{"used_percentage":"1","resets_at":1}}}"#,
        #"{"updated_at":1800000000,"rate_limits":{"seven_day":{"used_percentage":1,"resets_at":false}}}"#,
    ]) func unusableSavedFileIsNoData(text: String) throws {
        #expect(try read(text) == noData)
    }

    @Test func anAbsentWindowKeepsItsLabel() throws {
        let weekly = #"{"updated_at":1800000000,"rate_limits":{"seven_day":{"used_percentage":10,"resets_at":5}}}"#
        #expect(try read(weekly) == success([window("5h", nil, nil), window("Weekly", 90, 5)]))
        #expect(try read(#"{"updated_at":1800000000,"rate_limits":{}}"#)
            == success([window("5h", nil, nil), window("Weekly", nil, nil)]))
    }

    /// 8 days after `now`.
    private let limit = 1_800_691_300

    private func saved(fiveResets: String) -> String {
        #"{"updated_at":1800000000,"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":\#(fiveResets)},"seven_day":{"used_percentage":20,"resets_at":1800600000}}}"#
    }

    @Test func aResetAtTheLimitIsShown() throws {
        #expect(try read(saved(fiveResets: "\(limit)")) == success([
            window("5h", 90, TimeInterval(limit)), window("Weekly", 80, 1_800_600_000),
        ]))
    }

    @Test(arguments: ["1800691301", "1e300"]) func aResetBeyondTheLimitIsNotShown(resets: String) throws {
        #expect(try read(saved(fiveResets: resets)) == success([
            window("5h", nil, nil), window("Weekly", 80, 1_800_600_000),
        ]))
    }

    @Test func aHugeResetPassesThroughTheStoreAndTheReloadPolicy() throws {
        var store = QuotaStore()
        store.setProviders([.claude])
        store.apply(try read(saved(fiveResets: "1e300")), to: "claude", at: now)
        let snapshot = store.snapshot(at: now)
        var policy = ReloadPolicy()
        // Converts each shown reset time to whole minutes, which ends the process for a huge one.
        _ = policy.decide(snapshot, at: now)
        #expect(snapshot.providers[0].groups[0].windows[0].resetsAt == nil)
    }

    @Test func anOldSavedFileIsStaleWithItsOwnTime() throws {
        var store = QuotaStore()
        store.setProviders([.claude])
        store.apply(try read(saved: fixture()), to: "claude", at: now)
        let provider = store.snapshot(at: now + 30 * 60).providers[0]
        #expect(provider.status == .stale)
        #expect(provider.readAt == Date(timeIntervalSince1970: 1_800_000_000))
    }
}
