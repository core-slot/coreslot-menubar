import CoreslotKit
import Foundation

/// The popover as text and fractions, built from what the store holds; the views only lay it out.
struct PopoverModel {
    enum Tone { case calm, tight, critical, unknown }

    enum Body {
        case reading
        case unavailable(state: String, fix: String)
        /// A document of another schema: the header's notice is all there is.
        case noticeOnly
        case live(Live)
    }

    struct Live {
        let memory: MemoryModel
        let running: [RunningRow]
        let waiting: [WaitingRow]
        /// Said under the waiting rows when the record looks off and their reasons are missing.
        let recordNote: String?
        let strip: RunStrip
        let totals: String?
        /// Why the last action failed, escaped, for 10 s.
        let failure: String?
        /// "While check runs, no new job starts", under the Running heading.
        let quietLine: String?
        let watch: WatchLine
    }

    let level: String?
    let tone: Tone
    let notices: [String]
    let body: Body

    /// The most the popover is tall: the visible height of the screen it opens on, below the menu
    /// bar and beside the Dock, less a margin; past it the body scrolls. Unbounded without a screen.
    @MainActor static func maxHeight(on screen: (any ScreenFrames)?) -> CGFloat {
        screen.map { $0.visibleFrame.height - 16 } ?? .infinity
    }
}

/// What `NSScreen` says of its size, in points.
@MainActor protocol ScreenFrames {
    var frame: CGRect { get }
    var visibleFrame: CGRect { get }
}

struct MemoryModel {
    enum Kind: Equatable {
        case outside, docker, used, reserved(short: Bool), room, reserve
        /// A hold's part of the split bar, in its label's colour: its use, and what it reserves beyond it.
        case hold(color: Int), holdReserved(color: Int)
        /// A zone of the outside or the Docker part, by its place among that part's zones: what one
        /// row of its block takes.
        case zone(docker: Bool, index: Int)
        /// The RAM the compressor occupies, after the outside part's zones.
        case compressed
    }

    struct Segment: Identifiable {
        let id: Int
        let kind: Kind
        let fraction: Double
        /// The hold's index in the running list, for the split bar's parts.
        var hold: Int?
        /// A zone's name and size, under the pointer.
        var hover: String?
    }

    struct LegendItem: Identifiable {
        var id: String { text }
        let kind: Kind
        let text: String
        /// Under the pointer: how to change the custom reserve.
        var help: String?
    }

    /// A row of the list under the split bar.
    struct JobRow: Identifiable {
        var id: Int { index }
        let index: Int
        let color: Int
        let label: String
        let text: String
        let note: String?
    }

    var inUse: String?
    var ofMachine: String?
    var free: String?
    var segments: [Segment] = []
    /// The bar split by job, shown on a click on coreslot's block or its legend item.
    var byJob: [Segment] = []
    var jobs: [JobRow] = []
    var legend: [LegendItem] = []
    /// "Custom reserve": "9.6 GiB · 20 %" or "none"; nil from a coreslot without it.
    var reserve: String?
    var shortfall: String?
    /// "Swap: 20.1 GiB on disk, compressed memory that did not fit in RAM" under the legend, from the outside scan, while swap is used.
    var swap: String?
    /// The bar's outside part, and the next job's shortfall, for the outside list.
    var outsideMiB: Int64 = 0
    var next: (text: String, shortMiB: Int64)?
    /// The bar's Docker part, for the Docker block's swatches; nil without one.
    var dockerMiB: Int64?
    var unread: String?
    /// This Mac's bar: its outside part opens what outside is made of.
    var outsideList = true

