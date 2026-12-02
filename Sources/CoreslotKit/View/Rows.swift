import Foundation

/// A label as a row shows it: the command in primary text, the repository in grey after it. Both
/// are the label's own text: shown through `SafeText`.
package struct LabelSplit: Sendable, Equatable {
    package let command: String
    package let repo: String?

    /// `command@repo` at the last `@`; without one, `repo:command` at the last `:`; else, or when
    /// either side would be empty, the whole label.
    package init(_ label: String) {
        if let at = label.lastIndex(of: "@"), at > label.startIndex, label.index(after: at) < label.endIndex {
            (command, repo) = (String(label[..<at]), String(label[label.index(after: at)...]))
        } else if !label.contains("@"), let colon = label.lastIndex(of: ":"), colon > label.startIndex, label.index(after: colon) < label.endIndex {
            (command, repo) = (String(label[label.index(after: colon)...]), String(label[..<colon]))
        } else {
            (command, repo) = (label, nil)
        }
    }

    /// The command as a sentence names it, escaped.
    static func named(_ label: String) -> String { SafeText.display(LabelSplit(label).command) }
}

/// One badge of a running row: its words, its tone and what its hover adds.
package struct Badge: Sendable, Equatable {
    package let text: String
    package let tone: ReasonTone
    package let hover: String?
}

/// A running row's badges, in the row's order; two are shown and the rest go behind "+N".
package struct Badges: Sendable, Equatable {
    package let all: [Badge]

    package init(_ h: StatusDocument.Hold, watch: StatusDocument.Watch) {
        let stopped = h.stops == 1 ? "stopped once" : h.stops == 2 ? "stopped twice" : "stopped \(h.stops) times"
        all = [
            !watch.nextVictim.isEmpty && h.name == watch.nextVictim ? Badge(text: "next to stop", tone: .red, hover: nil) : nil,
            h.stops > 0 ? Badge(text: stopped, tone: .orange, hover: "a reserve set by hand ends with a stop") : nil,
            h.quiet ? Badge(text: "quiet", tone: .mint, hover: nil) : nil,
            h.noStop ? Badge(text: "do not stop", tone: .gray, hover: nil) : nil,
            h.forced ? Badge(text: "started now", tone: .cyan, hover: nil) : nil,
            h.noCPUS.map { Badge(text: "idle " + RunTimer.format($0), tone: .gray, hover: nil) },
        ].compactMap { $0 }
    }

    package var shown: [Badge] { Array(all.prefix(2)) }
    /// "+N" and the others' words, one a line, when there are more than two.
    package var more: (text: String, hover: String)? {
        all.count > 2 ? ("+\(all.count - 2)", all.dropFirst(2).map(\.text).joined(separator: "\n")) : nil
    }
}

/// A running row's figures line, "used 3.1 GiB · peak 4.0 GiB · reserved 4.2 GiB", and its hovers.
package struct Figures: Sendable, Equatable {
    package let used: String
    /// The job uses more than it reserves: `used` takes the warning tint.
    package let usedOver: Bool
    package let usedHover: String?
    package let peak: String
    /// With "(set X)" while a target below the need asked is set.
    package let reserved: String
    package let reservedHover: String?

    /// `peakMiB`: the largest footprint in the row's track, when it has one.
    package init(_ h: StatusDocument.Hold, peakMiB: Int64?) {
        let command = LabelSplit.named(h.label)
        used = "used " + Formatting.gib(h.footprintMiB)
        usedOver = h.footprintMiB > h.needMiB
        usedHover = usedOver ? "uses \(Formatting.gib(h.footprintMiB - h.needMiB)) more than its reserve; the watchdog answers if memory runs short" : nil
        peak = "peak " + Formatting.gib(max(peakMiB ?? 0, h.footprintMiB))
        let set = h.targetMiB.flatMap { $0 < h.askedMiB ? $0 : nil }
        reserved = "reserved " + Formatting.gib(h.needMiB) + (set.map { " (set \(Formatting.gibNumber($0)))" } ?? "")
        let hovers = [
            set.map { "coreslot keeps more while it has too few readings of \(command), or while \(command)'s recent use needs it, and comes back to \(Formatting.gib($0)) after" },
            h.askedMiB != h.needMiB ? "asked \(Formatting.gib(h.askedMiB))" : nil,
        ].compactMap { $0 }
        reservedHover = hovers.isEmpty ? nil : hovers.joined(separator: "\n")
    }

    package var text: String { [used, peak, reserved].joined(separator: " · ") }
}

/// The time a running row shows since its attempt started.
package enum RunTimer {
    /// "42s" under a minute, "3m" under an hour, then "1h 05m"; a start ahead of `now` is "0s".
    package static func text(startNS: Int64, now: Date) -> String {
        format(max(0, now.nanosecondsSince1970 - startNS) / 1_000_000_000)
    }

    static func format(_ s: Int64) -> String {
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        let m = s / 60 % 60
        return "\(s / 3600)h \(m < 10 ? "0" : "")\(m)m"
    }
}

/// The lines built from the holds marked quiet.
package enum QuietLine {
    /// Under the Running heading: "While check runs, no new job starts"; nil while none is quiet.
    package static func text(_ holds: [StatusDocument.Hold]) -> String? {
        let quiet = holds.filter(\.quiet)
        guard let names = names(quiet) else { return nil }
        return "While \(names) \(quiet.count == 1 ? "runs" : "run"), no new job starts"
    }

    /// A waiting row's chip and right column while a quiet job runs.
    package static func waiting(_ holds: [StatusDocument.Hold]) -> (chip: String, right: String)? {
        names(holds.filter(\.quiet)).map { ("Waits for \($0) to end (quiet window)", "after \($0)") }
    }

    /// "a", "a and b", "a, b and c".
    private static func names(_ holds: [StatusDocument.Hold]) -> String? {
        let n = holds.map { LabelSplit.named($0.label) }
        guard let last = n.last else { return nil }
        return n.count == 1 ? last : n.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// The count beside the menu bar glyph: this Mac's waiting and stalled tickets.
package enum WaitingCount {
    package static func of(_ tickets: [StatusDocument.Ticket]) -> Int {
        tickets.filter { $0.state == "waiting" || $0.state == "stalled" }.count
    }
}
