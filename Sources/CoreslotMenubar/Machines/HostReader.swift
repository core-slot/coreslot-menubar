import CoreslotKit
import Foundation
import Observation

/// Another machine as the app knows it: its readings, when the next is due, and its action.
struct Machine {
    var state = HostState()
    /// When the next read is due; nil for at once.
    var due: Date?
    /// The action running there, and its words: "Cancelling on test-host…".
    var acting: (action: CoreslotAction, words: String)?
    /// How the last action ended when it did not end well, said under the lists for 10 s.
    var note: (text: String, until: Date)?
    /// Reads still owed after an action: at once, then 5 s later.
    var rereads = 0
    /// Its outside, from `ps` there, read every 60 s while its detail is shown, or why the last read
    /// gave none: never an old list over a failed read. Dropped when its detail closes.
    var outside: RemoteOutside?
    var outsideAt: Date?
}

/// Reads each host of Settings over `ssh` while the popover is open, at most every 30 s and one
/// read per host at a time, hosts in parallel; it keeps what it read in memory only. It runs the
/// actions on them too, one at a time per host.
@MainActor @Observable
final class HostReader {
    /// The hosts as typed in Settings, in their order.
    private(set) var hosts: [String] = []
    var machines: [String: Machine] = [:]
    @ObservationIgnored private let feed: Feed
    @ObservationIgnored private var reads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var outsideReads: [String: Task<Void, Never>] = [:]
    /// The machine whose detail is shown: only its outside is read, and another's is dropped.
    @ObservationIgnored var shown: String? {
        didSet { if let old = oldValue, old != shown { dropOutside(old) } }
    }
    /// Counts the open popover's seconds: `blocked` reads it, so a reading that turns 60 s old
    /// disables the actions it shows without waiting for another change.
    private var tick = 0

    init(feed: Feed) { self.feed = feed }

    private var now: Date { feed.clock() }

    /// A new list from Settings: a host no longer in it is forgotten, and a read of it in flight
    /// finishes into nothing.
    func set(hosts new: [String]) {
        hosts = new
        machines = machines.filter { new.contains($0.key) }
        for h in new where machines[h] == nil { machines[h] = Machine() }
    }

    /// Reads while `open`, each host when due; none once closed.
    func setOpen(_ open: Bool) {
        loop?.cancel()
        if !open { machines.keys.forEach(dropOutside) }
        loop = !open ? nil : Task { [weak self] in
            while !Task.isCancelled, let self {
                for h in hosts where machines[h].map({ $0.due.map { now >= $0 } ?? true }) == true { read(h) }
                if let h = shown, let m = machines[h], m.outsideAt.map({ now.timeIntervalSince($0) >= 60 }) ?? true { readOutside(h) }
                tick &+= 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Reads `host` now, unless a read of it is in flight.
    func read(_ host: String) {
        guard reads[host] == nil, machines[host] != nil else { return }
        let started = now
        machines[host]?.due = started.addingTimeInterval(30)
        let (runner, ssh) = (feed.runner, feed.ssh)
        reads[host] = Task {
            let status = await readStatus(via: .ssh(host: host, ssh: ssh), runner: runner)
            reads[host] = nil
            guard var m = machines[host] else { return } // a host removed meanwhile takes nothing
            m.state.take(status, host: host, at: now)
            m.rereads = max(0, m.rereads - 1)
            if m.rereads > 0 { m.due = now.addingTimeInterval(5) }
            machines[host] = m
        }
    }

    /// Reads `host`'s outside with `ps` there, once it has a document whose jobs it leaves out,
    /// unless a read is in flight. One more `ssh` a minute, for the one machine shown.
    func readOutside(_ host: String) {
        guard outsideReads[host] == nil, let doc = machines[host]?.state.document else { return }
        machines[host]?.outsideAt = now
        let (runner, ssh) = (feed.runner, feed.ssh)
        outsideReads[host] = Task {
            let read = await CoreslotKit.readOutside(host: host, ssh: ssh, runner: runner, holds: doc.holds, tickets: doc.tickets)
            // Dropped meanwhile (closed, another shown): its task was cancelled, and it lands nowhere,
            // even when a newer read of the same host is in flight.
            guard !Task.isCancelled else { return }
            outsideReads[host] = nil
            machines[host]?.outside = read
        }
    }

    /// Forgets `host`'s outside and any read of it in flight, so the next showing reads afresh.
    private func dropOutside(_ host: String) {
        outsideReads.removeValue(forKey: host)?.cancel()
        machines[host]?.outside = nil
        machines[host]?.outsideAt = nil
    }

    /// Runs `action` on `host`, the host captured at the click, only while no other action runs
    /// there, its last reading is at most 60 s old, and every id it carries is in that reading;
    /// then reads it at once and 5 s later. Nothing is retried. The gate is a convenience against
    /// a double click and old figures: it refuses nothing coreslot would not, and a terminal can
    /// run the same command; on that host coreslot checks what it needs. Not sent, it says why
    /// under the lists for 10 s: the gate is checked after the confirmation, which can take long.
    func act(_ action: CoreslotAction, on host: String) async {
        guard let m = machines[host] else { return Log.actions.say("\(action.argv[0]) on \(SafeText.display(host)): not sent, not in Settings") }
        let known = { (id: CoreslotID) in m.state.document.map { d in d.holds.contains { $0.id == id.description } || d.tickets.contains { $0.id == id.description } } == true }
        if let why = gate(host)?.why ?? (action.ids.allSatisfy(known) ? nil : "the job is no longer in its reading") {
            let text = Words.notSent(action, host: host, why: why)
            machines[host]?.note = (text, now.addingTimeInterval(10))
            return Log.actions.say(text)
        }
        machines[host]?.acting = (action, "\(action.word) on \(SafeText.display(host))…")
        let outcome = await perform(action, via: .ssh(host: host, ssh: feed.ssh), runner: feed.runner)
        guard machines[host] != nil else { return } // removed meanwhile: it ends into nothing
        let note = Words.remote(outcome, host: host, action: action)
        Log.actions.say("\(action.argv[0]) on \(SafeText.display(host)): \(note ?? "done")", failure: note != nil)
        machines[host]?.acting = nil
        machines[host]?.note = note.map { ($0, now.addingTimeInterval(10)) }
        machines[host]?.rereads = 2
        read(host)
    }

    /// Why actions on `host` are disabled now, or nil: one runs there, or no reading is under 60 s old.
    func blocked(_ host: String) -> String? { gate(host)?.shown }

    /// Why actions on `host` wait: as the detail shows it, and as an action not sent says it.
    private func gate(_ host: String) -> (shown: String, why: String)? {
        _ = tick
        guard let m = machines[host] else { return nil }
        if m.acting != nil { return ("waiting for \(SafeText.display(host))", "another action is running there") }
        guard let at = m.state.readAt, m.state.document != nil else { return ("not read yet", "it has not been read yet") }
        let age = now.timeIntervalSince(at), ago = Formatting.duration(age) + " ago"
        return age > 60 ? ("data from \(ago)", "its data is from \(ago)") : nil
    }

    #if DEBUG
    /// Every host read once, for a fixture shown once.
    func readAll() async {
        hosts.forEach(read)
        for t in reads.values { await t.value }
    }
    #endif
}