    /// The bar's parts as fractions of the machine, each in its kind; a hold's in its label's colour.
    /// With `outside`'s scan, the outside part in its zones (`OutsideList.zones`), and with `docker`
    /// the Docker part in its containers' (`DockerModel.zones`), each followed by its plain rest.
    static func segments(_ list: [MemoryBar.Segment], machineMiB machine: Int64, short: Bool, colors: [Int],
                         outside: OutsideList? = nil, docker: DockerModel? = nil) -> [Segment] {
        let parts = list.flatMap { s -> [(kind: Kind, mib: Int64, hold: Int?, hover: String?)] in
            let (kind, hold): (Kind, Int?) = switch s.kind {
            case .outside: (.outside, nil)
            case .docker: (.docker, nil)
            case .used: (.used, nil)
            case .reserved: (.reserved(short: short), nil)
            case .holdUsed(let h): (.hold(color: colors[h]), h)
            case .holdReserved(let h): (.holdReserved(color: colors[h]), h)
            case .room: (.room, nil)
            case .reserve: (.reserve, nil)
            }
            let zoned = kind == .outside ? outside?.zones(outsideMiB: s.mib) : kind == .docker ? docker?.zones(vmMiB: s.mib) : nil
            guard let z = zoned else { return [(kind, s.mib, hold, nil)] }
            return z.zones.enumerated().map { i, zone in
                (zone.compressed ? .compressed : .zone(docker: kind == .docker, index: zone.other ? Palette.otherIndex : i), zone.mib, nil,
                 zone.hover ?? "\(zone.name): about \(Formatting.gib(zone.mib))")
            }
                + [(kind, z.restMiB, nil, nil)]
        }
        return parts.enumerated().map { i, p in
            Segment(id: i, kind: p.kind, fraction: Double(p.mib) / Double(max(1, machine)), hold: p.hold, hover: p.hover)
        }
    }

    /// The bar with each closed block one part in its own kind, named as its plain rest is; open, its
    /// zones, its rest in Other's grey, as Docker's own bar draws the VM.
    static func collapsed(_ segments: [Segment], outside: Bool, docker: Bool) -> [Segment] {
        let zoned = { (d: Bool) in segments.contains { if case .zone(d, _) = $0.kind { true } else { false } } }
        let (outsideZoned, dockerZoned) = (zoned(false), zoned(true))
        let block = { (k: Kind) -> Kind? in
            switch k {
            case .outside, .zone(docker: false, _), .compressed: outside ? nil : .outside
            case .docker, .zone(docker: true, _): docker ? nil : .docker
            default: nil
            }
        }
        var out: [Segment] = []
        for s in segments {
            guard let b = block(s.kind) else {
                let rest = s.kind == .docker ? dockerZoned : s.kind == .outside && outsideZoned
                out.append(rest ? Segment(id: 0, kind: .zone(docker: s.kind == .docker, index: Palette.otherIndex), fraction: s.fraction, hover: s.hover) : s)
                continue
            }
            if let last = out.last, last.kind == b {
                out[out.count - 1] = Segment(id: 0, kind: b, fraction: last.fraction + s.fraction, hover: s.kind == b ? s.hover : last.hover)
            } else {
                out.append(Segment(id: 0, kind: b, fraction: s.fraction, hover: s.kind == b ? s.hover : nil))
            }
        }
        return out.enumerated().map { i, s in Segment(id: i, kind: s.kind, fraction: s.fraction, hold: s.hold, hover: s.hover) }
    }
}

struct RunningRow: Identifiable {
    var id: String { hold.name }
    let hold: StatusDocument.Hold
    /// The label split and escaped: the command first, the repository in grey; the whole label
    /// for hover and accessibility.
    let command: String
    let repo: String?
    let label: String
    let color: Int
    /// Elapsed against the typical run time, 0 to 1; nil without a typical run time.
    let progress: Double?
    let badges: Badges
    let figures: Figures
    let reserve: ReserveField
    /// A reserve sent and not shown yet: "→ 6.0 GiB" with a spinner while it may still be taken.
    let pending: (text: String, spinner: Bool)?
    /// The footprint over the hold's recent past, 0 to 1 of its peak; empty below two points.
    let spark: [Double]
    let peakIndex: Int?
    let stoppable: Bool
    let quiet: String
    /// "first queued 14m ago": a restarted run's timer starts again, its arrival does not.
    let queued: String
    let menu: [RowItem]
    /// The machine it runs on; nil for this Mac.
    let host: String?

