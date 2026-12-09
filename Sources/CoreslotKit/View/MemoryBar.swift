import Foundation

/// One zone of a bar part, outside's or Docker's: what one row of its block takes. `pid` is an
/// outside row's app, nil for the person's other processes and for a container.
package struct Zone: Sendable, Equatable {
    package let name: String
    package let mib: Int64
    package var pid: Int32?
    /// The outside part's compressor, drawn in a tone of its own.
    package var compressed = false
    /// The outside part's Other: what is not among the largest, in a colour of its own.
    package var other = false
    /// What the pointer reads on it; by default "name: about size".
    package var hover: String?

    /// How many of a part's largest are named zones, outside's and Docker's: one colour each.
    package static let named = 4

    /// The `named` largest of `all` above 0, largest first.
    static func largest(_ all: [Zone]) -> [Zone] {
        Array(all.filter { $0.mib > 0 }.sorted { ($0.mib, $1.name) > ($1.mib, $0.name) }.prefix(named))
    }

    /// The largest of `all`, largest first, and what is left of `partMiB`, the part's plain rest.
    /// Nil without any, or when `whole` (the largest when not given) comes to more than the part.
    static func top(_ all: [Zone], of partMiB: Int64, whole: Int64? = nil) -> (zones: [Zone], restMiB: Int64)? {
        let top = largest(all)
        let sum = top.reduce(0) { $0 + $1.mib }
        guard !top.isEmpty, (whole ?? sum) <= partMiB else { return nil }
        return (top, partMiB - sum)
    }
}

