import CoreslotKit
import Foundation

/// A reserve sent with `coreslot trim <id> --to`, until a reading shows it as the hold's target.
struct ReserveAsk: Equatable {
    enum Phase { case sending, sent, notTaken }
    let mib: Int64
    var phase: Phase
    /// Readings since it was sent that did not show it.
    var unshown = 0
}

/// The reserve field while it is open: the value the stepper set, the text shown, and why a typed
/// value was moved.
struct ReserveEdit: Equatable {
    let name: String
    var mib: Int64
    var text: String
    var message: String?
    /// The machine of the hold; nil for this Mac.
    var host: String?
}

/// A `coreslot move` sent, until the reading after it.
struct Move {
    let id: String
    let place: Place
    var sent = false
}

/// What a row's context menu and its accessibility actions offer.
enum RowItem: Hashable {
    case setReserve, backToAsked, followUse, quiet(Bool), noStop(Bool), stop
    case moveFront, moveUp, moveDown, moveBack, startNow, cancel

    var title: String {
        switch self {
        case .setReserve: "Set reserve…"
        case .backToAsked: "Back to the asked need"
        case .followUse: "Follow use"
        case .quiet: "Quiet window"
        case .noStop: "Do not stop"
        case .stop: "Stop…"
        case .moveFront: "Move to front"
        case .moveUp: "Move up"
        case .moveDown: "Move down"
        case .moveBack: "Move to back"
        case .startNow: "Start now…"
        case .cancel: "Cancel request"
        }
    }

    /// A move as the gap it drops the row `i` of `n` into: 0 above the first row, `n` below the last.
    func gap(_ i: Int, of n: Int) -> Int? {
        switch self {
        case .moveFront: 0
        case .moveUp: i - 1
        case .moveDown: i + 2
        case .moveBack: n
        default: nil
        }
    }

    /// A mark's checkmark; nil for an item without one.
    var checked: Bool? {
        switch self {
        case .quiet(let on), .noStop(let on): on
        default: nil
        }
    }
}

extension Store {
    /// `coreslot trim <id> --to <mib>M`. The row shows the value until a reading shows it as the
    /// hold's target, or the hold ends; a failure returns the row to what `status` says.
    func setReserve(_ h: StatusDocument.Hold, mib: Int64, host: String? = nil) async {
        guard let id = CoreslotID(h.id) else { return }
        if let host { return await hostReader.act(.trimTo(id, mib: mib), on: host) }
        reserves[h.name] = ReserveAsk(mib: mib, phase: .sending)
        await act(.trimTo(id, mib: mib), tooOld: ReserveField.tooOld) { outcome in
            // A reading may have settled it already: the optional chain then changes nothing.
            if outcome == .done { reserves[h.name]?.phase = .sent } else { reserves[h.name] = nil }
        }
    }

    /// Plain `coreslot trim <id>`: the reservation follows what the job uses.
    func followUse(_ h: StatusDocument.Hold, host: String? = nil) async {
        guard let id = CoreslotID(h.id) else { return }
        if let host { return await hostReader.act(.trim(id), on: host) }
        reserves[h.name] = nil
        await act(.trim(id))
    }

    /// `coreslot quiet|no-stop <id> [--off]`; no confirmation, as unmarking is one more click.
    func mark(quiet: Bool, id: String, on: Bool, host: String? = nil) async {
        guard let id = CoreslotID(id) else { return }
        if let host { return await hostReader.act(.mark(quiet: quiet, id, on: on), on: host) }
        await act(.mark(quiet: quiet, id, on: on))
    }

    /// The ticket at `i` of `ids` dropped into gap `gap` (0 above the first row, `ids.count` below
    /// the last): `--first`, `--last`, or `--before` the row below the gap; nil where it already is.
    static func place(gap: Int, moving i: Int, in ids: [String]) -> Place? {
        guard ids.indices.contains(i), gap != i, gap != i + 1 else { return nil }
        if gap <= 0 { return .first }
        if gap >= ids.count { return .last }
        return CoreslotID(ids[gap]).map { .before($0) }
    }

    /// `coreslot move`; no confirmation, as another move undoes it. The row stays where it was
    /// dropped, "Moving…", until the reading after the call.
    func move(_ t: StatusDocument.Ticket, to place: Place, host: String? = nil) async {
        guard let id = CoreslotID(t.id) else { return }
        if let host { return await hostReader.act(.move(id, place), on: host) }
        moving = Move(id: t.id, place: place)
        await act(.move(id, place)) { outcome in
            if outcome == .done { moving?.sent = true } else { moving = nil }
        }
    }

