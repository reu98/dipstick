import Foundation
import Testing

private final class AgyFixtures {}

struct AgySourceTests {
    private let readAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: AgyFixtures.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func groups(_ name: String) throws -> [QuotaGroup] {
        let result = AgySource.result(try fixture(name), readAt: readAt)
        guard case let .success(groups, time) = result else {
            Issue.record("expected numbers, got \(result)")
            return []
        }
        #expect(time == readAt)
        return groups
    }

    private func date(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test func labelsOrderAndNumbers() throws {
        #expect(try groups("agy-normal") == [
            QuotaGroup(label: "Gemini", windows: [
                QuotaWindow(
                    label: "5h", remainingPercent: 0.8882370591163635 * 100,
                    resetsAt: try date("2026-12-24T07:29:07Z") + 0.5, paused: false
                ),
                QuotaWindow(
                    label: "Weekly", remainingPercent: 0.7772735357284546 * 100,
                    resetsAt: try date("2026-12-29T08:06:03Z"), paused: false
                ),
            ]),
            QuotaGroup(label: "Claude + GPT", windows: [
                QuotaWindow(label: "5h", remainingPercent: 100, paused: false),
                QuotaWindow(label: "Weekly", remainingPercent: 50, resetsAt: try date("2026-12-24T13:48:56Z"), paused: false),
            ]),
        ])
    }

    @Test func aGroupWithOneWindow() throws {
        #expect(try groups("agy-missing-window").map { $0.windows.map(\.label) } == [["Weekly"]])
    }

    @Test func aDisabledWindowIsPausedWithoutANumber() throws {
        #expect(try groups("agy-exhausted").first?.windows == [
            QuotaWindow(label: "5h", paused: true),
            QuotaWindow(label: "Weekly", remainingPercent: 0, resetsAt: try date("2026-12-24T13:48:56Z"), paused: false),
        ])
    }

    @Test func unknownFieldsWindowsAndGroups() throws {
        #expect(try groups("agy-unknown") == [
            QuotaGroup(label: "Future Models", windows: [QuotaWindow(label: "5h", remainingPercent: 40, paused: false)])
        ])
    }

    @Test func theCommandGetsItsArgumentsAndPATH() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let log = directory.path("received")
        let output = directory.path("output")
        try fixture("agy-normal").write(to: URL(filePath: output))
        let path = try directory.script("agy", """
        printf '%s\\n' "$#" "$@" "$PATH" > '\(log)'
        /bin/cat '\(output)'
        """)
        let before = Date.now
        let result = await AgySource.read(path, ["/one", "/two"])
        guard case let .success(groups, time) = result else {
            Issue.record("expected numbers, got \(result)")
            return
        }
        #expect(groups.count == 2)
        #expect(time >= before && time <= .now)
        #expect(try String(contentsOfFile: log, encoding: .utf8) == "2\nusage\n--json\n/one:/two\n")
    }

    private static let bucket = #"{"window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-24T07:29:07Z"}"#

    private static func output(
        status: String = #""SUCCESS""#, name: String = #""usage""#, groups: String? = nil
    ) -> String {
        let groups = groups ?? group(bucket)
        return #"{"status":\#(status),"command":{"name":\#(name),"data":{"groups":\#(groups)}}}"#
    }

    private static func group(_ buckets: String, name: String = #""Gemini Models""#) -> String {
        #"[{"name":\#(name),"buckets":[\#(buckets)]}]"#
    }

    @Test func theBaseOfTheFailureCasesIsValid() {
        guard case .success = AgySource.result(Data(Self.output().utf8), readAt: readAt) else {
            Issue.record("expected numbers")
            return
        }
    }

    @Test(arguments: [
        "", "not JSON", String(output().dropLast(10)),
        output(status: #""ERROR""#), output(status: "1"),
        output(name: #""models""#), output(name: "1"),
        #"{"status":"SUCCESS","command":{"name":"usage","data":{}}}"#,
        output(groups: "{}"), output(groups: "[]"),
        output(groups: group(bucket, name: "1")),
        output(groups: #"[{"name":"Gemini Models","buckets":{}}]"#),
        output(groups: group(#"{"window":5,"remaining_fraction":0.5}"#)),
        output(groups: group(#"{"remaining_fraction":0.5}"#)),
        output(groups: group(#"{"window":"5h","remaining_fraction":"0.5"}"#)),
        output(groups: group(#"{"window":"5h","remaining_fraction":0.5,"reset_time":1800000000}"#)),
        output(groups: group(#"{"window":"5h","remaining_fraction":0.5,"disabled":"no"}"#)),
        output(groups: group(#"{"window":"5h","remaining_fraction":0.5,"reset_time":"tomorrow"}"#)),
        output(groups: group(#"{"window":"5h"},{"window":"monthly","remaining_fraction":1}"#)),
    ])
    func outputThatIsAFailedRead(text: String) {
        #expect(AgySource.result(Data(text.utf8), readAt: readAt) == .failure)
    }

    @Test func aGroupLeftEmptyIsDropped() {
        let groups = #"[{"name":"Empty","buckets":[]},{"name":"Kept","buckets":[\#(Self.bucket)]}]"#
        guard case let .success(found, _) = AgySource.result(Data(Self.output(groups: groups).utf8), readAt: readAt) else {
            Issue.record("expected numbers")
            return
        }
        #expect(found.map(\.label) == ["Kept"])
    }

    @Test func anErrorExitWithValidOutputIsAFailedRead() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let path = try directory.script("agy", "printf '%s' '\(Self.output())'; exit 1")
        #expect(await AgySource.read(path, []) == .failure)
    }

    @Test func aCLIThatCannotStartIsAFailedRead() async {
        #expect(await AgySource.read("/nonexistent/agy", []) == .failure)
    }

    @Test func cancellationEndsTheCommandAndItsChild() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let file = directory.path("pids")
        let path = try directory.script("agy", "/bin/sleep 30 >/dev/null & echo $$ $! > '\(file)'; wait")
        let task = Task { await AgySource.read(path, []) }
        var line = ""
        for _ in 0..<1000 where !line.hasSuffix("\n") {
            try await Task.sleep(for: .milliseconds(10))
            line = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        }
        let processes = line.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        #expect(processes.count == 2)
        task.cancel()
        #expect(await task.value == .failure)
        for _ in 0..<500 where !processes.allSatisfy({ kill($0, 0) != 0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(processes.allSatisfy { kill($0, 0) != 0 })
    }
}
