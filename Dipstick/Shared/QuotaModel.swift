import Foundation

nonisolated struct QuotaWindow: Codable, Equatable {
    var label: String
    var remainingPercent: Double? = nil
    var resetsAt: Date? = nil
    var paused: Bool
}

nonisolated struct QuotaGroup: Codable, Equatable {
    var label: String? = nil
    var windows: [QuotaWindow]
}

nonisolated struct QuotaProvider: Codable, Equatable {
    enum Status: String, Codable {
        case ok, stale, error, unavailable
    }

    var id: String
    var name: String
    var status: Status
    var readAt: Date? = nil
    var reason: String? = nil
    var groups: [QuotaGroup]
}

/// The file the app writes and the widget reads. Timestamps are stored as epoch seconds.
nonisolated struct Snapshot: Codable, Equatable {
    static let currentVersion = 1

    var schemaVersion = Snapshot.currentVersion
    var generatedAt: Date
    var providers: [QuotaProvider]
}
