import Darwin
import Foundation

/// One process as the kernel lists it, with what the outside list reads of it.
package struct ProcessEntry: Sendable, Equatable {
    package let pid: Int32
    package let ppid: Int32
    package let uid: UInt32
    /// The kernel's name for it (16 bytes), or its executable's file name where Docker's may be cut.
    package let name: String
    /// Its resource coalition (`proc_pidinfo` flavour 20); nil when that cannot be read.
    package let coalition: UInt64?
    /// `ri_phys_footprint`, in bytes, its compressed and swapped pages at full size, as Activity
    /// Monitor shows it; 0 when it cannot be read.
    package let footprint: Int64
    /// `ri_resident_size`, in bytes: what is in RAM now, a shared page counted in each process.
    package let resident: Int64
    /// `TASK_VM_INFO`'s `compressed`, in bytes: its pages in the compressor, those swapped out
    /// included, as Activity Monitor's Compressed Memory column; 0 when it cannot be read.
    package let compressed: Int64

    package init(pid: Int32, ppid: Int32, uid: UInt32, name: String, coalition: UInt64?, footprint: Int64, resident: Int64 = 0, compressed: Int64 = 0) {
        (self.pid, self.ppid, self.uid, self.name, self.coalition, self.footprint, self.resident, self.compressed) = (pid, ppid, uid, name, coalition, footprint, resident, compressed)
    }
}

/// The compressor and swap, in MiB, each read on its own and nil when it could not be: the
/// compressor occupies `occupiedMiB` of RAM and holds `storedMiB` of pages; `swapMiB` is on disk.
package struct SystemMemory: Sendable, Equatable {
    package struct Compressor: Sendable, Equatable {
        package let occupiedMiB: Int64, storedMiB: Int64
        package init(occupiedMiB: Int64, storedMiB: Int64) { (self.occupiedMiB, self.storedMiB) = (occupiedMiB, storedMiB) }
    }
    package let compressor: Compressor?, swapMiB: Int64?

    package init(compressor: Compressor? = nil, swapMiB: Int64? = nil) { (self.compressor, self.swapMiB) = (compressor, swapMiB) }
}

package protocol ProcessTable: Sendable {
    /// Every process; nil when the table cannot be listed. Only reads.
    func list() -> [ProcessEntry]?
    /// The compressor and swap, read once per scan. Only reads.
    func memory() -> SystemMemory
}

extension ProcessTable {
    package func memory() -> SystemMemory { SystemMemory() }
}

/// An app of the person's session, as `NSWorkspace` lists it; the outside list quits only through it.
package protocol RunningApp: AnyObject {
    var processIdentifier: pid_t { get }
    var localizedName: String? { get }
    var bundleIdentifier: String? { get }
    /// Its activation policy is `.regular`: it has a Dock icon and a menu bar.
    var isRegular: Bool { get }
    var isTerminated: Bool { get }
    @discardableResult func terminate() -> Bool
    @discardableResult func forceTerminate() -> Bool
}

