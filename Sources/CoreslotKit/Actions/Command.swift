import Foundation

/// A ticket's or a hold's id as coreslot names it, `^[0-9]{20}-[0-9]{10}-[0-9]{6}$`: the only
/// text from a status document an action may carry.
package struct CoreslotID: Sendable, Hashable, CustomStringConvertible {
    package let description: String

    package init?(_ s: String) {
        let b = Array(s.utf8)
        guard b.count == 38, b.indices.allSatisfy({ [20, 31].contains($0) ? b[$0] == UInt8(ascii: "-") : (48...57).contains(b[$0]) })
        else { return nil }
        description = s
    }
}

/// Where `coreslot move` puts a ticket.
package enum Place: Sendable { case first, last, before(CoreslotID), after(CoreslotID) }

/// How much of a machine's memory coreslot keeps free for the person: none, 10 % or 25 %.
package enum MemoryLevel: String, Sendable, CaseIterable, Decodable { case max, medium, light }

/// A coreslot command the app runs, here or on another machine. Its arguments are fixed words,
/// ids and sizes the kit formats; nothing else can be written into one.
package enum CoreslotAction: Sendable {
    case cancel(CoreslotID), move(CoreslotID, Place), start(CoreslotID), watch(enforce: Bool)
    /// `coreslot quiet` when `quiet`, else `coreslot no-stop`; `--off` when not `on`.
    case mark(quiet: Bool, CoreslotID, on: Bool)
    case trim(CoreslotID), trimTo(CoreslotID, mib: Int64), stop(CoreslotID)
    /// `coreslot memory <level>`, and `coreslot memory --reserve <mib>M`, the memory kept free on top.
    case memory(MemoryLevel), reserve(mib: Int64)

    /// The arguments after `coreslot`.
    package var argv: [String] {
        switch self {
        case .cancel(let id): ["cancel", "\(id)"]
        case .move(let id, .first): ["move", "\(id)", "--first"]
        case .move(let id, .last): ["move", "\(id)", "--last"]
        case .move(let id, .before(let other)): ["move", "\(id)", "--before", "\(other)"]
        case .move(let id, .after(let other)): ["move", "\(id)", "--after", "\(other)"]
        case .start(let id): ["start", "\(id)"]
        case .watch(let enforce): ["watch", enforce ? "enforce" : "observe"]
        case .mark(let quiet, let id, let on): [quiet ? "quiet" : "no-stop", "\(id)"] + (on ? [] : ["--off"])
        case .trim(let id): ["trim", "\(id)"]
        case .trimTo(let id, let mib): ["trim", "\(id)", "--to", "\(mib)M"]
        case .stop(let id): ["stop", "\(id)"]
        case .memory(let level): ["memory", level.rawValue]
        case .reserve(let mib): ["memory", "--reserve", "\(mib)M"]
        }
    }
}
