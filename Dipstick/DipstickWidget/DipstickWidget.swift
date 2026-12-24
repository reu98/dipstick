import SwiftUI
import WidgetKit

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        sampleEntry(.remaining, context)
    }

    func snapshot(for configuration: ConfigurationAppIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview { return sampleEntry(configuration.display, context) }
        let now = Date()
        return entry(readSnapshot(), at: now, configuration.display, context)
    }

    func timeline(for configuration: ConfigurationAppIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        let snapshot = readSnapshot()
        let entries = WidgetContent.entryTimes(for: snapshot, from: Date()).map {
            entry(snapshot, at: $0, configuration.display, context)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private func readSnapshot() -> Snapshot? {
        try? GroupContainer.shared?.readSnapshot()
    }

    private func sampleEntry(_ display: DisplayMode, _ context: Context) -> SnapshotEntry {
        let now = Date()
        return entry(SampleReadings.allProviders.store(at: now).snapshot(at: now), at: now, display, context)
    }

    private func entry(_ snapshot: Snapshot?, at date: Date, _ display: DisplayMode, _ context: Context) -> SnapshotEntry {
        let size: WidgetContent.Size = switch context.family {
        case .systemSmall: .small
        case .systemMedium: .medium
        default: .large
        }
        let content = WidgetContent(snapshot: snapshot, at: date, size: size, showsUsed: display == .used)
        return SnapshotEntry(date: date, content: content, size: size)
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
    let size: WidgetContent.Size
}

struct DipstickWidget: Widget {
    let kind = "DipstickWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ConfigurationAppIntent.self, provider: Provider()) { entry in
            WidgetContentView(content: entry.content, size: entry.size)
                .containerBackground(Palette.background, for: .widget)
        }
        .configurationDisplayName("Dipstick")
        .description("Remaining quota for Claude Code, Codex, and Antigravity.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
