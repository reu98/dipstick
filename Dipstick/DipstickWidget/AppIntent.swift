import AppIntents
import WidgetKit

struct ConfigurationAppIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Configuration" }

    @Parameter(title: "Display", default: .remaining)
    var display: DisplayMode
}

enum DisplayMode: String, AppEnum {
    case remaining, used

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Display" }
    static var caseDisplayRepresentations: [DisplayMode: DisplayRepresentation] {
        [.remaining: "Remaining", .used: "Used"]
    }
}

/// Only leaves a note for the app, which does the reading.
struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource { "Refresh" }
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        try GroupContainer.shared?.writeRefreshRequest(.now)
        return .result()
    }
}
