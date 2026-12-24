import Foundation

/// Reads Antigravity's quota from one run of `agy usage --json`, whose output Google does not document.
nonisolated enum AgySource {
    private static let windows = [(source: "5h", label: "5h"), (source: "weekly", label: "Weekly")]
    private static let groupLabels = ["Gemini Models": "Gemini", "Claude and GPT models": "Claude + GPT"]

    static func read(_ path: String, _ searchPath: [String]) async -> ReadResult {
        guard let output = try? await ChildProcess.run(path, arguments: ["usage", "--json"], searchPath: searchPath),
              output.status == 0
        else { return .failure }
        return result(output.data, readAt: .now)
    }

    static func result(_ data: Data, readAt: Date) -> ReadResult {
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data),
              usage.status == "SUCCESS", usage.command.name == "usage"
        else { return .failure }
        var groups: [QuotaGroup] = []
        for group in usage.command.data.groups {
            var found: [QuotaWindow] = []
            for (source, label) in windows {
                guard let bucket = group.buckets.first(where: {
                    $0.window == source && ($0.disabled == true || $0.remainingFraction != nil)
                }) else { continue }
                // A disabled bucket can still report a fraction, which means nothing.
                if bucket.disabled == true {
                    found.append(QuotaWindow(label: label, paused: true))
                    continue
                }
                let resetsAt = bucket.resetTime.flatMap(date)
                if bucket.resetTime != nil, resetsAt == nil { return .failure }
                found.append(QuotaWindow(
                    label: label, remainingPercent: bucket.remainingFraction.map { $0 * 100 },
                    resetsAt: resetsAt, paused: false
                ))
            }
            if !found.isEmpty {
                groups.append(QuotaGroup(label: groupLabels[group.name] ?? group.name, windows: found))
            }
        }
        return groups.isEmpty ? .failure : .success(groups: groups, readAt: readAt)
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private struct Usage: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                let groups: [Group]
            }

            let name: String
            let data: Payload
        }

        struct Group: Decodable {
            let name: String
            let buckets: [Bucket]
        }

        struct Bucket: Decodable {
            let window: String
            let remainingFraction: Double?
            let resetTime: String?
            let disabled: Bool?

            private enum CodingKeys: String, CodingKey {
                case window, disabled
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
            }
        }

        let status: String
        let command: Command
    }
}