    /// The timer for VoiceOver: "3 minutes", "1 hour 5 minutes".
    static func spoken(_ s: Int64) -> String {
        let unit = { (n: Int64, word: String) in "\(n) \(word)\(n == 1 ? "" : "s")" }
        if s < 60 { return unit(s, "second") }
        if s < 3600 { return unit(s / 60, "minute") }
        return unit(s / 3600, "hour") + (s / 60 % 60 > 0 ? " " + unit(s / 60 % 60, "minute") : "")
    }
}

struct WaitingRow: Identifiable {
    var id: String { ticket.id }
    let ticket: StatusDocument.Ticket
    /// Its place in the queue as shown, 1 for the head; where it was dropped while a move runs.
    let position: Int
    let command: String
    let repo: String?
    let label: String
    let color: Int
    /// Why it waits, as a chip in the reason's tone; grey for a code this app does not know.
    let chip: (text: String, tone: ReasonTone?)?
    /// Its marks as chips.
    let marks: [(text: String, tone: ReasonTone)]
    let waited: String
    let trailing: String?
    /// "Moving…", "Starting…", "Cancel requested": what the row waits for a reading to show.
    let state: String?
    /// A line under the row: a quiet job's, or a start its run did not answer.
    let note: String?
    /// A live ticket without a cancel pending: it can be moved and started.
    let movable: Bool
    let menu: [RowItem]
    let host: String?

    /// The chip: a quiet job running makes every ticket wait for it, from the first reading; else
    /// the run's latest `waiting` line.
    static func chip(_ w: EventLine.Waiting?, needMiB: Int64, realMemory: Bool, ageS: Int64, quiet: String?) -> (text: String, tone: ReasonTone?)? {
        if let quiet { return (quiet, .mint) }
        guard let w else { return nil }
        let tone = Words.reasons.first { $0.key == (w.reason.hasPrefix("restart_") ? "restart_" : w.reason) }?.tone
        return (Words.reason(w, needMiB: needMiB, realMemory: realMemory, ageS: ageS) ?? SafeText.display(w.reason), tone)
    }
}

/// Another machine's part in its rows: its state, and why its actions wait, if they do.
struct Remote {
    let host: String
    let machine: Machine
    let blocked: String?
}

/// The last 30 minutes and a forecast zone of a quarter of that after now, drawn as the timeline
/// draws its runs.
struct RunStrip {
    static let pastS: Int64 = 30 * 60

    let startNS: Int64
    let endNS: Int64
    let nowNS: Int64
    let rows: [TimelineModel.Row]

    func x(_ t: Int64) -> Double { Double(t - startNS) / Double(endNS - startNS) }
}

extension Store {
    var popover: PopoverModel {
        guard let reading else { return PopoverModel(level: nil, tone: .unknown, notices: [], body: .reading) }
        switch reading {
        case .problem(let p):
            let words = Words.problem(p)
            // Only the file chosen in Settings is run, so the fix is there, not an install.
            let fix = p == .notFound && chosenBinary != nil ? "The file chosen in Settings did not answer as coreslot: choose another there." : words.fix
            return PopoverModel(level: nil, tone: .unknown, notices: [], body: .unavailable(state: words.state, fix: fix))
        case .notices(let notices):
            return PopoverModel(level: nil, tone: .unknown, notices: notices.map { Words.notice($0).header }, body: .noticeOnly)
        case .document(let doc, let notices):
            return PopoverModel(level: Words.level(doc), tone: Self.tone(doc.watch.level), notices: notices.map { Words.notice($0).header }, body: .live(live(doc)))
        }
    }

    /// Another machine's body, from its last document, with none of this Mac's record, Docker or
    /// outside list; why the last read failed heads it.
    func popover(host: String) -> PopoverModel {
        let m = hostReader.machines[host] ?? Machine()
        guard let doc = m.state.document else {
            return PopoverModel(level: nil, tone: .unknown, notices: [], body: m.state.failure.map { .unavailable(state: $0, fix: "") } ?? .reading)
        }
        let notices = (m.state.failure.map { [$0] } ?? []) + m.state.notices.map { Words.notice($0).header }
        let remote = Remote(host: host, machine: m, blocked: hostReader.blocked(host))
        return PopoverModel(level: Words.level(doc), tone: Self.tone(doc.watch.level), notices: notices, body: .live(live(doc, remote)))
    }

