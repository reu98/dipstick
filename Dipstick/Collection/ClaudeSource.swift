import Foundation

/// Reads the numbers that the helper saved from Claude Code's status line input.
nonisolated enum ClaudeSource {
    private struct Saved: Decodable {
        struct Window: Decodable {
            let used_percentage: Double
            let resets_at: Double
        }

        struct Limits: Decodable {
            let five_hour: Window?
            let seven_day: Window?

            enum CodingKeys: CodingKey { case five_hour, seven_day }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                // Not `decodeIfPresent`: a window that is present but null is an error, not an absent one.
                func window(_ name: CodingKeys) throws -> Window? {
                    container.contains(name) ? try container.decode(Window.self, forKey: name) : nil
                }
                five_hour = try window(.five_hour)
                seven_day = try window(.seven_day)
            }
        }

        let updated_at: Double
        let rate_limits: Limits
    }

    static func read(_ setup: ClaudeSetup, at now: Date = .now) -> ReadResult {
        guard setup.isInPlace else { return .unavailable(reason: "set up needed", groups: []) }
        guard let data = try? Data(contentsOf: setup.dataDirectory.appending(path: "claude.json")),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.updated_at <= now.timeIntervalSince1970
        else { return .unavailable(reason: "no data yet", groups: []) }
        func window(_ label: String, _ saved: Saved.Window?) -> QuotaWindow {
            // Checked here too: an older helper may have saved the file.
            let window = saved.flatMap { $0.resets_at <= now.timeIntervalSince1970 + 8 * 86400 ? $0 : nil }
            return QuotaWindow(
                label: label, remainingPercent: window.map { 100 - $0.used_percentage },
                resetsAt: window.map { Date(timeIntervalSince1970: $0.resets_at) }, paused: false
            )
        }
        return .success(
            groups: [QuotaGroup(windows: [
                window("5h", saved.rate_limits.five_hour), window("Weekly", saved.rate_limits.seven_day),
            ])],
            readAt: Date(timeIntervalSince1970: saved.updated_at)
        )
    }
}
