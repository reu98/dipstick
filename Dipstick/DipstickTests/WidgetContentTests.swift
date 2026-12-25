import Foundation
import Testing

struct WidgetContentTests {
    private let now = Date(timeIntervalSince1970: 1_798_021_080) // Wed 2026-12-23 10:18 UTC
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func window(_ label: String = "5h", _ percent: Double? = 50, in seconds: TimeInterval? = nil) -> QuotaWindow {
        QuotaWindow(label: label, remainingPercent: percent, resetsAt: seconds.map { now + $0 }, paused: false)
    }

    private func provider(_ name: String, _ groups: [QuotaGroup], status: QuotaProvider.Status = .ok) -> QuotaProvider {
        QuotaProvider(id: name.lowercased(), name: name, status: status, readAt: now, groups: groups)
    }

    private func content(_ providers: [QuotaProvider]?) -> WidgetContent {
        let snapshot = providers.map { Snapshot(generatedAt: now, providers: $0) }
        return WidgetContent(snapshot: snapshot, at: now, size: .large, calendar: calendar)
    }

    private func rows(_ providers: [QuotaProvider]) -> [WidgetContent.Row] {
        guard case let .rows(rows) = content(providers).body else { return [] }
        return rows
    }

    private func cell(_ window: QuotaWindow) -> WidgetContent.Cell {
        rows([provider("Claude", [QuotaGroup(windows: [window])])])[0].cells[0]
    }

    @Test func title() {
        let content = content([provider("Claude", [QuotaGroup(windows: [window()])])])
        #expect(content.title == "REMAINING")
    }

    @Test func rowsFollowOrderAndNameOnlyTheFirstOfAProvider() {
        let result = rows([
            provider("Claude", [QuotaGroup(windows: [window()])]),
            provider("agy", [
                QuotaGroup(label: "Gemini", windows: [window()]),
                QuotaGroup(label: "Claude + GPT", windows: [window()]),
            ]),
        ])
        #expect(result.map(\.name) == ["Claude", "agy", nil])
        #expect(result.map(\.groupLabel) == [nil, "GEMINI", "CLAUDE + GPT"])
        #expect(Set(result.map(\.id)).count == 3)
    }

    @Test(arguments: zip(
        [30.0, 29.9, 10, 9.9, 80.2, 0.4],
        ["30%", "29%", "10%", "9%", "80%", "0%"]
    ))
    func roundsDown(percent: Double, text: String) {
        #expect(cell(window("5h", percent)).value == text)
    }

    @Test(arguments: zip(
        [30.0, 29.9, 10, 9.9],
        [WidgetContent.Level.normal, .warning, .warning, .critical]
    ))
    func levels(percent: Double, level: WidgetContent.Level) {
        #expect(cell(window("5h", percent)).level == level)
    }

    static let resets: [TimeInterval] = [30, 3540, 3600, 8040, 86399, 86400]
    static let countdowns = ["1m", "59m", "1h 0m", "2h 14m", "23h 59m", "Thu 10:18"]

    @Test(arguments: zip(resets, countdowns))
    func countdown(seconds: TimeInterval, text: String) {
        #expect(cell(window(in: seconds)).resetText == text)
    }

    @Test func noResetTextWithoutAFutureReset() {
        #expect(cell(window()).resetText == nil)
        // The reading is newer than the reset, so the number stays.
        let passed = cell(window(in: -60))
        #expect(passed.resetText == nil)
    }

    @Test func noData() {
        let missing = cell(window("5h", nil, in: 3600))
        #expect(missing.value == "—")
        #expect(missing.percent == nil)
        #expect(missing.resetText == nil)
        let unavailable = rows([provider("Claude", [QuotaGroup(windows: [window()])], status: .unavailable)])
        #expect(unavailable[0].cells[0].value == "—")
    }

    @Test func showsAtMostTwoWindows() {
        let group = QuotaGroup(windows: [window("5h"), window("Weekly"), window("30d")])
        #expect(rows([provider("Claude", [group])])[0].cells.map(\.label) == ["5h", "Weekly"])
    }

    @Test func providerWithNoWindowsGetsTwoDashes() {
        let cells = rows([provider("Claude", [], status: .unavailable)])[0].cells
        #expect(cells.map(\.value) == ["—", "—"])
        #expect(cells.map(\.label) == [nil, nil])
        #expect(cells[0].accessibilityLabel == "Claude, no data")
    }

