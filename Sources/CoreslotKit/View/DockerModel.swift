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

    /// A part of the VM's bar, whose whole is the VM's size.
    package struct Part: Equatable, Sendable {
        package enum Kind: Equatable, Sendable { case containers, notReserved }
        package let kind: Kind
        package let mib: Int64
        package let text: String
    }

    /// "On the Mac 5.5 GiB of a 12.0 GiB VM".
    package var onMac: String?
    /// What the footprint holds, from the same reading: "of which containers about 0.3 GiB; the VM
    /// itself about 1.9 GiB: …"; nil without a footprint.
    package var split: String?
    /// "may still take 6.5 GiB more of the Mac"; nil when the VM has touched all of its size.
    package var grow: String?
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
    /// first, as the rows; the rest is the VM itself. None where `split` has no line (the
    /// containers report more than the footprint) or the containers come to more than the part.
    package func zones(vmMiB: Int64) -> (zones: [Zone], restMiB: Int64)? {
        split == nil ? nil : Zone.five(sizes, of: vmMiB, whole: sizesMiB)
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
            // None when the containers report more than the footprint: the line would contradict itself.
            split = footprint.flatMap { f in
                containers > f ? nil
                    : "of which containers about \(g(containers)); the VM itself about \(g(f - containers)): Linux's file cache and memory not yet given back to the Mac"
            }
            (sizes, sizesMiB) = (s.containers.map { Zone(name: SafeText.display($0.name), mib: $0.usageMiB) }, containers)
            switch (footprint, s.vm.memMiB) {
            case (let f?, let mem?):
                onMac = "On the Mac \(g(f)) of a \(g(mem)) VM"
                if mem > f { grow = "may still take \(g(mem - f)) more of the Mac" }
            case (let f?, nil): onMac = "On the Mac \(g(f))"
            case (nil, let mem?): onMac = "A \(g(mem)) VM; its process was not found on the Mac"
            case (nil, nil): break
            }
            if let mem = s.vm.memMiB {
                let used = min(containers, mem)
                bar = [Part(kind: .containers, mib: used, text: "containers \(g(used))"),
                       Part(kind: .notReserved, mib: mem - used, text: "not reserved \(g(mem - used))")]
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