/// What the memory outside coreslot is made of: one row per app with everything in its resource
/// coalition, Docker Desktop, the person's other processes, and the rest as a remainder.
package struct OutsideScan {
    package static let dockerBundle = "com.docker.docker"
    /// Docker's backend and the VM programs of its two backends, matched by file name as coreslot does.
    static let dockerBackend = "com.docker.backend", dockerVMs: Set = ["com.apple.Virtualization.VirtualMachine", "com.docker.sailor"]

    private let table: any ProcessTable
    private let apps: () -> [any RunningApp]
    private let uid: UInt32
    private let me: Int32

    /// `uid`: the person's, whose other processes are a row of their own; `me`: this app's pid.
    package init(table: any ProcessTable, apps: @escaping () -> [any RunningApp], uid: UInt32 = getuid(), me: Int32 = getpid()) {
        (self.table, self.apps, self.uid, self.me) = (table, apps, uid, me)
    }

    private enum Key: Hashable { case docker, coalition(UInt64), tree(Int32) }

    /// Nil when the process table cannot be listed. The jobs' trees (live holds' and live tickets'
    /// pids and every process under them) are in no row; an app whose group holds one is not quit.
    /// `dockerVMPresent`: the bar draws Docker's VM, so its process leaves Docker's row;
    /// `readsMemory`: false leaves the compressor and swap unread.
    package func scan(holds: [StatusDocument.Hold], tickets: [StatusDocument.Ticket], dockerVMPresent: Bool, readsMemory: Bool = true) -> OutsideList? {
        guard let procs = table.list() else { return nil }
        let byPID = Dictionary(procs.map { ($0.pid, $0) }) { a, _ in a }
        let children = Dictionary(grouping: procs, by: \.ppid)
        var jobs = Set<Int32>()
        var stack = (holds.map(\.pid) + tickets.filter(\.live).compactMap(\.pid)).filter { (2...Int64(Int32.max)).contains($0) }.map { Int32($0) }
        while let pid = stack.popLast() {
            guard byPID[pid] != nil, jobs.insert(pid).inserted else { continue }
            stack += children[pid, default: []].map(\.pid)
        }
        let apps = apps()
        let dockerApp = apps.first { $0.bundleIdentifier == Self.dockerBundle }
        let dockerCoalitions = Set(procs.filter { $0.name == Self.dockerBackend }.compactMap(\.coalition)
            + [dockerApp.flatMap { byPID[$0.processIdentifier]?.coalition }].compactMap { $0 })
        // Each app's group: its coalition, or where that cannot be read, its tree.
        var members: [Key: [any RunningApp]] = [:]
        if let dockerApp { members[dockerCoalitions.isEmpty ? .tree(dockerApp.processIdentifier) : .docker] = [dockerApp] }
        for app in apps where app.isRegular && app !== dockerApp {
            guard let p = byPID[app.processIdentifier] else { continue }
            let key = p.coalition.map { dockerCoalitions.contains($0) ? Key.docker : .coalition($0) } ?? .tree(p.pid)
            members[key, default: []].append(app)
        }
        func ancestors(_ pid: Int32) -> [Int32] {
            var (out, at) = ([Int32](), Optional(pid))
            while let p = at, out.count < 64, !out.contains(p) {
                out.append(p)
                at = byPID[p].map(\.ppid)
            }
            return out
        }
        func group(_ p: ProcessEntry) -> Key? {
            if let c = p.coalition {
                let key = dockerCoalitions.contains(c) ? Key.docker : .coalition(c)
                if members[key] != nil { return key }
            }
            return ancestors(p.pid).lazy.map(Key.tree).first { members[$0] != nil }
        }
        let busy = Set(jobs.compactMap { byPID[$0].flatMap(group) })
        var (bytes, ram, compressed, yours, yoursRAM, yoursCompressed) = ([Key: Int64](), [Key: Int64](), [Key: Int64](), [String: Int64](), Int64(0), Int64(0))
        for p in procs where !jobs.contains(p.pid) {
            let key = group(p)
            if dockerVMPresent, key == .docker, Self.dockerVMs.contains(p.name) { continue }
            if let key {
                bytes[key, default: 0] = Self.plus(bytes[key, default: 0], p.footprint)
                ram[key, default: 0] = Self.plus(ram[key, default: 0], p.resident)
                compressed[key, default: 0] = Self.plus(compressed[key, default: 0], p.compressed)
            } else if p.uid == uid {
                yours[p.name, default: 0] = Self.plus(yours[p.name, default: 0], p.footprint)
                yoursRAM = Self.plus(yoursRAM, p.resident)
                yoursCompressed = Self.plus(yoursCompressed, p.compressed)
            }
        }
        let rows = members.map { key, group in
            // Named after the outermost app: none of its ancestors is another app of the group.
            let sorted = group.sorted { $0.processIdentifier < $1.processIdentifier }
            let pids = Set(sorted.map(\.processIdentifier))
            let outer = sorted.first { !ancestors($0.processIdentifier).dropFirst().contains(where: pids.contains) } ?? sorted[0]
            let docker = key == .docker || outer === dockerApp
            let runsJobs = busy.contains(key)
            return OutsideList.Row(
                name: Self.name(outer), also: sorted.filter { $0 !== outer }.map(Self.name), mib: OutsideList.mib(bytes[key] ?? 0),
                ramMiB: OutsideList.mib(ram[key] ?? 0), compressedMiB: OutsideList.mib(compressed[key] ?? 0), app: outer, isDocker: docker, runsJobs: runsJobs,
                quits: !runsJobs && outer.processIdentifier != me && outer.bundleIdentifier != "com.apple.finder" && (outer.isRegular || docker))
        }
        let top = yours.map { OutsideList.Named(name: SafeText.display($0), mib: OutsideList.mib($1)) }
        return OutsideList(
            rows: rows.sorted { ($0.mib, $1.name) > ($1.mib, $0.name) },
            yours: .init(name: "Your other processes", mib: OutsideList.mib(yours.values.reduce(0, Self.plus)), ramMiB: OutsideList.mib(yoursRAM),
                         compressedMiB: OutsideList.mib(yoursCompressed)),
            yoursTop: Array(top.sorted { ($0.mib, $1.name) > ($1.mib, $0.name) }.prefix(5)), system: readsMemory ? table.memory() : SystemMemory())
    }

    /// Bytes summed over a table, which may be another host's: saturating, never trapping.
    static func plus(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, over) = a.addingReportingOverflow(b)
        return over ? (b < 0 ? .min : .max) : sum
    }

    static func name(_ app: any RunningApp) -> String {
        SafeText.display(app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)")
    }
}

