import AppKit
import CoreslotKit
import SwiftUI

struct RunningRowView: View {
    let row: RunningRow
    let store: Store
    let stop: () -> Void
    @State private var hovering = false
    @Environment(\.revealsRowActions) private var reveal

    var body: some View {
        let editing = store.editing?.name == row.id && store.editing?.host == row.host
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(Palette.label(row.color)).frame(width: 7, height: 7)
                LabelText(command: row.command, repo: row.repo, label: row.label)
                if row.hold.container == true {
                    Text("container").font(.caption2).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.6), lineWidth: 0.5))
                }
                ForEach(row.badges.shown, id: \.text) { ChipView(text: $0.text, tone: $0.tone, hover: $0.hover).fixedSize() }
                if let more = row.badges.more { ChipView(text: more.text, tone: nil, hover: more.hover).fixedSize() }
                Spacer(minLength: 6)
                if hovering || reveal {
                    if row.stoppable {
                        RowAction(title: "Stop", symbol: "stop.circle", action: stop)
                    } else {
                        Text(row.quiet).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text(Formatting.timeLeft(row.hold.leftS)).font(.callout).monospacedDigit().lineLimit(1).layoutPriority(1)
            }
            if let progress = row.progress {
                ProgressBar(fraction: progress, color: Palette.label(row.color)).frame(height: 3)
            }
            HStack(spacing: 8) {
                FiguresLine(row: row, store: store, editing: editing)
                Spacer(minLength: 6)
                Sparkline(values: row.spark, peak: row.peakIndex, color: Palette.label(row.color)).frame(width: 64, height: 14)
                RunClock(startNS: row.hold.startNS) { store.now }
            }
            if editing, let edit = store.editing {
                Text(edit.message ?? "\(Formatting.gib(row.reserve.floorMiB)) to \(Formatting.gib(row.reserve.upperMiB)) · Return applies, Escape cancels")
                    .font(.caption2).foregroundStyle(edit.message == nil ? .secondary : Color.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(row.queued)
        .rowMenu(row.menu, combined: !editing) { item in
            switch item {
            case .setReserve: store.openReserve(row.hold, host: row.host)
            case .backToAsked: Task { await store.setReserve(row.hold, mib: row.hold.askedMiB, host: row.host) }
            case .followUse: Task { await store.followUse(row.hold, host: row.host) }
            case .quiet(let on): Task { await store.mark(quiet: true, id: row.hold.id, on: !on, host: row.host) }
            case .noStop(let on): Task { await store.mark(quiet: false, id: row.hold.id, on: !on, host: row.host) }
            case .stop: stop()
            default: break // a waiting row's
            }
        }
    }
}

/// The command in primary text and the repository in grey after it; the whole label on hover and
/// for VoiceOver.
struct LabelText: View {
    let command: String
    let repo: String?
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(command).lineLimit(1).truncationMode(.middle)
            if let repo { Text(repo).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
        }
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// A capsule in a tone, with its words inside, never colour alone.
struct ChipView: View {
    let text: String
    let tone: ReasonTone?
    let hover: String?

    var body: some View {
        let color = tone.map(toneColor) ?? .secondary
        Text(text).font(.caption2).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.15)))
            .help(hover ?? "")
    }
}

/// "used · peak · reserved": `reserved` is a button that opens the field, or the field, or the
/// value sent while no reading shows it.
private struct FiguresLine: View {
    let row: RunningRow
    let store: Store
    let editing: Bool

    var body: some View {
        let f = row.figures
        HStack(spacing: 0) {
            Text(f.used).foregroundStyle(f.usedOver ? Color.orange : .secondary).help(f.usedHover ?? "")
            Text(" · \(f.peak) · ").foregroundStyle(.secondary)
            if editing {
                ReserveEditor(hold: row.hold, store: store)
            } else if let pending = row.pending {
                Text("reserved ").foregroundStyle(.secondary)
                if pending.spinner { ProgressView().controlSize(.mini).padding(.trailing, 3) }
                Text(pending.text).foregroundStyle(.tertiary)
            } else if row.reserve.offered {
                Button { store.openReserve(row.hold, host: row.host) } label: { Text(f.reserved).underline(pattern: .dot) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(f.reservedHover ?? "")
                    .accessibilityHint("Sets the reserve")
            } else {
                Text(f.reserved).foregroundStyle(.secondary).help(row.reserve.usesAll ?? f.reservedHover ?? "")
            }
        }
        .font(.caption).monospacedDigit().lineLimit(1)
    }
}

/// The field: GiB with a stepper. Return applies, Escape or a click elsewhere cancels; the arrow
/// keys and VoiceOver's adjust step it.
private struct ReserveEditor: View {
    let hold: StatusDocument.Hold
    let store: Store
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Text("reserved ").foregroundStyle(.secondary)
            TextField("GiB", text: Binding(get: { store.editing?.text ?? "" }, set: { store.editing?.text = $0 }))
                .textFieldStyle(.roundedBorder).controlSize(.mini).frame(width: 46)
                .focused($focused)
                .onSubmit { Task { await store.submitReserve(hold) } }
                .onExitCommand { store.editing = nil }
                .onKeyPress(.upArrow) { store.stepReserve(hold, up: true); return .handled }
                .onKeyPress(.downArrow) { store.stepReserve(hold, up: false); return .handled }
            Text(" GiB").foregroundStyle(.secondary)
            Stepper("Reserve", onIncrement: { store.stepReserve(hold, up: true) }, onDecrement: { store.stepReserve(hold, up: false) })
                .labelsHidden().controlSize(.mini)
        }
        .onAppear { focused = true }
        .onChange(of: focused) { _, now in if !now { store.editing = nil } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reserve")
        .accessibilityValue("\(store.editing?.text ?? "") GiB")
        .accessibilityAdjustableAction { store.stepReserve(hold, up: $0 == .increment) }
    }
}

/// The time since the attempt started, by the app's clock: every second under a minute, then
/// every minute, only while it is on screen. As wide as "1h 05m", so the sparkline never shifts.
private struct RunClock: View {
    let startNS: Int64
    let now: () -> Date

    var body: some View {
        let start = Date(timeIntervalSince1970: Double(startNS) / 1e9)
        SwiftUI.TimelineView(.periodic(from: start, by: now().timeIntervalSince(start) < 60 ? 1 : 60)) { _ in
            let s = max(0, now().nanosecondsSince1970 - startNS) / 1_000_000_000
            Text("1h 05m").hidden().overlay(alignment: .trailing) { Text(RunTimer.text(startNS: startNS, now: now())) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("running for \(RunningRow.spoken(s))")
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
    }
}

extension View {
    /// The row's items in its context menu, a mark with its checkmark, and as its accessibility
    /// actions; the row one accessibility element while `combined`.
    func rowMenu(_ items: [RowItem], combined: Bool = true, _ perform: @escaping (RowItem) -> Void) -> some View {
        accessibilityElement(children: combined ? .combine : .contain)
            .accessibilityActions {
                ForEach(items, id: \.self) { item in
                    Button(item.checked.map { "\(item.title), \($0 ? "on" : "off")" } ?? item.title) { perform(item) }
                }
            }
            .contextMenu {
                ForEach(items, id: \.self) { item in
                    if let on = item.checked {
                        Toggle(item.title, isOn: Binding(get: { on }, set: { _ in perform(item) }))
                    } else {
                        Button(item.title) { perform(item) }
                    }
                }
            }
    }
}
