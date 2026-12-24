import Foundation

nonisolated struct GroupContainer {
    struct UnsupportedVersion: Error {
        let version: Int
    }

    let directory: URL

    static var shared: GroupContainer? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.io.github.reu98.dipstick")
            .map { GroupContainer(directory: $0) }
    }

    private var snapshotURL: URL { directory.appending(path: "snapshot.json") }

    private var requestURL: URL { directory.appending(path: "refresh-request") }

    func writeRefreshRequest(_ date: Date) throws {
        let text = String(format: "%.3f", date.timeIntervalSince1970)
        try Data(text.utf8).write(to: requestURL, options: .atomic)
    }

    /// The time of the pending request, if it is newer than the last one handled.
    func refreshRequest(newerThan handled: Date) -> Date? {
        guard let text = try? String(contentsOf: requestURL, encoding: .utf8),
              let seconds = Double(text), seconds.isFinite else { return nil }
        let date = Date(timeIntervalSince1970: seconds)
        return date > handled ? date : nil
    }

    func write(_ snapshot: Snapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(snapshot).write(to: snapshotURL, options: .atomic)
    }

    func readSnapshot() throws -> Snapshot {
        struct Header: Decodable {
            let schemaVersion: Int
        }

        let data = try Data(contentsOf: snapshotURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        // Checked first: another version may not decode as this one at all.
        let version = try decoder.decode(Header.self, from: data).schemaVersion
        guard version == Snapshot.currentVersion else { throw UnsupportedVersion(version: version) }
        return try decoder.decode(Snapshot.self, from: data)
    }
}
