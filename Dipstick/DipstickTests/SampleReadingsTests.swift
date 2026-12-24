import Foundation
import Testing

struct SampleReadingsTests {
    private let now = Date(timeIntervalSince1970: 1_798_021_080) // Wed 2026-12-23 10:18 UTC

    /// One line per row: name, group, sub-line, dimming, then `label value reset` per cell.
    private func lines(_ sample: SampleReadings, _ size: WidgetContent.Size) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let snapshot = sample.store(at: now).snapshot(at: now)
        let content = WidgetContent(snapshot: snapshot, at: now, size: size, calendar: calendar)
        guard case let .rows(rows) = content.body else { return [] }
        return rows.map { row in
            let cells = row.cells.map { cell in
                [cell.label, cell.value, cell.resetText].compactMap { $0 }.joined(separator: " ")
            }
            let head = [row.name, row.groupLabel, row.subline, row.dimming == .none ? nil : "dim"]
            return (head.compactMap { $0 } + cells).joined(separator: "|")
        }
    }

    @Test(arguments: SampleReadings.allCases)
    func large(sample: SampleReadings) {
        let claude = "Claude|5h 62% 2h 14m|Weekly 81% Sat 10:18"
        let codex = "Codex|5h 45% 2h 14m|Weekly 70% Sat 10:18"
        let gemini = "Antigravity|GEMINI|5h 80% 2h 14m|Weekly 84% Sat 10:18"
        let other = "CLAUDE + GPT|5h 55% 2h 14m|Weekly 90% Sat 10:18"
        let expected: [String] = switch sample {
        case .allProviders: [claude, codex, gemini, other]
        case .thresholds: [
            "Claude|5h 30% 2h 14m|Weekly 29% Sat 10:18",
            "Codex|5h 9% 2h 14m|Weekly 10% Sat 10:18",
            gemini, other,
        ]
        case .pausedWindow: [claude, codex, gemini, "CLAUDE + GPT|5h — paused|Weekly 0% Thu 12:18"]
        case .statuses: [
            "Claude|as of 09:38|dim|5h 62% 2h 14m|Weekly —",
            "Codex|read error|dim|5h 45% 2h 14m|Weekly 70% Sat 10:18",
            "Antigravity|not signed in|—|—",
        ]
        case .resetSoon: [
            "Claude|5h 12% 3m|Weekly 70% 1h 1m",
            "Codex|5h 45% 10m|Weekly 70% Thu 12:18",
        ]
        }
        #expect(lines(sample, .large) == expected)
    }

    @Test(arguments: SampleReadings.allCases)
    func medium(sample: SampleReadings) {
        let claude = "Claude|5h 62%|Weekly 81%"
        let codex = "Codex|5h 45%|Weekly 70%"
        let gemini = "Antigravity|GEMINI|5h 80%|Weekly 84%"
        let other = "CLAUDE + GPT|5h 55%|Weekly 90%"
        let expected: [String] = switch sample {
        case .allProviders: [claude, codex, gemini, other]
        case .thresholds: ["Claude|5h 30%|Weekly 29%", "Codex|5h 9%|Weekly 10%", gemini, other]
        case .pausedWindow: [claude, codex, gemini, "CLAUDE + GPT|5h —|Weekly 0%"]
        case .statuses: ["Claude|dim|5h 62%|Weekly —", "Codex|dim|5h 45%|Weekly 70%", "Antigravity|—|—"]
        case .resetSoon: ["Claude|5h 12%|Weekly 70%", "Codex|5h 45%|Weekly 70%"]
        }
        #expect(lines(sample, .medium) == expected)
    }

    @Test(arguments: SampleReadings.allCases)
    func small(sample: SampleReadings) {
        let expected: [String] = switch sample {
        case .allProviders: ["Claude|5h 62%", "Codex|5h 45%", "Antigravity|5h 55%"]
        case .thresholds: ["Claude|Weekly 29%", "Codex|5h 9%", "Antigravity|5h 55%"]
        case .pausedWindow: ["Claude|5h 62%", "Codex|5h 45%", "Antigravity|Weekly 0%"]
        case .statuses: ["Claude|dim|5h 62%", "Codex|dim|5h 45%", "Antigravity|—"]
        case .resetSoon: ["Claude|5h 12%", "Codex|5h 45%"]
        }
        #expect(lines(sample, .small) == expected)
    }
}