    static func tone(_ level: String) -> PopoverModel.Tone {
        switch level {
        case "green": .calm
        case "yellow": .tight
        case "red", "floor": .critical
        default: .unknown
        }
    }

    private var nowNS: Int64 { now.nanosecondsSince1970 }

    private func live(_ doc: StatusDocument, _ remote: Remote? = nil) -> PopoverModel.Live {
        // Another machine's run log is not read: its chips are the ones status implies.
        let off = remote != nil || recordState == .looksOff
        var live = doc.tickets.filter(\.live)
        // A move runs: the row stays where it was dropped until a reading shows the order.
        if remote == nil, let m = moving, let from = live.firstIndex(where: { $0.id == m.id }) {
            let t = live.remove(at: from)
            let at: Int? = switch m.place {
            case .first: 0
            case .last: live.count
            case .before(let id): live.firstIndex { $0.id == id.description }
            case .after(let id): live.firstIndex { $0.id == id.description }.map { $0 + 1 }
            }
            live.insert(t, at: at ?? from)
        }
        let quiet = QuietLine.waiting(doc.holds)
        let rows = live.enumerated().map { i, t in waitingRow(t, at: i, of: live, doc: doc, quiet: quiet, recordOff: off, remote) }
        let totals = remote != nil ? nil : report.map { r in
            r.runs == 0 ? "Last 24 h: no runs"
                : "Last 24 h: \(r.runs) \(r.runs == 1 ? "run" : "runs") · median wait \(Formatting.duration(r.medianWaitS)) · longest \(Formatting.duration(r.longestWaitS))"
        }
        return PopoverModel.Live(
            memory: memory(doc, remote), running: doc.holds.map { runningRow($0, watch: doc.watch, remote) }, waiting: rows,
            recordNote: remote == nil && off && !rows.isEmpty ? "coreslot's local record looks off, so no reasons or usual times are shown." : nil,
            strip: remote == nil ? strip(doc, recordOff: off) : RunStrip(startNS: 0, endNS: 1, nowNS: 0, rows: []), totals: totals,
            failure: (remote.map { $0.machine.note } ?? failure).flatMap { now < $0.until ? $0.text : nil },
            quietLine: QuietLine.text(doc.holds), watch: watchLine(doc, remote))
    }

