import CoreslotKit
import Foundation
import Observation

/// Another machine as the app knows it: its readings, and when the next is due.
struct Machine {
    var state = HostState()
    /// When the next read is due; nil for at once.
    var due: Date?
}

/// Reads each host of Settings over `ssh` while the popover is open, at most every 30 s and one
/// read per host at a time, hosts in parallel; it keeps what it read in memory only.
@MainActor @Observable
final class HostReader {
    /// The hosts as typed in Settings, in their order.
    private(set) var hosts: [String] = []
    var machines: [String: Machine] = [:]
    @ObservationIgnored private let feed: Feed
    @ObservationIgnored private var reads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?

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
        loop = !open ? nil : Task { [weak self] in
            while !Task.isCancelled, let self {
                for h in hosts where machines[h].map({ $0.due.map { now >= $0 } ?? true }) == true { read(h) }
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
            machines[host]?.state.take(status, host: host, at: now) // a host removed meanwhile takes nothing
        }
    }

    #if DEBUG
    /// Every host read once, for a fixture shown once.
    func readAll() async {
        hosts.forEach(read)
        for t in reads.values { await t.value }
    }
    #endif
}
