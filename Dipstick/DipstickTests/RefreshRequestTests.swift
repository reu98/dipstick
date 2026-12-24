import Foundation
import Testing

struct RefreshRequestTests {
    private let container: GroupContainer
    private let url: URL

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        container = GroupContainer(directory: directory)
        url = directory.appending(path: "refresh-request")
    }

    @Test func roundTripsWithFraction() throws {
        try container.writeRefreshRequest(Date(timeIntervalSince1970: 1798021122.481))
        #expect(try String(contentsOf: url, encoding: .utf8) == "1798021122.481")
        let read = try #require(container.refreshRequest(newerThan: .distantPast))
        #expect(abs(read.timeIntervalSince1970 - 1798021122.481) < 0.0005)
    }

    @Test(arguments: ["", "soon", "nan", "inf"])
    func ignoresUnreadableContent(text: String) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        #expect(container.refreshRequest(newerThan: .distantPast) == nil)
    }

    @Test func handlesOnlyNewerRequests() throws {
        #expect(container.refreshRequest(newerThan: .distantPast) == nil)
        try container.writeRefreshRequest(Date(timeIntervalSince1970: 100.2))
        let handled = try #require(container.refreshRequest(newerThan: .distantPast))
        #expect(container.refreshRequest(newerThan: handled) == nil)
        try container.writeRefreshRequest(Date(timeIntervalSince1970: 100.7))
        #expect(container.refreshRequest(newerThan: handled) != nil)
    }
}