    @Test func collapsesAboveFourRows() {
        func group(_ index: Int) -> QuotaGroup {
            let short = window("5h", Double(index * 20), in: TimeInterval(index * 600))
            let weekly = window("Weekly", Double(90 - index), in: TimeInterval(index * 7200))
            return QuotaGroup(label: "G\(index)", windows: [short, weekly])
        }
        let groups = [group(1), group(2), group(3)]
        let single = [QuotaGroup(windows: [window()])]
        #expect(rows([provider("Claude", single), provider("agy", groups)]).count == 4)

        let collapsed = rows([provider("Claude", single), provider("Codex", single), provider("agy", groups)])
        #expect(collapsed.map(\.name) == ["Claude", "Codex", "agy"])
        #expect(collapsed[2].groupLabel == nil)
        #expect(collapsed[2].cells.map(\.value) == ["20%", "87%"])
        #expect(collapsed[2].cells.map(\.resetText) == ["10m", "6h 0m"])
    }

    @Test func emptyStates() {
        #expect(content(nil).body == .setUpNeeded)
        #expect(content(nil).title == nil)
        #expect(content([]).body == .noProviders)
        #expect(content([]).title == nil)
    }

    @Test func accessibilityLabels() {
        #expect(cell(window("5h", 62.4, in: 8040)).accessibilityLabel == "Claude, 5h, 62% remaining, resets in 2h 14m")
        #expect(cell(window("Weekly", 81, in: 24 * 3600)).accessibilityLabel == "Claude, Weekly, 81% remaining, resets Thu 10:18")
        #expect(cell(window("5h", nil)).accessibilityLabel == "Claude, 5h, no data")
        let grouped = rows([provider("agy", [QuotaGroup(label: "Gemini", windows: [window()])])])
        #expect(grouped[0].cells[0].accessibilityLabel == "agy, Gemini, 5h, 50% remaining")
    }

    // MARK: States

    private func make(
        _ providers: [QuotaProvider], age: TimeInterval = 0, size: WidgetContent.Size = .large, used: Bool = false
    ) -> WidgetContent {
        let snapshot = Snapshot(generatedAt: now - age, providers: providers)
        return WidgetContent(snapshot: snapshot, at: now, size: size, showsUsed: used, calendar: calendar)
    }

    private func rows(of content: WidgetContent) -> [WidgetContent.Row] {
        guard case let .rows(rows) = content.body else { return [] }
        return rows
    }

    private func paused(_ label: String = "5h") -> QuotaWindow {
        QuotaWindow(label: label, paused: true)
    }

    private func single(_ window: QuotaWindow, status: QuotaProvider.Status = .ok, readAt: Date? = nil) -> QuotaProvider {
        var result = provider("Claude", [QuotaGroup(windows: [window])], status: status)
        result.readAt = readAt ?? now
        return result
    }

    @Test func windowStatesInOrder() {
        var window = paused()
        window.remainingPercent = 40
        #expect(rows([single(window, status: .unavailable)])[0].cells[0].resetText == nil)
        let pausedCell = cell(window)
        #expect(pausedCell.value == "—")
        #expect(pausedCell.resetText == "paused")
        #expect(pausedCell.accessibilityLabel == "Claude, 5h, paused")
    }

    @Test(arguments: [0.0, -60])
    func expiredAtAndAfterTheReset(offset: TimeInterval) {
        let provider = single(window("5h", 40, in: offset), readAt: now - 3600)
        let expired = rows([provider])[0].cells[0]
        #expect(expired.value == "—")
        #expect(expired.resetText == nil)
        #expect(expired.accessibilityLabel == "Claude, 5h, reset, no new data")
    }

    @Test func aReadingNewerThanThePassedResetKeepsItsNumber() {
        #expect(cell(window("5h", 40, in: -60)).value == "40%")
    }

    @Test(arguments: [QuotaProvider.Status.stale, .error])
    func staleAndErrorDimTheNumbers(status: QuotaProvider.Status) {
        #expect(rows(of: make([single(window(), status: status)]))[0].dimming == .numbers)
        // Outdated on top of that dims the whole row, not twice.
        #expect(rows(of: make([single(window(), status: status)], age: 5401))[0].dimming == .row)
    }

    @Test func notUpdatingAfterNinetyMinutes() {
        let fresh = make([single(window())], age: 5400)
        #expect(fresh.title == "REMAINING")
        #expect(rows(of: fresh)[0].dimming == .none)
        let old = make([single(window())], age: 5401)
        #expect(old.title == "NOT UPDATING")
        #expect(rows(of: old)[0].dimming == .row)
        let empty = make([], age: 5401)
        #expect(empty.title == "NOT UPDATING")
        #expect(empty.body == .noProviders)
    }

    @Test func subLines() {
        func subline(_ status: QuotaProvider.Status, readAgo: TimeInterval = 0, reason: String? = nil) -> String? {
            var provider = single(window(), status: status, readAt: now - readAgo)
            provider.reason = reason
            return rows([provider])[0].subline
        }
        #expect(subline(.ok) == nil)
        #expect(subline(.stale, readAgo: 3600) == "as of 09:18")
        #expect(subline(.stale, readAgo: 24 * 3600) == "as of Tue 10:18")
        #expect(subline(.error, reason: "read error") == "read error")
        #expect(subline(.unavailable, reason: "not signed in") == "not signed in")
    }

