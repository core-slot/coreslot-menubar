import CoreslotKit
import SwiftUI

/// Running rows, then waiting rows; past eight each list scrolls inside itself.
struct ListsSection: View {
    let store: Store
    let live: PopoverModel.Live
    /// Closes the popover: a confirmation is a standard alert outside it.
    @Environment(\.dismiss) private var dismiss
    private static let runningHeight: CGFloat = 62
    private static let waitingHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if live.running.isEmpty && live.waiting.isEmpty {
                Text("Nothing running").foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 12)
            }
            if let drag = store.drag, let row = live.waiting.first(where: { $0.id == drag.id }) {
                StartZone(row: row, store: store) { dismiss() }
            }
            if !live.running.isEmpty {
                SectionTitle(text: "Running", count: live.running.count)
                if let quiet = live.quietLine {
                    Text(quiet).font(.caption).foregroundStyle(toneColor(.mint)).padding(.horizontal, 14).padding(.bottom, 2)
                }
                Rows(items: live.running, height: Self.runningHeight) { _, row in
                    RunningRowView(row: row, store: store) { dismiss(); store.askToStop(row.hold, host: row.host) }
                }
            }
            if !live.waiting.isEmpty {
                if !live.running.isEmpty { Divider() }
                SectionTitle(text: "Waiting", count: live.waiting.count)
                Rows(items: live.waiting, height: Self.waitingHeight) { i, row in
                    WaitingRowView(row: row, index: i, ids: live.waiting.map(\.id), store: store) { dismiss() }
                }
                if let note = live.recordNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.bottom, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let failure = live.failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // A drag let go outside any drop says nothing; the pointer back without a button pressed does.
        .onContinuousHover { _ in if store.drag != nil, NSEvent.pressedMouseButtons == 0 { store.drag = nil } }
    }
}

private struct SectionTitle: View {
    let text: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.subheadline.weight(.semibold))
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

private struct Rows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let height: CGFloat
    @ViewBuilder let row: (Int, Item) -> Row

    var body: some View {
        ScrollsPast(count: items.count, rowHeight: height) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Divider().padding(.leading, 14) }
                    row(i, item).frame(minHeight: height)
                }
            }
        }
    }
}

/// A list of more than eight rows scrolls inside itself, half a row more than fits saying that it
/// goes on; a shorter one is drawn whole.
struct ScrollsPast<Content: View>: View {
    let count: Int
    let rowHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if count > 8 { ScrollView { content }.frame(height: 8.5 * rowHeight) } else { content }
    }
}

struct RowAction: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .controlSize(.small)
    }
}

/// The footprint over the hold's recent past, with its peak marked.
struct Sparkline: View {
    let values: [Double]
    let peak: Int?
    let color: Color

    var body: some View {
        Sketch { context, size in
            guard values.count >= 2 else { return }
            let step = size.width / CGFloat(values.count - 1)
            let point = { (i: Int) in CGPoint(x: CGFloat(i) * step, y: size.height - 1 - CGFloat(values[i]) * (size.height - 2)) }
            var line = Path()
            line.move(to: point(0))
            for i in values.indices.dropFirst() { line.addLine(to: point(i)) }
            context.stroke(line, with: color, lineWidth: 1.2)
            if let peak {
                let p = point(peak)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: color)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Elapsed against the typical run time, thin, in the label's colour.
struct ProgressBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08))
                Capsule().fill(color).frame(width: g.size.width * min(1, max(0, fraction)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Elapsed against its usual time")
        .accessibilityValue("\(Int((min(1, max(0, fraction)) * 100).rounded())) percent")
    }
}