    private func memory(_ doc: StatusDocument, _ remote: Remote?) -> MemoryModel {
        var m = MemoryModel()
        let remoteList = remote?.machine.outside?.list
        m.outsideList = remote == nil || remoteList != nil
        guard let mem = doc.mem else {
            m.unread = "Memory could not be read"
            return m
        }
        m.free = Words.free(mem)
        guard let bar = MemoryBar(doc, dockerMiB: remote == nil ? MemoryBar.docker(dockerShown) : nil), let machine = mem.machineMiB, machine > 0 else {
            m.free! += " · \(Formatting.size(mem.reservedMiB)) reserved"
            return m
        }
        let short = bar.shortfallMiB != nil
        let colors = doc.holds.map { color($0.label) }
        let (outside, docker) = remote != nil ? (remoteList, nil) : (self.outside, DockerModel(dockerShown))
        // The reserve is drawn as the custom reserve only: a coreslot without the percent draws none.
        let custom = { (list: [MemoryBar.Segment]) in mem.reservePct == nil ? list.filter { $0.kind != .reserve } : list }
        let segments = { MemoryModel.segments(custom($0), machineMiB: machine, short: short, colors: colors, outside: outside, docker: docker) }
        (m.segments, m.byJob) = (segments(bar.segments), segments(bar.byJob))
        m.jobs = MemoryBar.jobRows(doc.holds).map { .init(index: $0.index, color: colors[$0.index], label: $0.label, text: $0.text, note: $0.note) }
        m.inUse = Formatting.size(bar.segments.prefix { $0.kind != .reserved }.reduce(0) { $0 + $1.mib })
        m.ofMachine = "of \(Formatting.size(machine)) RAM in use"
        m.legend = bar.legend(dockerAgeS: dockerAt.map { Int64(now.timeIntervalSince($0)) }).map { item in
            let kind: MemoryModel.Kind = switch item.kind {
            case .outside: .outside
            case .docker: .docker
            case .coreslot: .used
            case .reserved: .reserved(short: short)
            case .room: .room
            }
            return .init(kind: kind, text: item.text)
        }
        (m.shortfall, m.swap, m.reserve) = (bar.shortfall, outside?.swapLine, Reserve.line(mem))
        (m.outsideMiB, m.next) = (bar.segments.first { $0.kind == .outside }?.mib ?? 0, OutsideList.next(doc))
        // Every part says what it is under the pointer: a zone its own text, the others their legend
        // item's, a job's part on the split bar its row's.
        let legend = m.legend, jobs = m.jobs
        // The part drawn, and past what is free the reserve set: "custom reserve 9.4 of 12.0 GiB".
        let (drawn, set) = (bar.segments.first { $0.kind == .reserve }?.mib ?? 0, mem.reserveMiB ?? 0)
        let reserve = "custom reserve " + (drawn < set ? "\(Formatting.gibNumber(drawn)) of \(Formatting.gib(set))" : Formatting.gib(set))
        let named = { (s: MemoryModel.Segment) -> MemoryModel.Segment in
            guard s.hover == nil else { return s }
            var s = s
            switch s.kind {
            case .hold, .holdReserved: s.hover = s.hold.flatMap { h in jobs.first { $0.index == h } }.map { "\($0.label): \($0.text)" }
            case .reserve: s.hover = reserve
            default: s.hover = legend.first { $0.kind == s.kind }?.text
            }
            return s
        }
        (m.segments, m.byJob) = (m.segments.map(named), m.byJob.map(named))
        if m.segments.contains(where: { $0.kind == .reserve && $0.fraction > 0 }) { m.legend.insert(.init(kind: .reserve, text: reserve, help: Reserve.tip), at: m.legend.firstIndex { $0.kind == .room } ?? m.legend.endIndex) }
        // The compressor's item, after outside's: it is part of it.
        if let text = outside?.compressedLegend(outsideMiB: m.outsideMiB), let i = m.legend.firstIndex(where: { $0.kind == .outside }) {
            m.legend.insert(.init(kind: .compressed, text: text), at: i + 1)
        }
        m.dockerMiB = bar.segments.first { $0.kind == .docker }?.mib
        return m
    }

    /// On another machine the stop is always offered, as coreslot there checks the process; every
    /// action waits while one runs there or its reading is old.
    private func runningRow(_ h: StatusDocument.Hold, watch: StatusDocument.Watch, _ remote: Remote?) -> RunningRow {
        let typical = h.typicalS ?? 0
        let tracks = remote?.machine.state.tracks ?? record.tracks
        let points = tracks.points(h.name)
        let peak = tracks.peak(h.name)
        let top = Double(max(1, peak ?? 0))
        let split = LabelSplit(h.label)
        var reserve = ReserveField(h)
        let acting = remote?.machine.acting.flatMap { $0.action.ids.first?.description == h.id ? $0.words : nil }
        let pending = remote != nil ? acting.map { ($0, true) } : reserves[h.name].map { ask in
            ask.phase == .notTaken ? (ReserveField.pending(ask.mib) + " " + ReserveField.notTakenYet, false) : (ReserveField.pending(ask.mib), true)
        }
        if remote?.blocked != nil { reserve.offered = false }
        let stoppable = remote.map { $0.blocked == nil } ?? (h.stoppable == true && !unchecked.contains(h.name))
        return RunningRow(
            hold: h, command: SafeText.display(split.command), repo: split.repo.map(SafeText.display), label: SafeText.display(h.label),
            color: color(h.label), progress: typical > 0 ? min(1, h.heldForS / Double(typical)) : nil,
            badges: Badges(h, watch: watch), figures: Figures(h, peakMiB: peak), reserve: reserve, pending: pending,
            spark: points.count >= 2 ? points.map { Double($0.footprintMiB) / top } : [],
            peakIndex: points.count >= 2 ? points.lastIndex { $0.footprintMiB == peak } : nil,
            stoppable: stoppable,
            quiet: remote?.blocked ?? Words.quietLine(container: h.container == true, processChecked: !unchecked.contains(h.name)),
            queued: "first queued \(RunTimer.text(startNS: h.arrivalNS, now: now)) ago",
            menu: remote?.blocked != nil ? [] : menu(h, reserve, stoppable: stoppable), host: remote?.host)
    }

