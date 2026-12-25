import Foundation

/// Everything the widget draws at one point in time. Views add no logic of their own.
nonisolated struct WidgetContent: Equatable {
    enum Size {
        case small, medium, large
    }

    enum Dimming {
        /// `numbers` is a provider's stale or failed reading; `row` is an outdated snapshot.
        case none, numbers, row
    }

    enum Level {
        case normal, warning, critical
    }

    struct Cell: Equatable {
        var label: String?
        /// Nil draws a dash and no bar.
        var percent: Int?
        var level: Level = .normal
        var resetText: String?
        var accessibilityLabel: String

        var value: String { percent.map { "\($0)%" } ?? "—" }
    }

    struct Row: Equatable, Identifiable {
        var id: String
        /// Only on a provider's first row.
        var name: String?
        var groupLabel: String?
        var subline: String?
        var cells: [Cell]
        var dimming: Dimming = .none
    }

    enum Body: Equatable {
        case rows([Row])
        case noProviders
        case setUpNeeded
    }

    var title: String?
    var body: Body

    static let outdatedAfter: TimeInterval = 90 * 60

    /// A nil snapshot means it could not be read.
    init(snapshot: Snapshot?, at now: Date, size: Size, showsUsed: Bool = false, calendar: Calendar = .current) {
        guard let snapshot else {
            body = .setUpNeeded
            return
        }
        let outdated = now.timeIntervalSince(snapshot.generatedAt) > Self.outdatedAfter
        if outdated { title = "NOT UPDATING" }
        guard !snapshot.providers.isEmpty else {
            body = .noProviders
            return
        }
        let builder = Builder(now: now, size: size, showsUsed: showsUsed, calendar: calendar)
        if !outdated {
            switch size {
            case .small: title = showsUsed ? "HIGHEST" : "LOWEST"
            case .medium, .large: title = showsUsed ? "USED" : "REMAINING"
            }
        }
        var rows = builder.rows(snapshot.providers)
        if outdated {
            for index in rows.indices { rows[index].dimming = .row }
        }
        body = .rows(rows)
    }

    /// Now, each of the next 30 minutes, and every reset within them.
    static func entryTimes(for snapshot: Snapshot?, from start: Date) -> [Date] {
        let minutes = (0...30).map { start + TimeInterval($0 * 60) }
        let windows = snapshot?.providers.flatMap(\.groups).flatMap(\.windows) ?? []
        let resets = windows.compactMap(\.resetsAt).filter { $0 > start && $0 <= minutes[30] }
        return Set(minutes + resets).sorted()
    }
}

