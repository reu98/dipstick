//
//  DipstickWidget.swift
//  DipstickWidget
//
//  Created by Hoàng Nguyễn on 23/12/26.
//

import WidgetKit
import SwiftUI

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: Date(), appValue: "Preview", widgetValue: "Preview")
    }

    func snapshot(for configuration: ConfigurationAppIntent, in context: Context) async -> SimpleEntry {
        SimpleEntry(date: Date(), appValue: "Preview", widgetValue: "Preview")
    }

    func timeline(for configuration: ConfigurationAppIntent, in context: Context) async -> Timeline<SimpleEntry> {
        let appValue = result { try GroupContainerProbe.read(.app) }
        let widgetValue = result { try GroupContainerProbe.write(.widget) }
        let entry = SimpleEntry(date: Date(), appValue: appValue, widgetValue: widgetValue)
        return Timeline(entries: [entry], policy: .never)
    }

    private func result(_ operation: () throws -> String) -> String {
        do { return try operation() } catch { return "Error: \(error.localizedDescription)" }
    }

//    func relevances() async -> WidgetRelevances<ConfigurationAppIntent> {
//        // Generate a list containing the contexts this widget is relevant in.
//    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let appValue: String
    let widgetValue: String
}

struct DipstickWidgetEntryView : View {
    var entry: Provider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("App: \(entry.appValue)")
            Text("Widget: \(entry.widgetValue)")
            Text("Read \(entry.date.ISO8601Format()) · Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
        }
        .font(.caption2)
        .minimumScaleFactor(0.5)
    }
}

struct DipstickWidget: Widget {
    let kind: String = "DipstickWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ConfigurationAppIntent.self, provider: Provider()) { entry in
            DipstickWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .supportedFamilies([.systemLarge])
    }
}
