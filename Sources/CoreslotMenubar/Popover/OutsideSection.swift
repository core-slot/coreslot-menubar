import AppKit
import CoreslotKit
import SwiftUI

extension NSRunningApplication: RunningApp {
    package var isRegular: Bool { activationPolicy == .regular }
}

extension Store {
    /// Scans when the popover opens, then every 5 s, for the bar's zones and the list, open or
    /// closed; never while the popover is closed. Closing drops the list, so the next opening
    /// does not show this one's zones first.
    func scanWhileOpen(_ open: Bool) {
        outsideLoop?.cancel()
        if !open { (outside, outsideUnread) = (nil, false) }
        outsideLoop = !open ? nil : Task { [weak self] in
            while !Task.isCancelled, let self {
                await scanOutside()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// What memory outside coreslot is made of, on this Mac. It reads the process table only, off
    /// the main actor; a list that comes back once the popover has closed or opened again is dropped.
    func scanOutside() async {
        guard let doc = document else { return }
        let (loop, feed, docker) = (outsideLoop, feed, MemoryBar.docker(dockerShown) != nil)
        let list = await Self.offMain(feed, doc, docker)
        guard loop == outsideLoop else { return }
        (outside, outsideUnread) = (list, list == nil)
        quitting.keep(Set(list?.rows.map(\.app.processIdentifier) ?? []))
    }

    @concurrent private nonisolated static func offMain(_ feed: Feed, _ doc: StatusDocument, _ dockerVMPresent: Bool) async -> sending OutsideList? {
        scan(feed, doc, dockerVMPresent)
    }

    private nonisolated static func scan(_ feed: Feed, _ doc: StatusDocument, _ dockerVMPresent: Bool, readsMemory: Bool = true) -> sending OutsideList? {
        OutsideScan(table: feed.processTable, apps: feed.apps).scan(holds: doc.holds, tickets: doc.tickets, dockerVMPresent: dockerVMPresent, readsMemory: readsMemory)
    }

    /// The job check read again when the person answers, against the reading then: the list may
    /// be 5 s old. An app no longer listed is left to `Quitting`'s `isTerminated`. The compressor
    /// and swap are not read: the check needs the jobs only.
    private func runsNoJob(_ row: OutsideList.Row) -> Bool {
        let refused: String? = if let doc = document, let list = Self.scan(feed, doc, MemoryBar.docker(dockerShown) != nil, readsMemory: false) {
            list.rows.first { $0.app.processIdentifier == row.app.processIdentifier }?.runsJobs == true ? "\(row.name) now runs a coreslot job: it was not quit." : nil
        } else {
            "The process table could not be read: \(row.name) was not quit."
        }
        guard let refused else { return true }
        failure = (refused, now.addingTimeInterval(10))
        Log.actions.say("quit: \(refused)")
        return false
    }

    /// Asks, then quits the app as the Dock does; `Quitting` reads `isTerminated` before the call.
    func askToQuit(_ row: OutsideList.Row) {
        let containers = if case .section(let s)? = dockerShown { s.containers.count } else { 0 }
        let alert = OutsideList.quitAlert(row, holds: document?.holds ?? [], containers: containers, vmMiB: MemoryBar.docker(dockerShown))
        var q = quitting
        let called = q.quit(row.app, alert: alert, now: now) { ask($0.title, $0.message, $0.confirm) && runsNoJob(row) }
        quitting = q
        Log.actions.say("quit: \(called ? "terminate() called" : "nothing called") for \(row.name), pid \(row.app.processIdentifier)")
        guard called else { return }
        // Force Quit is offered 10 s on, if the popover is open then.
        Task {
            try? await Task.sleep(for: .seconds(Quitting.forceAfter))
            if outsideLoop != nil { await scanOutside() }
        }
    }

    /// The second confirmation, then a force quit, while the app has not quit 10 s after Quit.
    func askToForceQuit(_ row: OutsideList.Row) {
        var q = quitting
        let called = q.forceQuit(row.app, alert: OutsideList.forceQuitAlert(row), now: now) { ask($0.title, $0.message, $0.confirm) }
        quitting = q
        Log.actions.say("force quit: \(called ? "forceTerminate() called" : "nothing called") for \(row.name), pid \(row.app.processIdentifier)")
    }
}

/// Outside coreslot, a block of its own above Docker's: one line, the bar's outside part; open,
/// what it is made of. This Mac's, or with `host` another machine's, read with `ps` there.
struct OutsideSection: View {
    let model: MemoryModel
    let store: Store
    @Binding var disclosures: Disclosures
    /// Lit for a moment when the main bar's outside part opens it.
    var highlighted = false
    var host: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DisclosureLine(disclosures: $disclosures, block: .outside) {
                Text("Outside coreslot").font(.subheadline.weight(.semibold))
                Text(OutsideList.figure(outsideMiB: model.outsideMiB, shortMiB: model.next?.shortMiB)).font(.callout.weight(.semibold)).monospacedDigit()
            }
            if disclosures.outside.isOpen {
                OutsideListView(store: store, host: host, outsideMiB: model.outsideMiB, next: model.next, dismiss: { dismiss() }).transition(.disclosure)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.fill(.outside).opacity(highlighted ? 0.15 : 0))
    }
}

/// The outside block's list: the five largest, against the next job's shortfall, with Quit
/// behind a confirmation; then Other, which opens to what is past them; the compressor.
struct OutsideListView: View {
    let store: Store
    /// Another machine's list: no Quit, and its own note.
    let host: String?
    let outsideMiB: Int64
    let next: (text: String, shortMiB: Int64)?
    /// Closes the popover before an alert.
    let dismiss: () -> Void
    @State private var yoursOpen = false
    @State private var otherOpen = false
    @Environment(\.opensOther) private var opensOther

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let next { Text(next.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            let remote = host.flatMap { store.hostReader.machines[$0]?.outside }
            if host == nil, store.outsideUnread { Text("The process table could not be read.").foregroundStyle(.secondary) }
            if let why = remote?.failure { Text(why).foregroundStyle(.secondary) }
            if let list = host == nil ? store.outside : remote?.list {
                Text(host.map(OutsideList.remoteNote) ?? OutsideList.footprintNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let zones = list.zones(outsideMiB: outsideMiB).zones
                let otherZone = zones.contains(where: \.other) ? Palette.otherIndex : nil
                let zone = { (pid: Int32?) in zones.firstIndex { $0.pid == pid && !$0.compressed && !$0.other } }
                let tone = { (ram: Int64, compressed: Int64) in list.twoTone(ramMiB: ram, compressedMiB: compressed, outsideMiB: outsideMiB) }
                let row = { (row: OutsideList.Row, zone: Int?) in
                    OutsideRowView(row: row, zone: zone, bar: next.map { list.bar(row, shortMiB: $0.shortMiB) }, quitsHere: host == nil,
                                   tone: tone(row.ramMiB, row.compressedMiB), offer: store.quitting.offer(row.app, now: store.now),
                                   quit: { dismiss(); store.askToQuit(row) }, forceQuit: { dismiss(); store.askToForceQuit(row) })
                }
                ForEach(list.rows.filter { list.inFive($0.app.processIdentifier) }, id: \.app.processIdentifier) { row($0, zone($0.app.processIdentifier)) }
                if list.inFive(nil) { YoursView(list: list, zone: zone(nil), tone: tone(list.yours.ramMiB, list.yours.compressedMiB), open: $yoursOpen) }
                if let other = list.other(outsideMiB: outsideMiB) {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { otherOpen.toggle() } } label: {
                        HStack(spacing: 6) {
                            ZoneSwatch(docker: false, zone: otherZone)
                            Image(systemName: otherOpen ? "chevron.down" : "chevron.right").font(.caption2)
                            Text("Other")
                            Spacer(minLength: 6)
                            Text(Formatting.gib(other.mib)).monospacedDigit().frame(width: 52, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(otherOpen ? "open" : "closed")
                    TwoToneBar(tone: tone(other.ramMiB, other.compressedMiB), zone: otherZone).padding(.vertical, 2)
                    Text(other.detail).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).padding(.leading, 14)
                    if otherOpen {
                        VStack(alignment: .leading, spacing: 3) {
                            ScrollsPast(count: other.rows.count, rowHeight: 41) {
                                VStack(alignment: .leading, spacing: 3) { ForEach(other.rows, id: \.app.processIdentifier) { row($0, otherZone) } }
                            }
                            if other.yours { YoursView(list: list, zone: otherZone, tone: tone(list.yours.ramMiB, list.yours.compressedMiB), open: $yoursOpen) }
                            if other.systemMiB > 0 {
                                HStack {
                                    Text(other.systemName)
                                    Spacer(minLength: 6)
                                    Text(Formatting.gib(other.systemMiB)).monospacedDigit()
                                }
                                .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, 14)
                        .transition(.disclosure)
                    }
                }
                if let line = list.compressorLine(outsideMiB: outsideMiB) {
                    HStack {
                        Sketch { context, size in Palette.compressedHatch(&context, CGRect(origin: .zero, size: size)) }
                            .frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2)).accessibilityHidden(true)
                        Text(line.text)
                        Spacer(minLength: 6)
                        Text(Formatting.gib(line.mib)).monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                }
                if let next, let covering = list.covering(shortMiB: next.shortMiB) {
                    Divider()
                    Text(covering).foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .onAppear { if opensOther { otherOpen = true } }
    }
}

/// "Your other processes": its size, bar and detail; open, its five largest by name.
private struct YoursView: View {
    let list: OutsideList
    let zone: Int?
    let tone: OutsideList.TwoTone
    @Binding var open: Bool

    var body: some View {
        Button { open.toggle() } label: {
            HStack {
                ZoneSwatch(docker: false, zone: zone)
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2)
                Text(list.yours.name)
                Spacer(minLength: 6)
                Text(Formatting.gib(list.yours.mib)).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        TwoToneBar(tone: tone, zone: zone).padding(.vertical, 2)
        Text(list.yours.detail).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).padding(.leading, 14)
        if open {
            ForEach(list.yoursTop, id: \.name) { p in
                HStack {
                    Text(p.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(Formatting.gib(p.mib)).monospacedDigit()
                }
                .padding(.leading, 14)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct OutsideRowView: View {
    let row: OutsideList.Row
    let zone: Int?
    let bar: OutsideList.ShortBar?
    /// This Mac's row: Quit is offered.
    let quitsHere: Bool
    let tone: OutsideList.TwoTone
    let offer: Quitting.Offer
    let quit: () -> Void
    let forceQuit: () -> Void
    @State private var hovered = false
    @Environment(\.revealsRowActions) private var reveals

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            if !row.also.isEmpty {
                Text("also " + row.also.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 14)
            }
            TwoToneBar(tone: tone, zone: zone).padding(.vertical, 2)
            Text(row.detail).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).padding(.leading, 14)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    /// The name, what is offered, the shortfall bar and the size.
    private var line: some View {
        HStack(spacing: 6) {
            ZoneSwatch(docker: false, zone: zone)
            Text(row.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if row.runsJobs {
                Text("runs coreslot jobs").foregroundStyle(.secondary)
            } else if row.quits && quitsHere {
                switch offer {
                case .quitting: Text("Quitting…").foregroundStyle(.secondary)
                case .forceQuit: Button("Force Quit…", action: forceQuit).controlSize(.mini)
                case .quit: if hovered || reveals { Button("Quit…", action: quit).controlSize(.mini) }
                }
            }
            if let bar {
                if bar.enoughAlone { Text("enough alone").foregroundStyle(.orange) }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.08))
                        Capsule().fill(.orange).frame(width: g.size.width * bar.fill)
                    }
                }
                .frame(width: 36, height: 4)
                .accessibilityHidden(true)
            }
            Text(Formatting.gib(row.mib)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .frame(minHeight: 17)
    }
}

/// A row's memory in RAM, solid in its zone's hue (outside's grey without one), then its
/// compressed memory, hatched, against the list's one scale; under the name, clear of the size.
/// Hidden from VoiceOver: the detail line reads the two figures.
private struct TwoToneBar: View {
    let tone: OutsideList.TwoTone
    let zone: Int?

    var body: some View {
        Sketch { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .primary.opacity(0.08))
            let ram = CGRect(x: 0, y: 0, width: size.width * tone.ram, height: size.height)
            if let zone { Palette.zone(&context, ram, docker: false, index: zone, sharp: true) } else { context.fill(Path(ram), with: Palette.outside) }
            Palette.compressedHatch(&context, CGRect(x: ram.maxX, y: 0, width: size.width * tone.compressed, height: size.height))
        }
        .frame(height: 4)
        .clipShape(Capsule())
        .padding(.leading, 14)
        .padding(.trailing, 58)
        .accessibilityHidden(true)
    }
}