/// The outside block's list, from one scan; the figures that depend on the reading
/// (the remainder, the shortfall) are asked of it with the reading's numbers.
package struct OutsideList {
    package struct Row {
        package let name: String
        /// The other apps of its coalition, under its name.
        package let also: [String]
        package let mib: Int64
        /// What of it is in RAM now.
        package let ramMiB: Int64
        /// What of it is compressed, in the compressor's RAM or in swap: macOS does not say which.
        package let compressedMiB: Int64
        /// The instance the list was built from: the one quit, and only through `Quitting`.
        package let app: any RunningApp
        package let isDocker: Bool
        /// Its group holds a process of a live hold or a live ticket.
        package let runsJobs: Bool
        /// Quit is offered: a `.regular` app or Docker Desktop, not Finder, not this app, running no job.
        package let quits: Bool

        package var detail: String { OutsideList.detail(ramMiB: ramMiB, compressedMiB: compressedMiB) }
    }

    package struct Named: Sendable, Equatable {
        package let name: String
        package let mib: Int64
        package var ramMiB: Int64 = 0
        package var compressedMiB: Int64 = 0

        package var detail: String { OutsideList.detail(ramMiB: ramMiB, compressedMiB: compressedMiB) }
    }

    /// A row's line under its bar: "in RAM 4.1 · compressed or in swap 18.4", in GiB; the second
    /// part when it shows.
    static func detail(ramMiB: Int64, compressedMiB: Int64) -> String {
        let compressed = Formatting.gibNumber(compressedMiB)
        return "in RAM \(Formatting.gibNumber(ramMiB))" + (compressed == "0.0" ? "" : " · compressed or in swap \(compressed)")
    }

    /// A row's two-tone bar, as fractions of the list's scale: its memory in RAM, then its compressed.
    package struct TwoTone: Sendable, Equatable {
        package let ram: Double, compressed: Double
    }

    /// Everything in outside past the five largest: the apps past them, the person's other
    /// processes when they are not among them, and the system's part. `mib` is the size column's
    /// figure, the apps' footprints and the system's RAM.
    package struct Other {
        package let rows: [Row]
        package let yours: Bool
        /// The system's part: system and other users, with the compressor's RAM in it while the
        /// compressor could not be read (`systemName` says which).
        package let systemMiB: Int64
        package let systemName: String
        package let mib: Int64, ramMiB: Int64, compressedMiB: Int64

        package var detail: String { OutsideList.detail(ramMiB: ramMiB, compressedMiB: compressedMiB) }

        /// "3 more apps, your other processes and system and other users".
        package var parts: String {
            OutsideList.joined((rows.isEmpty ? [] : ["\(rows.count) more app" + (rows.count == 1 ? "" : "s")])
                + (yours ? ["your other processes"] : []) + (systemMiB > 0 ? [systemName.lowercased()] : []))
        }
    }

    package struct ShortBar: Sendable, Equatable {
        /// 0 to 1 of the shortfall.
        package let fill: Double
        package let enoughAlone: Bool
    }

    /// Apps and Docker Desktop, largest first.
    package let rows: [Row]
    package let yours: Named
    /// "Your other processes" by name, the five largest.
    package let yoursTop: [Named]
    /// The compressor and swap, read with the table.
    package let system: SystemMemory

    /// Said under the list's first line: the rows' figures are footprints.
    package static let footprintNote = "Each app's size includes its compressed and swapped memory, as in Activity Monitor, "
        + "so the sizes can add up to more than outside; macOS does not say per app how much is compressed and how much is in swap."

    /// Said under another machine's first line: its list is `ps`'s, in RAM only.
    package static func remoteNote(_ host: String) -> String {
        "Read with ps on \(SafeText.display(host)) every minute: what each app has in RAM. ps does not say what is compressed or in swap."
    }

    /// Bytes to MiB, rounded, within `Clamp.amount` as the document's sizes are. Every figure the
    /// list holds comes through here, so a sum of fewer than 2^22 of them stays below 2^62: no sum
    /// or difference of the list's can overflow, whatever a table said. Scaling is in `Double`.
    static func mib(_ bytes: Int64) -> Int64 { min(max(0, (bytes >> 20) + (bytes >> 19 & 1)), Clamp.amount.upperBound) }

    /// "System and other users": outside less every row's memory in RAM, the person's other
    /// processes' and the RAM the compressor occupies, never below 0, counted as the bar's zones
    /// are: the rows' sizes include compressed and swapped memory and come to more than outside.
    /// Nil when the compressor could not be read, as the figure would hold its RAM.
    package func remainder(outsideMiB: Int64) -> Int64? {
        system.compressor.map { max(0, outsideMiB - rows.reduce(0) { $0 + $1.ramMiB } - yours.ramMiB - max(0, $0.occupiedMiB)) }
    }

    /// The five largest by memory in RAM, the person's other processes among the candidates (`pid` nil).
    private var five: [Zone] {
        Zone.largest(rows.map { Zone(name: $0.name, mib: $0.ramMiB, pid: $0.app.processIdentifier) } + [Zone(name: yours.name, mib: yours.ramMiB, pid: nil)])
    }

    /// Whether the row of this app, or the person's other processes (nil), is among the five largest.
    package func inFive(_ pid: Int32?) -> Bool { five.contains { $0.pid == pid } }

    /// What is past the five largest; nil when nothing is.
    package func other(outsideMiB: Int64) -> Other? {
        let top = Set(five.map(\.pid))
        let (apps, mine) = (rows.filter { !top.contains($0.app.processIdentifier) }, !top.contains(nil) && yours.mib > 0)
        // Without a compressor reading its RAM cannot be told apart, so the system's part holds it, and says so.
        let read = remainder(outsideMiB: outsideMiB)
        let system = read ?? max(0, outsideMiB - rows.reduce(0) { $0 + $1.ramMiB } - yours.ramMiB)
        let name = read != nil ? "System and other users" : "System, other users and the compressor"
        guard !apps.isEmpty || mine || system > 0 else { return nil }
        let sum = { (f: (Row) -> Int64, y: Int64) in apps.reduce(0) { $0 + f($1) } + (mine ? y : 0) }
        return Other(rows: apps, yours: mine, systemMiB: system, systemName: name, mib: sum(\.mib, yours.mib) + system,
                     ramMiB: sum(\.ramMiB, yours.ramMiB) + system, compressedMiB: sum(\.compressedMiB, yours.compressedMiB))
    }

    /// The bar's outside part by what it is made of: the five largest rows by memory in RAM, the
    /// person's other processes among them (`pid` nil), largest first; Other, what is left of the
    /// part; the RAM the compressor occupies. A shared page counts in each process's RAM, so when the
    /// five and the compressor come to more than the part, the five are drawn scaled down together
    /// to fit, their hovers still giving their own figures, and Other is not drawn; the compressor
    /// keeps its size, cut to the part.
    package func zones(outsideMiB: Int64) -> (zones: [Zone], restMiB: Int64) {
        let (part, g) = (max(0, outsideMiB), Formatting.gib)
        let top = five
        let compressor = min(max(0, system.compressor?.occupiedMiB ?? 0), part)
        let (sum, room) = (top.reduce(0) { $0 + $1.mib }, part - compressor)
        var zones = top.map { z in
            Zone(name: z.name, mib: sum > room ? Int64(Double(z.mib) * Double(room) / Double(sum)) : z.mib, pid: z.pid,
                 hover: "\(z.name): \(g(z.mib)) in RAM" + (sum > room ? "\ndrawn scaled to fit the bar" : ""))
        }.filter { $0.mib > 0 }
        if sum < room {
            let parts = other(outsideMiB: outsideMiB)?.parts ?? ""
            zones.append(Zone(name: "Other", mib: room - sum, other: true,
                              hover: "Other: about \(g(room - sum)) in RAM: " + (parts.isEmpty ? "system and other users" : parts)))
        }
        if let c = system.compressor, compressor > 0 {
            zones.append(Zone(name: "compressed memory", mib: compressor, compressed: true,
                              hover: "compressed memory: about \(g(c.occupiedMiB)) of RAM, holding \(g(c.storedMiB))"
                                  + (compressor < c.occupiedMiB ? "\nnot all of it outside: drawn cut to the part" : "")))
        }
        return (zones, part - zones.reduce(0) { $0 + $1.mib })
    }

    /// A row's bar, an app's, the person's other processes' or Other's, against one scale for the
    /// whole list: the largest memory in RAM and compressed among them is the full width.
    package func twoTone(ramMiB: Int64, compressedMiB: Int64, outsideMiB: Int64) -> TwoTone {
        let other = other(outsideMiB: outsideMiB).map { [$0.ramMiB + $0.compressedMiB] } ?? []
        let scale = Double(max(1, (rows.map { $0.ramMiB + $0.compressedMiB } + [yours.ramMiB + yours.compressedMiB] + other).max() ?? 0))
        return TwoTone(ram: Double(max(0, ramMiB)) / scale, compressed: Double(max(0, compressedMiB)) / scale)
    }

    /// The compressor while the bar draws its zone, and whether its RAM is more than the outside
    /// part, so the zone is cut: the jobs' and Docker's footprints count the rest.
    private func compressor(outsideMiB: Int64) -> (c: SystemMemory.Compressor, cut: Bool)? {
        guard let c = system.compressor, c.occupiedMiB > 0, outsideMiB > 0 else { return nil }
        return (c, c.occupiedMiB > outsideMiB)
    }

    /// The legend item after outside's: "of it compressed 21.5 GiB, holding 48.6 GiB", or with
    /// more than outside, "compressed 21.5 GiB, holding 48.6 GiB, not all of it outside"; nil
    /// while the bar draws no compressor zone.
    package func compressedLegend(outsideMiB: Int64) -> String? {
        compressor(outsideMiB: outsideMiB).map { c, cut in
            (cut ? "" : "of it ") + "compressed \(Formatting.gib(c.occupiedMiB)), holding \(Formatting.gib(c.storedMiB))" + (cut ? ", not all of it outside" : "")
        }
    }

    /// The outside block's line: "Compressed memory, holding 48.6 GiB" and the RAM it occupies,
    /// worded as the legend item; nil while the bar draws no compressor zone.
    package func compressorLine(outsideMiB: Int64) -> (text: String, mib: Int64)? {
        compressor(outsideMiB: outsideMiB).map { c, cut in
            ("Compressed memory, holding \(Formatting.gib(c.storedMiB))" + (cut ? ", not all of it outside" : ""), c.occupiedMiB)
        }
    }

    /// "Swap: 20.1 GiB on disk, compressed memory that did not fit in RAM", under the bar's legend;
    /// nil when no swap is used.
    package var swapLine: String? {
        system.swapMiB.flatMap { $0 > 0 ? "Swap: \(Formatting.gib($0)) on disk, compressed memory that did not fit in RAM" : nil }
    }

    /// The closed line's figure: "39.3 GiB", and under the next job's shortfall (`next`'s)
    /// "39.3 GiB · 9.9 GiB short".
    package static func figure(outsideMiB: Int64, shortMiB: Int64?) -> String {
        Formatting.gib(outsideMiB) + (shortMiB.map { " · \(Formatting.gib($0)) short" } ?? "")
    }

    /// A row's thin bar, whose full width is the shortfall, filled by its memory in RAM: what
    /// quitting it surely frees.
    package func bar(_ row: Row, shortMiB: Int64) -> ShortBar {
        ShortBar(fill: min(1, Double(row.ramMiB) / Double(max(1, shortMiB))), enoughAlone: row.ramMiB >= shortMiB)
    }

    /// The rows that offer Quit, largest in RAM first, until their memory in RAM covers the
    /// shortfall: "Browser, Code Editor and Chat together: at least 9.3 GiB". Nil when no row offers Quit.
    package func covering(shortMiB: Int64) -> String? {
        var (names, sum) = ([String](), Int64(0))
        for row in rows.sorted(by: { ($0.ramMiB, $1.name) > ($1.ramMiB, $0.name) }) where row.quits && sum < shortMiB {
            names.append(row.name)
            sum += row.ramMiB
        }
        guard !names.isEmpty else { return nil }
        return Self.joined(names) + (names.count == 1 ? " alone" : " together") + ": at least \(Formatting.gib(sum))"
    }

    /// "A", "A and B", "A, B and C".
    static func joined(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// When the ticket `head` names needs more than `room_mib` (unclamped): "Next in line, lint,
    /// needs 11.9 GiB; 2.0 GiB is free: 9.9 GiB short." Keys and their difference only: it says
    /// nothing about when the job starts.
    package static func next(_ doc: StatusDocument) -> (text: String, shortMiB: Int64)? {
        guard let id = doc.head, let t = doc.tickets.first(where: { $0.id == id }), let room = doc.mem?.roomMiB, t.needMiB > room
        else { return nil }
        let free = room > 0 ? "\(Formatting.gib(room)) is free" : "nothing is free"
        let short = t.needMiB - room
        return ("Next in line, \(SafeText.display(LabelSplit(t.label).command)), needs \(Formatting.gib(t.needMiB)); \(free): \(Formatting.gib(short)) short.", short)
    }
}

/// The live process table, read with `sysctl` and `proc_pidinfo`; nothing is written or signalled.
/// Only the person's own processes are read further: another user's footprint is not readable.
package struct DarwinProcessTable: ProcessTable {
    package init() {}

    package func list() -> [ProcessEntry]? {
        // Room for 64 more than now; a table grown past that is read at the next scan, 5 s later.
        var (mib, size) = ([CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0], 0)
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        var procs = Array(repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 64)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0, size > 0 else { return nil }
        procs.removeLast(procs.count - size / MemoryLayout<kinfo_proc>.stride)
        let me = getuid()
        return procs.map { kp in
            let (pid, uid) = (kp.kp_proc.p_pid, kp.kp_eproc.e_ucred.cr_uid)
            var name = withUnsafeBytes(of: kp.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard uid == me else { return ProcessEntry(pid: pid, ppid: kp.kp_eproc.e_ppid, uid: uid, name: name, coalition: nil, footprint: 0) }
            // The kernel cuts the name at 16 bytes, so Docker's programs are told by their path.
            if name.count >= 15, (OutsideScan.dockerVMs + [OutsideScan.dockerBackend]).contains(where: { $0.hasPrefix(name) }) {
                name = Self.path(pid).map { URL(filePath: $0).lastPathComponent } ?? name
            }
            let (footprint, resident) = Self.usage(pid)
            return ProcessEntry(pid: pid, ppid: kp.kp_eproc.e_ppid, uid: uid, name: name, coalition: Self.coalition(pid), footprint: footprint,
                                resident: resident, compressed: Self.compressed(pid))
        }
    }

    private static let host = mach_host_self()

    /// `host_statistics64(HOST_VM_INFO64)`: the pages the compressor occupies
    /// (`compressor_page_count`, `vm_stat`'s "occupied by compressor") and those it holds
    /// (`total_uncompressed_pages_in_compressor`, "stored in compressor"), in the kernel's pages;
    /// `vm.swapusage`'s used bytes. Each is nil when its read fails.
    package func memory() -> SystemMemory {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let read = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(Self.host, HOST_VM_INFO64, $0, &count) }
        }
        var (swap, size) = (xsw_usage(), MemoryLayout<xsw_usage>.size)
        let swapRead = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        // `vm_kernel_page_size`, which Swift 6 cannot read directly; not the process's page size.
        var kernelPage = vm_size_t(0)
        let paged = host_page_size(Self.host, &kernelPage) == KERN_SUCCESS, page = Int64(kernelPage)
        return SystemMemory(
            compressor: read != KERN_SUCCESS || !paged ? nil : .init(occupiedMiB: OutsideList.mib(Int64(vm.compressor_page_count) * page),
                                                         storedMiB: OutsideList.mib(Int64(clamping: vm.total_uncompressed_pages_in_compressor) * page)),
            swapMiB: swapRead ? OutsideList.mib(Int64(clamping: swap.xsu_used)) : nil)
    }

    private static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// `PROC_PIDCOALITIONINFO` (20, not in the public headers): the resource coalition's id
    /// first, then the jetsam one and three reserved; any other answer is no coalition.
    private static func coalition(_ pid: pid_t) -> UInt64? {
        var ids = (UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
        let size = Int32(MemoryLayout.size(ofValue: ids))
        guard proc_pidinfo(pid, 20, 0, &ids, size) == size else { return nil }
        return ids.0
    }

    /// The footprint and the resident size, from one `proc_pid_rusage`; 0 when it cannot be read.
    private static func usage(_ pid: pid_t) -> (footprint: Int64, resident: Int64) {
        var info = rusage_info_v0()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) == 0 }
        }
        return ok ? (Int64(clamping: info.ri_phys_footprint), Int64(clamping: info.ri_resident_size)) : (0, 0)
    }

    /// `TASK_VM_INFO`'s `compressed`, through the task's name port, which the person's own
    /// processes give without root; 0 when it is refused or the read fails.
    private static func compressed(_ pid: pid_t) -> Int64 {
        var port = mach_port_name_t(MACH_PORT_NULL)
        guard task_name_for_pid(mach_task_self_, pid, &port) == KERN_SUCCESS else { return 0 }
        defer { mach_port_deallocate(mach_task_self_, port) }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(port, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return read == KERN_SUCCESS ? Int64(clamping: info.compressed) : 0
    }
}
