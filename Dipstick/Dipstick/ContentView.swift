//
//  ContentView.swift
//  Dipstick
//
//  Created by Hoàng Nguyễn on 23/12/26.
//

import SwiftUI
import WidgetKit

struct ContentView: View {
    @State private var appValue = ""
    @State private var widgetValue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Write") {
                appValue = result { try GroupContainerProbe.write(.app) }
                WidgetCenter.shared.reloadAllTimelines()
            }
            Text(appValue)
            Button("Read widget value") {
                widgetValue = result { try GroupContainerProbe.read(.widget) }
            }
            Text(widgetValue)
            Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
        }
        .textSelection(.enabled)
        .frame(minWidth: 460, alignment: .leading)
        .padding()
    }

    private func result(_ operation: () throws -> String) -> String {
        do { return try operation() } catch { return "Error: \(error.localizedDescription)" }
    }
}

#Preview {
    ContentView()
}
