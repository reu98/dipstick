import AppIntents
import SwiftUI
import WidgetKit

enum Palette {
    static let background = Color(red: 20 / 255, green: 20 / 255, blue: 34 / 255)
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.72)
    static let track = Color.white.opacity(0.16)

    static func color(_ level: WidgetContent.Level) -> Color {
        switch level {
        case .normal: primary
        case .warning: Color(red: 1, green: 196 / 255, blue: 87 / 255)
        case .critical: Color(red: 1, green: 122 / 255, blue: 107 / 255)
        }
    }
}

struct WidgetContentView: View {
    let content: WidgetContent
    let size: WidgetContent.Size

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let title = content.title {
                TitleRow(title: title, showsRefresh: size != .small)
            }
            switch content.body {
            case let .rows(rows):
                ForEach(rows) { row in
                    switch size {
                    case .small: SmallRowView(row: row)
                    case .medium: RowView(row: row, compact: true)
                    case .large: RowView(row: row, compact: false)
                    }
                }
                Spacer(minLength: 0)
            case .noProviders:
                EmptyState(
                    title: "No providers found",
                    detail: "Install Claude Code, Codex, or Antigravity CLI and it shows up here."
                )
            case .setUpNeeded:
                EmptyState(title: "Open Dipstick to finish setup")
            }
        }
        .foregroundStyle(Palette.primary)
        .widgetURL(URL(string: "dipstick://settings"))
    }

    private var spacing: CGFloat {
        switch size {
        case .small: 9
        case .medium: 6
        case .large: 16
        }
    }
}

private struct TitleRow: View {
    let title: String
    let showsRefresh: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.caption.weight(.semibold))
            Spacer()
            if showsRefresh {
                Button(intent: RefreshIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.primary)
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh now")
                // Keeps the title row as tall as its text, so four rows still fit in medium.
                .padding(.vertical, -3)
            }
        }
        .lineLimit(1)
        .foregroundStyle(Palette.secondary)
    }
}

private struct EmptyState: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.headline)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(Palette.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension WidgetContent.Row {
    var numberOpacity: Double { dimming == .numbers ? 0.5 : 1 }
    var rowOpacity: Double { dimming == .row ? 0.5 : 1 }
}

private struct RowView: View {
    let row: WidgetContent.Row
    let compact: Bool

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 10 : 12) {
            VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                if let name = row.name {
                    Text(name).font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                }
                if let groupLabel = row.groupLabel {
                    Text(groupLabel).font(.system(size: compact ? 8 : 9, weight: .semibold)).foregroundStyle(Palette.secondary)
                }
                if let subline = row.subline {
                    Text(subline).font(.system(size: 9)).foregroundStyle(Palette.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 78, alignment: .leading)

            ForEach(row.cells.indices, id: \.self) { index in
                Group {
                    if compact {
                        CompactCellView(cell: row.cells[index])
                    } else {
                        CellView(cell: row.cells[index], opacity: row.numberOpacity)
                    }
                }
                .opacity(compact ? row.numberOpacity : 1)
            }
            if row.cells.count == 1 {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
        }
        .opacity(row.rowOpacity)
    }
}

private struct SmallRowView: View {
    let row: WidgetContent.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(row.name ?? "").font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                ForEach(row.cells.indices, id: \.self) { Value(cell: row.cells[$0], font: .caption) }
                    .opacity(row.numberOpacity)
            }
            ForEach(row.cells.indices, id: \.self) {
                Bar(percent: row.cells[$0].percent, color: Palette.color(row.cells[$0].level))
            }
            .opacity(row.numberOpacity)
        }
        .lineLimit(1)
        .opacity(row.rowOpacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.cells.map(\.accessibilityLabel).joined(separator: ", "))
    }
}

private struct Value: View {
    let cell: WidgetContent.Cell
    let font: Font

    var body: some View {
        HStack(spacing: 3) {
            Text(cell.value).font(font.weight(.semibold).monospacedDigit())
            if cell.level == .critical {
                Image(systemName: "exclamationmark.triangle.fill").font(.caption2)
            }
        }
        .foregroundStyle(Palette.color(cell.level))
    }
}

private struct CellView: View {
    let cell: WidgetContent.Cell
    /// Dims the number and bar, leaving the label and reset time readable.
    let opacity: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(cell.label ?? " ")
                Spacer(minLength: 0)
                Text(cell.resetText ?? "").monospacedDigit()
            }
            .font(.caption2)
            .foregroundStyle(Palette.secondary)

            Group {
                Value(cell: cell, font: .title3)
                Bar(percent: cell.percent, color: Palette.color(cell.level))
            }
            .opacity(opacity)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.accessibilityLabel)
    }
}

private struct CompactCellView: View {
    let cell: WidgetContent.Cell

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(cell.label ?? " ").font(.caption2).foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                Value(cell: cell, font: .caption)
            }
            Bar(percent: cell.percent, color: Palette.color(cell.level))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.accessibilityLabel)
    }
}

struct Bar: View {
    /// Nil draws nothing, not even the track.
    let percent: Int?
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            if let percent {
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(color).frame(width: proxy.size.width * Double(percent) / 100)
                }
            }
        }
        .frame(height: 4)
    }
}
