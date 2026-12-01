import CoreslotKit
import SwiftUI

extension Store {
    /// This Mac first, then each host of Settings; none while that list is empty. Drawn whatever
    /// this Mac's reading is: not found, a problem or notices alone give This Mac's failure line.
    var miniatures: [(host: String?, mini: Miniature)] {
        guard !hostNames.isEmpty else { return [] }
        let failure: String? = switch reading {
        case .problem(let p)?: Words.problem(p).state
        case .notices(let n)?: n.first.map { Words.notice($0).header }
        case .document?, nil: nil
        }
        let here = Miniature(name: "This Mac", document: document, failure: failure, readAt: nil, triedAt: nil, now: now)
        return [(nil, here)] + hostReader.hosts.compactMap { h in
            hostReader.machines[h].map { m in
                (h, Miniature(name: h, document: m.state.document, failure: m.state.failure, readAt: m.state.readAt, triedAt: m.state.triedAt, now: now))
            }
        }
    }
}

/// At the bottom of the popover: one miniature per machine; a click shows that machine.
struct MachinesSection: View {
    let store: Store

    var body: some View {
        let minis = store.miniatures
        if !minis.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Machines").font(.subheadline.weight(.semibold))
                ForEach(Array(minis.enumerated()), id: \.offset) { _, item in
                    Button { store.shownHost = item.host } label: { MiniatureView(mini: item.mini) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

private struct MiniatureView: View {
    let mini: Miniature

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let level = mini.level {
                    Circle().fill(HeaderView.dot(Store.tone(mini.levelCode ?? ""))).frame(width: 7, height: 7)
                    Text(level).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(mini.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                if !mini.bar.isEmpty {
                    MemoryBarView(segments: MemoryModel.segments(mini.bar, machineMiB: mini.machineMiB, short: false, colors: []), hovered: nil)
                        .frame(width: 110, height: 6)
                }
            }
            Text(mini.line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
