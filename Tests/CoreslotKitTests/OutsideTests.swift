import Foundation
import Testing
@testable import CoreslotKit

/// A made-up process table: nothing here reads or touches a real process.
private struct Table: ProcessTable {
    let entries: [ProcessEntry]?
    func list() -> [ProcessEntry]? { entries }
}

/// A made-up app that counts the calls it gets and quits nothing.
private final class App: RunningApp {
    let processIdentifier: pid_t
    let localizedName: String?
    let bundleIdentifier: String?
    let isRegular: Bool
    var isTerminated = false
    var terminated = 0, forced = 0

    init(_ pid: pid_t, _ name: String, bundle: String? = nil, regular: Bool = true) {
        (processIdentifier, localizedName, bundleIdentifier, isRegular) = (pid, name, bundle, regular)
    }

    func terminate() -> Bool { terminated += 1; return true }
    func forceTerminate() -> Bool { forced += 1; return true }
}

private let mine: UInt32 = 501

private func p(_ pid: Int32, _ ppid: Int32, _ coalition: UInt64?, _ mib: Int64, _ name: String = "proc", uid: UInt32 = mine) -> ProcessEntry {
    ProcessEntry(pid: pid, ppid: ppid, uid: uid, name: name, coalition: coalition, footprint: mib << 20)
}

/// The busy fixture: holds at pids 41001–41003, waiting tickets at 41010–41012.
private func busy(_ change: ((inout [String: Any]) -> Void)? = nil) throws -> StatusDocument {
    try StatusDocument.decode(Fixture.data("status-v2-busy.json", change))
}

private func scan(_ entries: [ProcessEntry], _ apps: [App], doc: StatusDocument? = nil, vm: Bool = false, me: Int32 = 9999) throws -> OutsideList {
    let d = try doc ?? busy()
    return try #require(OutsideScan(table: Table(entries: entries), apps: { apps }, uid: mine, me: me)
        .scan(holds: d.holds, tickets: d.tickets, dockerVMPresent: vm))
}

private func dockerApp() -> App { App(600, "Docker Desktop", bundle: "com.docker.docker", regular: false) }
private let dockerProcesses = [
    p(600, 1, 6, 200, "Docker Desktop"), p(610, 600, 6, 300, "com.docker.backend"),
    p(620, 610, 6, 5000, "com.apple.Virtualization.VirtualMachine"),
]

@Suite struct OutsideScanTests {
    // The inner app is the outer one's child; both have a helper; the list gives them in reverse.
    // Mutation: key every app by its parent-pid tree, never by coalition; two rows, red.
    @Test func aCoalitionOfTwoAppsIsOneRowNamedAfterTheOutermost() throws {
        let apps = [App(200, "Helper App"), App(100, "Code Editor"), App(300, "Chat")]
        let list = try scan([
            p(100, 1, 7, 1000), p(101, 100, 7, 500), p(200, 100, 7, 300), p(201, 200, 7, 200),
            p(300, 1, 8, 400), p(400, 1, 9, 50, "node"),
        ], apps)
        #expect(list.rows.map(\.name) == ["Code Editor", "Chat"])
        #expect(list.rows.map(\.also) == [["Helper App"], []])
        #expect(list.rows.map(\.mib) == [2000, 400])
        #expect(list.yours == .init(name: "Your other processes", mib: 50))
    }

    // A window app's shell runs a waiting ticket's `coreslot run` (41010); no hold's process is in it.
    // Mutation: look for the holds' processes only; Quit is offered, red.
    // Mutation: keep the jobs' trees in the row; 330, red.
    @Test func anAppRunningAWaitingTicketGetsNoQuit() throws {
        let list = try scan([p(500, 1, 5, 300), p(501, 500, 5, 10, "zsh"), p(41010, 501, 5, 20, "coreslot")], [App(500, "Shell Window")])
        let row = try #require(list.rows.first)
        #expect(row.runsJobs && !row.quits && row.mib == 310)
    }

    // Where a coalition cannot be read, the app's tree is its row; a hold's tree in it is left out.
    // Mutation: count no tree when the coalition is unread; 0, red.
    @Test func anUnreadCoalitionFallsBackToTheTree() throws {
        let list = try scan([
            p(100, 1, nil, 700), p(101, 100, 3, 100), p(41001, 101, 3, 3000), p(41004, 41001, 3, 900), p(102, 1, 3, 40, "other"),
        ], [App(100, "Old App")])
        #expect(list.rows.map(\.mib) == [800] && list.rows[0].runsJobs && !list.rows[0].quits)
        #expect(list.yours.mib == 40)
    }

