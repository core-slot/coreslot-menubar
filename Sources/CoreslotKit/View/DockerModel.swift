import Foundation

/// The popover's Docker block as text: what the VM takes of the Mac, the VM's own bar, a row per
/// container, and a note when there is no figure to show. An engine's strings go through
/// `SafeText`. Three figures stay apart: the VM's footprint on the Mac, its size, and what Docker
/// estimates is free inside it.
package struct DockerModel: Equatable, Sendable {
    package struct Row: Equatable, Sendable, Identifiable {
        package var id: String { fullID }
        let fullID: String
        package let name: String
        /// The image, and the Compose project when it has one.
        package let detail: String
        package let usage: String
    }

    /// A part of the VM's bar, whose whole is the VM's size: what its process holds on the Mac,
    /// the containers' and the VM's own, then what it may still take.
    package struct Part: Equatable, Sendable {
        package enum Kind: Equatable, Sendable { case containers, vm, mayTake }
        package let kind: Kind
        package let mib: Int64
        package let text: String
    }

    /// "On the Mac 5.5 GiB of a 12.0 GiB VM".
    package var onMac: String?
    /// Containers, the VM itself and what it may still take; the parts of size 0 but the
    /// containers' are left out. None without both the footprint and the VM's size.
    package var bar: [Part] = []
    /// Docker's own estimate, `free_est_mib`: "7.4 GiB free in the VM".
    package var freeInVM: String?
    package var rows: [Row] = []
    package var note: String?
    /// "+N more" under the rows past `shown`.
    package var more: String?
    package var warnings: [String] = []
    /// Each container's usage, and theirs together, for the bar's zones.
    private var sizes: [Zone] = [], sizesMiB: Int64 = 0

    /// The main bar's Docker part (`vmMiB`) in its largest containers, five at most, largest
    /// first, as the rows; the rest is the VM itself. None when the containers come to more than
    /// the part, which they do whenever they report more than the footprint.
    package func zones(vmMiB: Int64) -> (zones: [Zone], restMiB: Int64)? {
        Zone.five(sizes, of: vmMiB, whole: sizesMiB)
    }

    /// The most containers drawn, the biggest by usage first.
    package static let shown = 8

    /// Nothing was asked for, the coreslot does not know `--docker`, or Docker reading is `off`
    /// (turned off, or not for this machine): the block is not drawn.
    package var isEmpty: Bool { onMac == nil && bar.isEmpty && rows.isEmpty && note == nil && warnings.isEmpty }

    /// The block's one line, shown closed too: the figure, or the state's words when there is none.
    package var headline: String? { onMac ?? note }

    package init(_ reading: DockerReading?) {
        switch reading {
        case nil, .unsupported?: return
        case .problem(let p)?: note = Words.problem(p, command: "status --docker").state
        case .section(let s)?:
            warnings = s.warnings.map(SafeText.display)
            guard s.state == "ok" else {
                if s.state != "off" { note = Words.docker(state: s.state, reason: s.reason) }
                return
            }
            let g = Formatting.gib
            let footprint = s.vm.identified ? s.vm.footprintMiB : nil
            let containers = s.containers.reduce(0) { $0 + $1.usageMiB }
            (sizes, sizesMiB) = (s.containers.map { Zone(name: SafeText.display($0.name), mib: $0.usageMiB) }, containers)
            switch (footprint, s.vm.memMiB) {
            case (let f?, let mem?):
                onMac = "On the Mac \(g(f)) of a \(g(mem)) VM"
                // Containers reported over the footprint are drawn up to it, with no VM itself.
                let held = min(f, mem), used = min(containers, held)
                bar = [Part(kind: .containers, mib: used, text: "containers \(g(used))"),
                       Part(kind: .vm, mib: held - used, text: "the VM itself \(g(held - used))"),
                       Part(kind: .mayTake, mib: mem - held, text: "may still take \(g(mem - held))")]
                    .filter { $0.kind == .containers || $0.mib > 0 }
            case (let f?, nil): onMac = "On the Mac \(g(f))"
            case (nil, let mem?): onMac = "A \(g(mem)) VM; its process was not found on the Mac"
            case (nil, nil): break
            }
            freeInVM = s.freeEstMiB.map { "\(g($0)) free in the VM" }
            let biggest = s.containers.sorted { ($0.usageMiB, $1.name) > ($1.usageMiB, $0.name) }
            rows = biggest.prefix(Self.shown).map {
                Row(fullID: $0.id, name: SafeText.display($0.name),
                    detail: ([$0.image] + ($0.project.isEmpty ? [] : [$0.project])).map(SafeText.display).joined(separator: " · "),
                    usage: "\(Formatting.size($0.usageMiB)) of \(Formatting.size($0.limitMiB))")
            }
            if biggest.count > Self.shown { more = "+\(biggest.count - Self.shown) more" }
            if rows.isEmpty { note = "No containers running" }
        }
    }
}

extension Words {
    /// What a `docker.state` other than `ok` says, with its `reason` where it has one.
    package static func docker(state: String, reason: String) -> String {
        switch (state, reason) {
        case ("not_running", _): "No Docker Desktop VM on the Apple hypervisor is running. OrbStack and Colima are not read"
        case ("other_engine", _): "Another Docker engine is running: there is no Docker Desktop VM to show"
        case ("no_reading", "deadline"): "Docker did not answer in time"
        case ("no_reading", "parse"): "Docker's answer could not be read"
        case ("no_reading", let r): "Docker could not be read" + (r.isEmpty ? "" : " (\(SafeText.display(r)))")
        case (let s, _): "Docker state " + SafeText.display(s)
        }
    }
}