    /// `coreslot start`, asked first only when `StartNowAlert` says so; `beforeAsking` closes the popover
    /// for the alert. The row reads "Starting…" until its ticket leaves the queue or its start
    /// request goes unanswered.
    func startNow(_ t: StatusDocument.Ticket, host: String? = nil, beforeAsking: () -> Void = {}) async {
        guard let id = CoreslotID(t.id), let doc = document(on: host) else { return }
        if StartNowAlert.needed(t, mem: doc.mem, watch: doc.watch) {
            beforeAsking()
            let alert = StartNowAlert.alert(t, mem: doc.mem, holds: doc.holds, host: host)
            guard ask(alert.title, alert.message, alert.confirm) else { return }
        }
        if let host { return await hostReader.act(.start(id), on: host) }
        starting.insert(t.id)
        await act(.start(id)) { if $0 != .done { starting.remove(t.id) } }
    }

    /// What a reading settles: a reserve it shows, or whose hold ended, is no longer pending; one
    /// sent and still not shown was not taken yet. A move sent is settled; a start, once its
    /// ticket left or its request goes unanswered.
    func settle(_ doc: StatusDocument?) {
        if watchAsked?.sent == true { watchAsked = nil }
        guard let doc else { return }
        if let pct = doc.mem?.reservePct.map({ Int($0) }) {
            reservePct = pct
            if !reserveWriting, reserveAsked == pct, reserveSent == pct { (reserveAsked, reserveSent) = (nil, nil) }
        }
        if moving?.sent == true || !doc.tickets.contains(where: { $0.id == moving?.id && $0.live }) { moving = nil }
        starting = starting.filter { id in
            doc.tickets.contains { $0.id == id && $0.live } && !doc.startRequests.contains { $0.ticket == id && $0.unanswered }
        }
        for (name, ask) in reserves {
            let hold = doc.holds.first { $0.name == name }
            if hold == nil || hold?.targetMiB == ask.mib {
                reserves[name] = nil
            } else if ask.phase != .sending {
                reserves[name]?.phase = .notTaken
                reserves[name]?.unshown += 1
                // A run older than `trim --to` never shows it: after three readings the row shows
                // `reserved` again and says so once.
                if ask.unshown >= 2, let hold {
                    reserves[name] = nil
                    failure = ("\(SafeText.display(LabelSplit(hold.label).command)) did not take the reserve of \(Formatting.gib(ask.mib))", now.addingTimeInterval(10))
                }
            }
        }
        if let e = editing, e.host == nil, !doc.holds.contains(where: { $0.name == e.name }) { editing = nil }
    }

    func openReserve(_ h: StatusDocument.Hold, host: String? = nil) {
        let mib = ReserveField(h).clamp(h.targetMiB ?? h.needMiB).mib
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib), host: host)
    }

    func stepReserve(_ h: StatusDocument.Hold, up: Bool) {
        guard let e = editing, e.name == h.name else { return }
        let mib = ReserveField(h).step(e.text == Formatting.gibNumber(e.mib) ? e.mib : typed(e.text) ?? e.mib, up: up)
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib), host: e.host)
    }

    /// Return: a value out of range is brought in with the reason for 5 s and sent at the next
    /// Return; one in range is sent as exact MiB, the stepper's own value when the text shows it.
    func submitReserve(_ h: StatusDocument.Hold) async {
        guard let e = editing, e.name == h.name else { return }
        guard let asked = e.text == Formatting.gibNumber(e.mib) ? e.mib : typed(e.text) else {
            editing?.message = "Type a size in GiB, such as 4.5"
            return
        }
        let (mib, message) = ReserveField(h).clamp(asked)
        guard let message else {
            editing = nil
            return await setReserve(h, mib: mib, host: e.host)
        }
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib), message: message, host: e.host)
        Task {
            try? await Task.sleep(for: .seconds(5))
            if editing?.message == message { editing?.message = nil }
        }
    }

    /// A size typed in GiB, as MiB.
    private func typed(_ text: String) -> Int64? {
        guard let gib = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), gib.isFinite
        else { return nil }
        return Int64((min(max(gib, 0), 1e6) * 1024).rounded())
    }
}