/// The bar of the whole machine from one `status` reading: only sums and differences of its keys,
/// with Docker's VM taken from the slower `status --docker` reading when there is one. Left to
/// right: outside, Docker, coreslot used, coreslot reserved beyond use, the reserve, free for
/// coreslot; memory in use is one run from the left edge and ends where coreslot's use ends.
package struct MemoryBar: Sendable, Equatable {
    package enum Kind: Sendable, Equatable {
        /// Memory in use less coreslot's footprints and Docker's VM.
        case outside
        /// Docker's VM process, cut to what outside has.
        case docker
        /// coreslot's footprints together, cut to memory in use.
        case used
        /// `headroom_mib − reserve_mib − room_mib`, cut to what free memory has beside the reserve.
        /// In the by-job split, what no hold accounts for.
        case reserved
        /// The by-job split: the hold at this index of the document's holds, its footprint and
        /// what it reserves beyond it (`need_mib − footprint_mib`, never below 0).
        case holdUsed(Int), holdReserved(Int)
        case room, reserve
    }

    package struct Segment: Sendable, Equatable {
        package let kind: Kind
        package let mib: Int64
    }

    package struct LegendItem: Sendable, Equatable {
        package enum Kind: Sendable, Equatable { case outside, docker, coreslot, reserved, room }
        package let kind: Kind
        package let text: String
    }

    /// One row of the list under the bar while it is split by job.
    package struct JobRow: Sendable, Equatable {
        /// The hold's index in the document's holds.
        package let index: Int
        package let label: String
        package let text: String
        package let note: String?
    }

    /// Left to right; together they are the machine's memory.
    package let segments: [Segment]
    /// The same bar with coreslot's two parts split per hold, in the holds' order: every hold's
    /// use first, then every hold's reserve, so in use still ends at one point.
    package let byJob: [Segment]
    /// `-room_mib` when the holds reserve more than the machine offers; the reserved part is then
    /// cut to what free memory has.
    package let shortfallMiB: Int64?
    /// `headroom_mib − reserve_mib − room_mib` unclipped: what coreslot's item says is reserved.
    package let reservedMiB: Int64
    /// What everything outside coreslot leaves, while the reserve is above it: nothing new starts.
    package let availableMiB: Int64?

    /// `dockerMiB`: the VM's footprint (`docker(_:)`), or nil to draw no Docker part.
    package init?(_ doc: StatusDocument, dockerMiB: Int64? = nil) {
        guard let m = doc.mem, let machine = m.machineMiB, let headroom = m.headroomMiB,
              let reserve = m.reserveMiB, let room = m.roomMiB
        else { return nil }
        let free = min(max(0, headroom), machine)
        var left = machine - free
        let used = doc.holds.map { h in
            let f = min(h.footprintMiB, left)
            left -= f
            return f
        }
        let docker = dockerMiB.map { min(max(0, $0), left) }
        let reserveShown = min(reserve, free)
        reservedMiB = headroom - reserve - room
        let reserved = min(max(0, reservedMiB), free - reserveShown)
        var budget = reserved
        // Cut from the right under a shortfall: the last hold's part first.
        let grown = doc.holds.map { h in
            let r = min(max(0, h.needMiB - h.footprintMiB), budget)
            budget -= r
            return r
        }
        let outside = [Segment(kind: .outside, mib: left - (docker ?? 0))] + (docker.map { [Segment(kind: .docker, mib: $0)] } ?? [])
        let rest = [Segment(kind: .reserve, mib: reserveShown), Segment(kind: .room, mib: free - reserveShown - reserved)]
        segments = outside + [Segment(kind: .used, mib: used.reduce(0, +)), Segment(kind: .reserved, mib: reserved)] + rest
        byJob = outside + used.enumerated().map { Segment(kind: .holdUsed($0), mib: $1) }
            + grown.enumerated().map { Segment(kind: .holdReserved($0), mib: $1) }
            + (budget > 0 ? [Segment(kind: .reserved, mib: budget)] : []) + rest
        shortfallMiB = room < 0 ? -room : nil
        availableMiB = m.outsideMiB.map { machine - $0 }.flatMap { reserve > $0 ? max(0, $0) : nil }
    }

    /// The VM's footprint on the Mac, from a reading that is `ok` and found the VM's process.
    package static func docker(_ reading: DockerReading?) -> Int64? {
        guard case .section(let s)? = reading, s.state == "ok", s.vm.identified else { return nil }
        return s.vm.footprintMiB
    }

    private func mib(_ kind: Kind) -> Int64 { segments.first { $0.kind == kind }?.mib ?? 0 }

    /// "outside 14.4 GiB · Docker 5.5 GiB · coreslot used 11.5 GiB · coreslot reserved 6.6 GiB ·
    /// free for coreslot 2.0 GiB"; coreslot's items only while their parts are drawn.
    /// Docker's figure comes from the slower reading, `dockerAgeS` old: past 10 s its item says so,
    /// "Docker 5.5 GiB · 40 s ago".
    package func legend(dockerAgeS: Int64? = nil) -> [LegendItem] {
        let g = Formatting.gib
        let age = dockerAgeS.flatMap { $0 > 10 ? " · \($0) s ago" : nil } ?? ""
        return [LegendItem(kind: .outside, text: "outside \(g(mib(.outside)))")]
            + (segments.contains { $0.kind == .docker } ? [LegendItem(kind: .docker, text: "Docker \(g(mib(.docker)))" + age)] : [])
            + (mib(.used) > 0 || mib(.reserved) > 0 ? [LegendItem(kind: .coreslot, text: "coreslot used \(g(mib(.used)))")] : [])
            + (mib(.reserved) > 0 ? [LegendItem(kind: .reserved, text: "coreslot reserved \(g(mib(.reserved)))")] : [])
            + [LegendItem(kind: .room, text: "\(Words.freeForCoreslot) \(g(mib(.room)))")]
    }

    /// "Above the 9.4 GiB available, so nothing new starts." while the reserve is; else, under a shortfall, "Jobs hold 2.1 GiB more than is free".
    package var shortfall: String? {
        availableMiB.map { "Above the \(Formatting.gib($0)) available, so nothing new starts." }
            ?? shortfallMiB.map { "Jobs hold \(Formatting.gib($0)) more than is free" }
    }

    /// The list under the split bar: "3.1 GiB used · 1.1 GiB reserved more" per hold.
    package static func jobRows(_ holds: [StatusDocument.Hold]) -> [JobRow] {
        holds.enumerated().map { i, h in
            let more = max(0, h.needMiB - h.footprintMiB)
            return JobRow(index: i, label: SafeText.display(h.label),
                          text: "\(Formatting.gib(h.footprintMiB)) used" + (more > 0 ? " · \(Formatting.gib(more)) reserved more" : ""),
                          note: h.container == true ? "container: its memory is in Docker" : nil)
        }
    }
}
