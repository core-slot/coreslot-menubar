import CoreslotKit
import SwiftUI

/// The watchdog's line under the memory bar, and its switch "Allowed to stop".
struct WatchLine: Equatable {
    let title: String
    let text: String
    /// On is `enforce`: `watch.mode` as `status` gives it, never the mode last asked for; nil from
    /// a coreslot without `coreslot watch`.
    let enforcing: Bool?
    /// A switch was asked for and no reading has followed yet.
    let switching: Bool
    /// The machine it is of; nil for this Mac.
    var host: String?
    /// Another action runs on that machine, or its reading is old: the switch waits.
    var blocked = false
}

/// A `coreslot watch` asked for, until the reading after it.
struct WatchAsk: Equatable {
    let enforce: Bool
    var sent = false
}

extension Store {
    func watchLine(_ doc: StatusDocument, _ remote: Remote? = nil) -> WatchLine {
        let w = doc.watch
        let victim = doc.holds.first { !w.nextVictim.isEmpty && $0.name == w.nextVictim }
        let named = victim.map { SafeText.display(LabelSplit($0.label).command) + " (\(Formatting.gib($0.needMiB)))" }
        let (title, text): (String, String)
        if w.mode == "observe" {
            let now = ["red", "floor"].contains(w.level) ? victim.map { " It would stop \(SafeText.display(LabelSplit($0.label).command)) now." } ?? "" : ""
            let source = w.modeSource == "config" ? " (set in config.toml)"
                : w.modeSource == "override" ? " (switched by hand\(w.modeUntilNS > 0 ? " until " + Date(timeIntervalSince1970: Double(w.modeUntilNS) / 1e9).formatted(date: .omitted, time: .shortened) : ""))" : ""
            (title, text) = ("Watching only.", "It logs what it would stop and stops nothing." + now + source)
        } else if w.protecting {
            (title, text) = ("Protecting.", named.map { "Next to stop if memory runs out: \($0)." } ?? "It stops a job if memory runs out.")
        } else if w.reason.hasPrefix("a round can stop no running command") {
            (title, text) = ("Not protecting:", "nothing to stop — every job is marked do-not-stop or too old")
        } else {
            let words = [
                "no coreslot job is running": "No job runs now.",
                "no run has sampled the machine in the last 6 s": "No job has read memory in the last 6 s.",
                "the last sample is a gap (the machine slept, or a reading is missing)": "The last reading is a gap: the Mac slept, or a reading is missing.",
            ]
            (title, text) = words[w.reason].map { ("Protecting when needed.", $0) } ?? ("Not protecting:", SafeText.display(w.reason))
        }
        let switching = remote.map { if case .watch = $0.machine.acting?.action { true } else { false } } ?? (watchAsked != nil)
        return WatchLine(title: title, text: text, enforcing: w.mode.map { $0 == "enforce" }, switching: switching,
                         host: remote?.host, blocked: remote?.blocked != nil)
    }

    /// `coreslot watch enforce|observe`. Asked first when turning it off, and when turning it on
    /// at red with a job to stop; `beforeAsking` closes the popover for the alert. The switch is
    /// disabled until the reading after the call; a failure is said under the lists.
    func setWatch(enforce: Bool, host: String? = nil, beforeAsking: () -> Void = {}) async {
        guard let doc = document(on: host), host != nil || watchAsked == nil else { return }
        let victim = doc.holds.first { !doc.watch.nextVictim.isEmpty && $0.name == doc.watch.nextVictim }
        let question: (String, String, String)? = if !enforce {
            ("Stop protecting \(host.map(SafeText.display) ?? "the Mac")?", "coreslot keeps watching and logs what it would stop, but stops nothing, so memory may run out.", "Watch only")
        } else if ["red", "floor"].contains(doc.watch.level), let victim {
            ("Allow stopping now\(AlertText.on(host))?", "Memory is very tight: \(SafeText.display(LabelSplit(victim.label).command)) may be stopped at the watchdog's next round.", "Allow")
        } else {
            nil
        }
        if let (title, message, confirm) = question {
            beforeAsking()
            guard ask(title, message, confirm) else { return }
        }
        if let host { return await hostReader.act(.watch(enforce: enforce), on: host) }
        watchAsked = WatchAsk(enforce: enforce)
        await act(.watch(enforce: enforce)) { _ in watchAsked?.sent = true }
    }
}

struct WatchLineView: View {
    let line: WatchLine
    let store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(Text(line.title).bold()) \(line.text)").font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let on = line.enforcing {
                if line.switching { ProgressView().controlSize(.mini) }
                Toggle("Allowed to stop", isOn: Binding(get: { on }, set: { new in
                    Task { await store.setWatch(enforce: new, host: line.host) { dismiss() } }
                }))
                .toggleStyle(.switch).controlSize(.mini).font(.caption).disabled(line.switching || line.blocked).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}