    @Test func timeOfAReading() {
        func time(_ readAt: Date, _ now: Date) -> String {
            WidgetContent.time(of: readAt, now: now, calendar: calendar)
        }
        #expect(time(now - 3600, now) == "09:18")
        #expect(time(now - 24 * 3600, now) == "Tue 10:18")
        let justAfterMidnight = calendar.startOfDay(for: now) + 120
        #expect(time(justAfterMidnight - 300, justAfterMidnight) == "Tue 23:57")
    }

    @Test func subLineOnlyOnAProvidersFirstRow() {
        var agy = provider("agy", [QuotaGroup(windows: [window()]), QuotaGroup(windows: [window()])], status: .error)
        agy.reason = "read error"
        #expect(rows([agy]).map(\.subline) == ["read error", nil])
    }

    private func crowded(_ groups: [QuotaGroup]) -> [QuotaProvider] {
        let one = [QuotaGroup(windows: [window()])]
        return [provider("Claude", one), provider("Codex", one), provider("Cursor", one), provider("agy", groups)]
    }

    @Test func collapsedCellWithoutAnEligibleWindow() {
        let allPaused = [QuotaGroup(windows: [paused()]), QuotaGroup(windows: [paused()])]
        #expect(rows(crowded(allPaused))[3].cells[0].resetText == "paused")
        let mixed = [QuotaGroup(windows: [paused()]), QuotaGroup(windows: [window("5h", nil)])]
        #expect(rows(crowded(mixed))[3].cells[0].resetText == nil)
        #expect(rows(crowded(mixed))[3].cells[0].value == "—")
    }

    @Test func entryTimes() {
        let minutes = (0...30).map { now + TimeInterval($0 * 60) }
        func times(_ reset: TimeInterval) -> [Date] {
            let snapshot = Snapshot(generatedAt: now, providers: [single(window(in: reset))])
            return WidgetContent.entryTimes(for: snapshot, from: now)
        }
        #expect(WidgetContent.entryTimes(for: nil, from: now) == minutes)
        #expect(times(90) == (minutes + [now + 90]).sorted())
        #expect(times(120) == minutes)
        #expect(times(1801) == minutes)
        #expect(times(-60) == minutes)
    }

    // MARK: Small and medium

    @Test func smallTakesTheLowestEligibleWindow() {
        let agy = provider("agy", [
            QuotaGroup(label: "Gemini", windows: [window("5h", 80), window("Weekly", 20, in: 600)]),
            QuotaGroup(label: "Claude + GPT", windows: [paused(), window("Weekly", 20)]),
        ])
        let none = provider("Claude", [QuotaGroup(windows: [paused(), window("Weekly", nil)])])
        let content = make([none, agy], size: .small)
        #expect(content.title == "LOWEST")
        let result = rows(of: content)
        #expect(result.map(\.name) == ["Claude", "agy"])
        #expect(result.map { $0.cells.map(\.value) } == [["—"], ["20%"]])
        #expect(result[1].cells[0].accessibilityLabel == "agy, Gemini, Weekly, 20% remaining, resets in 10m")
        #expect(result[1].cells[0].resetText == nil)
        #expect(make([none], age: 5401, size: .small).title == "NOT UPDATING")
    }

    @Test func mediumHasNoResetTimesOrSubLines() {
        var stale = single(window("5h", 50, in: 600), status: .stale, readAt: now - 3600)
        stale.groups[0].windows.append(paused("Weekly"))
        let content = make([stale], size: .medium)
        #expect(content.title == "REMAINING")
        let row = rows(of: content)[0]
        #expect(row.subline == nil)
        #expect(row.cells.map(\.resetText) == [nil, nil])
        #expect(row.dimming == .numbers)
    }

    // MARK: Used

    @Test func usedShowsTheComplement() {
        let used = rows(of: make([single(window("5h", 80.2))], used: true))[0].cells[0]
        #expect(used.value == "20%")
        #expect(used.percent == 20)
        #expect(used.level == .normal)
        #expect(used.accessibilityLabel == "Claude, 5h, 20% used")
        let low = rows(of: make([single(window("5h", 9.9))], used: true))[0].cells[0]
        #expect(low.value == "91%")
        #expect(low.level == .critical)
    }

    @Test func usedTitles() {
        let providers = [provider("Claude", [QuotaGroup(windows: [window("5h", 80), window("Weekly", 20)])])]
        #expect(make(providers, used: true).title == "USED")
        let small = make(providers, size: .small, used: true)
        #expect(small.title == "HIGHEST")
        #expect(rows(of: small)[0].cells[0].value == "80%")
    }
}
