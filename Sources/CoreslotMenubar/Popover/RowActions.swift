import CoreslotKit
import Foundation

/// A reserve sent with `coreslot trim <id> --to`, until a reading shows it as the hold's target.
struct ReserveAsk: Equatable {
    enum Phase { case sending, sent, notTaken }
    let mib: Int64
    var phase: Phase
}

/// The reserve field while it is open: the value the stepper set, the text shown, and why a typed
/// value was moved.
struct ReserveEdit: Equatable {
    let name: String
    var mib: Int64
    var text: String
    var message: String?
}

/// What a row's context menu and its accessibility actions offer.
enum RowItem: Hashable {
    case setReserve, backToAsked, followUse, quiet(Bool), noStop(Bool), stop

    var title: String {
        switch self {
        case .setReserve: "Set reserve…"
        case .backToAsked: "Back to the asked need"
        case .followUse: "Follow use"
        case .quiet: "Quiet window"
        case .noStop: "Do not stop"
        case .stop: "Stop…"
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
    func setReserve(_ h: StatusDocument.Hold, mib: Int64) async {
        guard let id = CoreslotID(h.id) else { return }
        reserves[h.name] = ReserveAsk(mib: mib, phase: .sending)
        await act(.trimTo(id, mib: mib), tooOld: ReserveField.tooOld(host: nil)) { outcome in
            // A reading may have settled it already: the optional chain then changes nothing.
            if outcome == .done { reserves[h.name]?.phase = .sent } else { reserves[h.name] = nil }
        }
    }

    /// Plain `coreslot trim <id>`: the reservation follows what the job uses.
    func followUse(_ h: StatusDocument.Hold) async {
        guard let id = CoreslotID(h.id) else { return }
        await act(.trim(id))
    }

    /// `coreslot quiet|no-stop <id> [--off]`; no confirmation, as unmarking is one more click.
    func mark(quiet: Bool, id: String, on: Bool) async {
        guard let id = CoreslotID(id) else { return }
        await act(.mark(quiet: quiet, id, on: on))
    }

    /// What a reading settles: a reserve it shows, or whose hold ended, is no longer pending; one
    /// sent and still not shown was not taken yet.
    func settle(_ doc: StatusDocument?) {
        guard let doc else { return }
        for (name, ask) in reserves {
            let hold = doc.holds.first { $0.name == name }
            if hold == nil || hold?.targetMiB == ask.mib {
                reserves[name] = nil
            } else if ask.phase == .sent {
                reserves[name]?.phase = .notTaken
            }
        }
        if let e = editing, !doc.holds.contains(where: { $0.name == e.name }) { editing = nil }
    }

    func openReserve(_ h: StatusDocument.Hold) {
        let mib = ReserveField(h).clamp(h.targetMiB ?? h.needMiB).mib
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib))
    }

    func stepReserve(_ h: StatusDocument.Hold, up: Bool) {
        guard let e = editing, e.name == h.name else { return }
        let mib = ReserveField(h).step(e.text == Formatting.gibNumber(e.mib) ? e.mib : typed(e.text) ?? e.mib, up: up)
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib))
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
            return await setReserve(h, mib: mib)
        }
        editing = ReserveEdit(name: h.name, mib: mib, text: Formatting.gibNumber(mib), message: message)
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