private nonisolated struct Builder {
    enum State {
        case noData, paused, expired
        /// The whole percent remaining.
        case value(Int)
    }

    /// A window together with its state at `now`.
    struct Reading {
        let window: QuotaWindow
        let state: State
        /// Names the group in the accessibility label of the small size.
        var group: String? = nil

        var remaining: Int? {
            if case let .value(remaining) = state { remaining } else { nil }
        }
    }

    let now: Date
    let size: WidgetContent.Size
    let showsUsed: Bool
    let calendar: Calendar

    func rows(_ providers: [QuotaProvider]) -> [WidgetContent.Row] {
        if size == .small { return providers.map(smallRow) }
        let groupCount = providers.reduce(0) { $0 + max($1.groups.count, 1) }
        return providers.flatMap { provider in
            groupCount > 4 ? [collapsedRow(provider)] : groupRows(provider)
        }
    }

    private func groupRows(_ provider: QuotaProvider) -> [WidgetContent.Row] {
        let groups = provider.groups.isEmpty ? [QuotaGroup(windows: [])] : provider.groups
        return groups.enumerated().map { index, group in
            let readings = group.windows.prefix(2).map { reading($0, of: provider) }
            return row(
                provider, id: "\(provider.id)/\(index)", first: index == 0,
                groupLabel: group.label?.uppercased(),
                cells: cells(readings, names: [provider.name, group.label])
            )
        }
    }

    /// One row per provider, each cell the lowest number among the windows sharing a label.
    private func collapsedRow(_ provider: QuotaProvider) -> WidgetContent.Row {
        let readings = provider.groups.flatMap(\.windows).map { reading($0, of: provider) }
        var labels: [String] = []
        for reading in readings where !labels.contains(reading.window.label) {
            labels.append(reading.window.label)
        }
        let chosen = labels.prefix(2).compactMap { label in
            let same = readings.filter { $0.window.label == label }
            // With no number to pick, "paused" only stands if every window says so.
            return lowest(same) ?? same.first { if case .paused = $0.state { false } else { true } } ?? same.first
        }
        return row(provider, id: provider.id, first: true, cells: cells(chosen, names: [provider.name]))
    }

    private func smallRow(_ provider: QuotaProvider) -> WidgetContent.Row {
        let readings = provider.groups.flatMap { group in
            group.windows.map { window in
                var result = reading(window, of: provider)
                result.group = group.label
                return result
            }
        }
        let chosen = lowest(readings)
        let cell = chosen.map { cells([$0], names: [provider.name, $0.group])[0] }
            ?? WidgetContent.Cell(accessibilityLabel: "\(provider.name), no data")
        return row(provider, id: provider.id, first: true, cells: [cell])
    }

    private func lowest(_ readings: [Reading]) -> Reading? {
        readings.filter { $0.remaining != nil }.min { $0.remaining! < $1.remaining! }
    }

    private func row(
        _ provider: QuotaProvider, id: String, first: Bool, groupLabel: String? = nil, cells: [WidgetContent.Cell]
    ) -> WidgetContent.Row {
        var row = WidgetContent.Row(id: id, name: first ? provider.name : nil, groupLabel: groupLabel, cells: cells)
        if provider.status == .stale || provider.status == .error { row.dimming = .numbers }
        if first, size == .large { row.subline = subline(provider) }
        return row
    }

    private func subline(_ provider: QuotaProvider) -> String? {
        switch provider.status {
        case .ok:
            return nil
        case .stale:
            return provider.readAt.map { WidgetContent.asOf($0, now: now, calendar: calendar) }
        case .error, .unavailable:
            return provider.reason
        }
    }

    private func reading(_ window: QuotaWindow, of provider: QuotaProvider) -> Reading {
        Reading(window: window, state: state(of: window, provider))
    }

    private func state(of window: QuotaWindow, _ provider: QuotaProvider) -> State {
        if provider.status == .unavailable { return .noData }
        if window.paused { return .paused }
        guard let remaining = window.remainingPercent else { return .noData }
        if let reset = window.resetsAt, reset <= now, (provider.readAt ?? .distantPast) <= reset {
            return .expired
        }
        return .value(Int(remaining))
    }

    private func cells(_ readings: [Reading], names: [String?]) -> [WidgetContent.Cell] {
        let names = names.compactMap { $0 }
        guard !readings.isEmpty else {
            let empty = WidgetContent.Cell(accessibilityLabel: (names + ["no data"]).joined(separator: ", "))
            return [empty, empty]
        }
        return readings.map { cell($0, names: names) }
    }

    private func cell(_ reading: Reading, names: [String]) -> WidgetContent.Cell {
        var parts = names + [reading.window.label]
        var cell = WidgetContent.Cell(label: reading.window.label, accessibilityLabel: "")
        switch reading.state {
        case .noData:
            parts.append("no data")
        case .paused:
            parts.append("paused")
            cell.resetText = "paused"
        case .expired:
            parts.append("reset, no new data")
        case let .value(remaining):
            let shown = showsUsed ? 100 - remaining : remaining
            cell.percent = shown
            // Always by what remains, whichever number is shown.
            cell.level = remaining >= 30 ? .normal : remaining >= 10 ? .warning : .critical
            parts.append("\(shown)% \(showsUsed ? "used" : "remaining")")
            if let reset = reading.window.resetsAt, reset > now {
                let (text, spoken) = countdown(to: reset)
                cell.resetText = text
                parts.append(spoken)
            }
        }
        if size != .large { cell.resetText = nil }
        cell.accessibilityLabel = parts.joined(separator: ", ")
        return cell
    }

    private func countdown(to reset: Date) -> (text: String, spoken: String) {
        let minutes = max(1, Int(reset.timeIntervalSince(now) / 60))
        if minutes >= 24 * 60 {
            let time = format(reset, "EEE HH:mm")
            return (time, "resets \(time)")
        }
        let text = minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
        return (text, "resets in \(text)")
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        WidgetContent.format(date, pattern, calendar: calendar)
    }
}

nonisolated extension WidgetContent {
    /// Names the time of an old reading, with the day when it was not today.
    static func asOf(_ readAt: Date, now: Date, calendar: Calendar = .current) -> String {
        "as of " + time(of: readAt, now: now, calendar: calendar)
    }

    static func time(of readAt: Date, now: Date, calendar: Calendar = .current) -> String {
        format(readAt, calendar.isDate(readAt, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm", calendar: calendar)
    }

    fileprivate static func format(_ date: Date, _ pattern: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