    /// The reserve's items where the hold may be trimmed (`ReserveField` says which), the marks,
    /// and v1's stop.
    private func menu(_ h: StatusDocument.Hold, _ reserve: ReserveField, stoppable: Bool) -> [RowItem] {
        let trimmable = reserve.offered || reserve.usesAll != nil
        let below = h.needMiB < h.askedMiB || (h.targetMiB ?? h.askedMiB) < h.askedMiB
        return [
            reserve.offered ? .setReserve : nil, trimmable && below ? .backToAsked : nil,
            trimmable && !(h.trimmed && h.targetMiB == nil) ? .followUse : nil,
            .quiet(h.quiet), .noStop(h.noStop), stoppable ? .stop : nil,
        ].compactMap { $0 }
    }

    private func waitingRow(
        _ t: StatusDocument.Ticket, at i: Int, of all: [StatusDocument.Ticket], doc: StatusDocument,
        quiet: (chip: String, right: String)?, recordOff: Bool, _ remote: Remote?
    ) -> WaitingRow {
        let attempt = recordOff ? nil : t.name.flatMap { runs(ticketName: $0) }
        let chip = WaitingRow.chip(attempt?.waiting, needMiB: t.needMiB, realMemory: attempt?.realMemory ?? false,
                                   ageS: max(0, (nowNS - (attempt?.waitingNS ?? nowNS)) / 1_000_000_000), quiet: quiet?.chip)
        let trailing: String? = if let quiet {
            quiet.right
        } else if t.position == 1 {
            Formatting.firstTicketWait(t.expectedWaitS)
        } else if let typical = attempt?.typicalS, typical > 0 {
            "usually \(Formatting.duration(Double(typical)))"
        } else {
            nil
        }
        let split = LabelSplit(t.label)
        let requested = doc.cancelRequests.contains(t.id)
        let unanswered = !starting.contains(t.id) && doc.startRequests.contains { $0.ticket == t.id && $0.unanswered }
        let acting = remote?.machine.acting.flatMap { $0.action.ids.first?.description == t.id ? $0.words : nil }
        let open = !requested && remote?.blocked == nil
        let marks: [(text: String, tone: ReasonTone)] = (t.quiet ? [("quiet", .mint)] : []) + (t.noStop ? [("do not stop", .gray)] : [])
        let moves: [RowItem] = !open ? [] : (i > 0 ? [.moveFront, .moveUp] : []) + (i < all.count - 1 ? [.moveDown, .moveBack] : []) + [.startNow]
        return WaitingRow(
            ticket: t, position: i + 1, command: SafeText.display(split.command), repo: split.repo.map(SafeText.display),
            label: SafeText.display(t.label), color: color(t.label), chip: chip, marks: marks,
            waited: "waited \(Formatting.duration(t.waitedS))", trailing: trailing,
            state: acting ?? (requested ? "Cancel requested" : remote != nil ? nil : moving?.id == t.id ? "Moving…" : starting.contains(t.id) ? "Starting…" : nil),
            note: unanswered ? "\(SafeText.display(split.command))'s run does not answer: it is stopped, stalled, or an older coreslot"
                : t.quiet ? "when it starts, the others wait" : nil,
            movable: open, menu: remote?.blocked != nil ? [] : moves + [.quiet(t.quiet), .noStop(t.noStop)] + (requested ? [] : [.cancel]), host: remote?.host)
    }

    private func runs(ticketName: String) -> Runs.Attempt? { record.runs.waiting(ticketName: ticketName) }

    /// The runs of the last 30 minutes, the latest 10.
    private func strip(_ doc: StatusDocument, recordOff: Bool) -> RunStrip {
        let (now, past) = (nowNS, RunStrip.pastS * 1_000_000_000)
        let rows = runRows(doc, nowNS: now, recordOff: recordOff, fromNS: now - past)
        return RunStrip(startNS: now - past, endNS: now + past / 4, nowNS: now, rows: Array(rows.suffix(10)))
    }
}