    // Docker Desktop is a row whatever its activation policy, less the VM while the bar draws it.
    // Mutation: leave the VM in Docker's row while the bar draws it; past outside, red.
    // Mutation: count the remainder from the apps' rows only; red.
    @Test func rowsAndTheRemainderAddUpToOutside() throws {
        let entries = dockerProcesses + [
            p(100, 1, 7, 1000), p(400, 1, 9, 100, "node"), p(401, 1, 9, 200, "node"), p(402, 1, 10, 50, "python3"),
            p(403, 1, 11, 30, "a"), p(404, 1, 12, 20, "b"), p(405, 1, 13, 10, "c"), p(406, 1, 14, 5, "d"),
            p(700, 1, nil, 999, "root-thing", uid: 0),
        ]
        let apps = [dockerApp(), App(100, "Code Editor"), App(800, "Menu Thing", regular: false)]
        let list = try scan(entries, apps, vm: true)
        #expect(list.rows.map(\.name) == ["Code Editor", "Docker Desktop"] && list.rows.map(\.mib) == [1000, 500])
        #expect(list.rows[1].isDocker && list.rows[1].quits)
        #expect(list.yoursTop == [.init(name: "node", mib: 300), .init(name: "python3", mib: 50), .init(name: "a", mib: 30),
                                  .init(name: "b", mib: 20), .init(name: "c", mib: 10)])
        let outside: Int64 = 4000
        #expect(list.rows.reduce(0) { $0 + $1.mib } + list.yours.mib + list.remainder(outsideMiB: outside) == outside)
        #expect(list.remainder(outsideMiB: 1000) == 0)
        // Without Docker's part on the bar, the VM is in the row.
        #expect(try scan(entries, apps).rows.first { $0.isDocker }?.mib == 5500)
    }

    // Mutation: an empty list when the table cannot be listed; red.
    @Test func noTableNoList() throws {
        let d = try busy()
        #expect(OutsideScan(table: Table(entries: nil), apps: { [] }, uid: mine, me: 1).scan(holds: d.holds, tickets: d.tickets, dockerVMPresent: false) == nil)
    }
}

@Suite struct OutsideShortfallTests {
    private func short(_ need: Int64, room: Int64) throws -> StatusDocument {
        try busy { raw in
            var m = raw["mem"] as! [String: Any]
            m["room_mib"] = room
            raw["mem"] = m
            raw["tickets"] = (raw["tickets"] as! [[String: Any]]).map { t in
                var t = t
                if t["label"] as? String == "lint@web-app" { t["need_mib"] = need }
                return t
            }
        }
    }

    // Mutation: clamp `room_mib` at 0; 13.2 GiB short becomes 11.9, red.
    @Test func theNextJobsShortfall() throws {
        #expect(OutsideList.next(try short(12186, room: 2048))?.text == "Next in line, lint, needs 11.9 GiB; 2.0 GiB is free: 9.9 GiB short.")
        #expect(OutsideList.next(try short(12186, room: -1331))?.shortMiB == 13517)
        #expect(OutsideList.next(try short(12186, room: -1331))?.text == "Next in line, lint, needs 11.9 GiB; nothing is free: 13.2 GiB short.")
        #expect(OutsideList.next(try short(2048, room: 2048)) == nil)
        #expect(OutsideList.header(outsideMiB: 14746) == "Outside coreslot 14.4 GiB")
    }

    // Mutation: total over every row, those without Quit too; the shell window is named, red.
    // Mutation: fill the bar by the shortfall over the size; red.
    @Test func theBarsAndTheCoveringTotal() throws {
        let list = try scan([
            p(100, 1, 7, 6000), p(200, 1, 8, 2000), p(300, 1, 9, 1500), p(500, 1, 5, 9000), p(41010, 500, 5, 20), p(600, 1, 6, 100),
        ], [App(100, "Browser"), App(200, "Code Editor"), App(300, "Chat"), App(500, "Shell Window"), App(600, "Notes")])
        #expect(list.rows.map(\.name) == ["Shell Window", "Browser", "Code Editor", "Chat", "Notes"])
        #expect(list.covering(shortMiB: 9000) == "Browser, Code Editor and Chat together: about 9.3 GiB")
        #expect(list.covering(shortMiB: 7000) == "Browser and Code Editor together: about 7.8 GiB")
        #expect(list.covering(shortMiB: 5000) == "Browser alone: about 5.9 GiB")
        #expect(list.bar(list.rows[1], shortMiB: 12000) == .init(fill: 0.5, enoughAlone: false))
        #expect(list.bar(list.rows[1], shortMiB: 6000) == .init(fill: 1, enoughAlone: true))
    }
}
