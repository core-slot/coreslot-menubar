import AppKit
import CoreslotKit
import SwiftUI

struct WaitingRowView: View {
    let row: WaitingRow
    let index: Int
    let ids: [String]
    let store: Store
    /// Closes the popover: a confirmation is a standard alert outside it.
    let dismiss: () -> Void
    @State private var hovering = false
    @State private var height: CGFloat = 44
    @Environment(\.revealsRowActions) private var reveal

    var body: some View {
        let gap = store.drag?.gap
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("\(row.position)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Circle().strokeBorder(Palette.label(row.color), lineWidth: 1.5).frame(width: 7, height: 7)
                LabelText(command: row.command, repo: row.repo, label: row.label)
                ForEach(row.marks, id: \.text) { ChipView(text: $0.text, tone: $0.tone, hover: nil).fixedSize() }
                Spacer(minLength: 6)
                if let state = row.state {
                    Text(state).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if (hovering || reveal) && row.menu.contains(.cancel) {
                    RowAction(title: "Cancel request", symbol: "xmark.circle") { perform(.cancel) }
                }
                if let trailing = row.trailing { Text(trailing).font(.callout).monospacedDigit().lineLimit(1).layoutPriority(1) }
            }
            HStack(spacing: 6) {
                if row.movable && (hovering || reveal) {
                    Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                if let chip = row.chip { ChipView(text: chip.text, tone: chip.tone, hover: chip.text) }
                Spacer(minLength: 6)
                Text(row.waited).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            if let note = row.note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .overlay(alignment: .top) { if gap == index { InsertionLine() } }
        .overlay(alignment: .bottom) { if gap == ids.count && index == ids.count - 1 { InsertionLine() } }
        .draggable(if: row.movable) {
            store.drag = (row.id, nil, false)
            return NSItemProvider(object: row.id as NSString)
        }
        .onDrop(of: [.text], delegate: QueueDrop(index: index, height: height, ids: ids, store: store, host: row.host))
        .rowMenu(row.menu, perform)
    }

    private func perform(_ item: RowItem) {
        switch item {
        case .startNow: Task { await store.startNow(row.ticket, host: row.host, beforeAsking: dismiss) }
        case .cancel: dismiss(); store.askToCancel(row.ticket, host: row.host)
        case .quiet(let on): Task { await store.mark(quiet: true, id: row.ticket.id, on: !on, host: row.host) }
        case .noStop(let on): Task { await store.mark(quiet: false, id: row.ticket.id, on: !on, host: row.host) }
        default:
            guard let gap = item.gap(index, of: ids.count), let place = Store.place(gap: gap, moving: index, in: ids) else { return }
            Task { await store.move(row.ticket, to: place, host: row.host) }
        }
    }
}

/// While a waiting row is dragged: drop it here to start it now.
struct StartZone: View {
    let row: WaitingRow
    let store: Store
    let dismiss: () -> Void

    var body: some View {
        let on = store.drag?.start == true
        Text(on ? "Start now: \(row.label)" : "Start now").font(.callout).lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.accentColor : .secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .padding(.horizontal, 14).padding(.top, 8)
            .onDrop(of: [.text], delegate: StartDrop(ticket: row.ticket, host: row.host, store: store, dismiss: dismiss))
    }
}

private struct InsertionLine: View {
    var body: some View { Capsule().fill(Color.accentColor).frame(height: 2).padding(.horizontal, 10).offset(y: -1) }
}

/// A drop on a waiting row: above its middle, the gap above it; below, the gap below it.
private struct QueueDrop: DropDelegate {
    let index: Int
    let height: CGFloat
    let ids: [String]
    let store: Store
    let host: String?

    func validateDrop(info: DropInfo) -> Bool { store.drag != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.drag?.gap = gap(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if let g = store.drag?.gap, g == index || g == index + 1 { store.drag?.gap = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let drag = store.drag, let from = ids.firstIndex(of: drag.id) else { return false }
        store.drag = nil
        guard let place = Store.place(gap: gap(info), moving: from, in: ids),
              let t = store.document(on: host)?.tickets.first(where: { $0.id == drag.id }) else { return false }
        Task { await store.move(t, to: place, host: host) }
        return true
    }

    private func gap(_ info: DropInfo) -> Int { info.location.y < height / 2 ? index : index + 1 }
}

private struct StartDrop: DropDelegate {
    let ticket: StatusDocument.Ticket
    let host: String?
    let store: Store
    let dismiss: () -> Void

    func validateDrop(info: DropInfo) -> Bool { store.drag != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.drag?.start = true
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { store.drag?.start = false }

    func performDrop(info: DropInfo) -> Bool {
        store.drag = nil
        Task { await store.startNow(ticket, host: host, beforeAsking: dismiss) }
        return true
    }
}

extension View {
    /// Draggable only `if`; a drag ended outside any drop is noticed at the next hover without a
    /// button pressed (`ListsSection`).
    @ViewBuilder fileprivate func draggable(if on: Bool, _ provider: @escaping () -> NSItemProvider) -> some View {
        if on { onDrag(provider) } else { self }
    }
}
