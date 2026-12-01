import CoreslotKit
import Foundation
import Testing
@testable import CoreslotMenubar

/// A made-up process table: no real process is read.
private struct Table: ProcessTable {
    let entries: [ProcessEntry]
    func list() -> [ProcessEntry]? { entries }
}

/// A made-up app that counts the calls it gets and quits nothing.
@MainActor private final class App: RunningApp {
    nonisolated let processIdentifier: pid_t = 500
    nonisolated let localizedName: String? = "Code Editor"
    nonisolated let bundleIdentifier: String? = nil
    nonisolated let isRegular = true
    nonisolated let isTerminated = false
    nonisolated(unsafe) var terminated = 0

    nonisolated func terminate() -> Bool { terminated += 1; return true }
    nonisolated func forceTerminate() -> Bool { false }
}

@MainActor @Suite struct OutsideQuitTests {
    // The editor's group gains a hold's process between the scan and the answer.
    // Mutation: skip the job check at the answer (`ask(...)` alone); terminate() is called, red.
    @Test func aJobStartedBeforeTheAnswerKeepsTheAppRunning() async throws {
        let (fake, app) = (FakeCoreslot(), App())
        let me = getuid()
        let table = Table(entries: [
            ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 600 << 20),
            ProcessEntry(pid: 501, ppid: 500, uid: me, name: "zsh", coalition: 5, footprint: 10 << 20),
        ])
        let store = fake.store(table: table, apps: { [app] })
        await store.readOnce()
        store.scanOutside()
        let row = try #require(store.outside?.rows.first)
        #expect(row.quits)
        fake.edit("holds", 0, ["pid": 501])
        await store.readOnce()
        store.ask = { _, _, _ in true }
        store.askToQuit(row)
        #expect(app.terminated == 0)
        #expect(store.failure?.text == "Code Editor now runs a coreslot job: it was not quit.")
        // The job gone again, the next answer quits it. Mutation: refuse at every answer; red.
        fake.edit("holds", 0, ["pid": 41001])
        await store.readOnce()
        store.askToQuit(row)
        #expect(app.terminated == 1)
    }

    // Mutation: scan only while the list is open (no `scanWhileOpen` in `setVisible`); no zone, red.
    // Mutation: keep the loop once the popover closes; red.
    @Test func theOpenPopoverScansAndTheBarShowsZones() async throws {
        let (fake, app, me) = (FakeCoreslot(), App(), getuid())
        let store = fake.store(table: Table(entries: [ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 610 << 20)]), apps: { [app] })
        await store.readOnce()
        store.setVisible(.popover, true)
        for _ in 0..<100 where store.outside == nil { await Task.yield() }
        guard case .live(let live) = store.popover.body else { Issue.record("no live body"); return }
        let parts = live.memory.segments.filter { [.zone(docker: false, index: 0), .outside].contains($0.kind) }
        #expect(parts.map(\.kind) == [.zone(docker: false, index: 0), .outside] && parts[0].hover == "Code Editor: about 0.6 GiB")
        #expect(abs(parts.map(\.fraction).reduce(0, +) - Double(live.memory.outsideMiB) / 49152) < 1e-12)
        store.setVisible(.popover, false)
        #expect(store.outsideLoop == nil)
    }
}
