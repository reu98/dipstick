import Foundation
import Testing

private final class BundleToken {}

struct SnapshotTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var container: GroupContainer { GroupContainer(directory: directory) }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func read(_ data: Data) throws -> Snapshot {
        try data.write(to: directory.appending(path: "snapshot.json"))
        return try container.readSnapshot()
    }

    @Test func readsExample() throws {
        let snapshot = try read(fixture("example"))
        #expect(snapshot.generatedAt == Date(timeIntervalSince1970: 1798021122))
        #expect(snapshot.providers.map(\.id) == ["claude", "agy"])
        #expect(snapshot.providers[0].status == .ok)
        #expect(snapshot.providers[0].reason == nil)
        #expect(snapshot.providers[1].groups.map(\.label) == ["Gemini", "Claude + GPT"])
        let paused = snapshot.providers[1].groups[1].windows[0]
        #expect(paused.paused)
        #expect(paused.remainingPercent == nil)
        #expect(paused.resetsAt == nil)
    }

    @Test(arguments: ["example", "missing-window", "empty", "old"])
    func roundTrips(name: String) throws {
        let snapshot = try read(fixture(name))
        try container.write(snapshot)
        #expect(try container.readSnapshot() == snapshot)
    }

    @Test func writesEpochSecondsAndVersion() throws {
        try container.write(Snapshot(generatedAt: Date(timeIntervalSince1970: 1798021122), providers: []))
        let data = try Data(contentsOf: directory.appending(path: "snapshot.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 1)
        #expect(object["generatedAt"] as? Double == 1798021122)
    }

    @Test func treatsNullAndAbsentAlike() throws {
        let window = #"{"label":"5h","paused":false}"#
        let nulls = #"{"label":"5h","paused":false,"remainingPercent":null,"resetsAt":null}"#
        func json(_ window: String) -> Data {
            Data(#"{"schemaVersion":1,"generatedAt":1,"providers":[{"id":"a","name":"A","status":"ok","groups":[{"windows":[\#(window)]}]}]}"#.utf8)
        }
        #expect(try read(json(window)) == read(json(nulls)))
    }

    @Test func ignoresUnknownFields() throws {
        #expect(try read(fixture("extra-field")) == read(fixture("example")))
    }

    @Test(arguments: ["broken", "unknown-status"])
    func rejectsUnreadable(name: String) throws {
        let data = try fixture(name)
        #expect(throws: DecodingError.self) { try read(data) }
    }

    @Test func checksVersionBeforeTheRest() throws {
        let data = try fixture("schema-version-2")
        #expect(throws: GroupContainer.UnsupportedVersion.self) { try read(data) }
    }

    @Test(arguments: ["schemaVersion", "generatedAt", "providers"])
    func rejectsMissingRequiredField(key: String) throws {
        var object = try #require(try JSONSerialization.jsonObject(with: fixture("example")) as? [String: Any])
        object[key] = nil
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try read(data) }
    }

    @Test func rejectsMissingFile() {
        #expect(throws: CocoaError.self) { try container.readSnapshot() }
    }

    @Test func replacesAtomically() throws {
        let url = directory.appending(path: "snapshot.json")
        try container.write(Snapshot(generatedAt: Date(timeIntervalSince1970: 1), providers: []))
        let old = try FileHandle(forReadingFrom: url)
        defer { try? old.close() }
        try container.write(Snapshot(generatedAt: Date(timeIntervalSince1970: 2), providers: []))

        // A reader holding the old file still sees it whole: the write swapped files.
        let oldData = try #require(try old.readToEnd())
        #expect(String(decoding: oldData, as: UTF8.self).contains(#""generatedAt":1"#))
        #expect(try container.readSnapshot().generatedAt == Date(timeIntervalSince1970: 2))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["snapshot.json"])
    }
}
