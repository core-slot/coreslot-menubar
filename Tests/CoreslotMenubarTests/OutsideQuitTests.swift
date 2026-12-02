import CoreslotKit
import Foundation
import Synchronization
import Testing
@testable import CoreslotMenubar

/// A made-up process table: no real process is read.
private struct Table: ProcessTable {
    let entries: [ProcessEntry]
    var reads: Reads?
    func list() -> [ProcessEntry]? { reads?.see(); return entries }
}

/// Whether each read of the table and of the apps ran on the main thread.
private final class Reads: Sendable {
    let onMain = Mutex<[Bool]>([])
    func see() { onMain.withLock { $0.append(Thread.isMainThread) } }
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
        await store.scanOutside()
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
    // Mutation: keep the loop once the popover closes; red. Mutation: keep the list then; red.
    // Mutation: read the table and the apps on the main actor (`Self.scan` for `offMain`); red.
    // Mutation: Other in the hue of its place among the zones (index 1); red.
    // Mutation: no text for a part without a zone (drop `named`); red.
    @Test func theOpenPopoverScansAndTheBarShowsZones() async throws {
        let (fake, app, me, reads) = (FakeCoreslot(), App(), getuid(), Reads())
        let table = Table(entries: [ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 610 << 20, resident: 610 << 20)], reads: reads)
        let store = fake.store(table: table, apps: { reads.see(); return [app] })
        await store.readOnce()
        store.setVisible(.popover, true)
        for _ in 0..<400 where store.outside == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(reads.onMain.withLock { $0 } == [false, false])
        guard case .live(let live) = store.popover.body else { Issue.record("no live body"); return }
        let kinds: [MemoryModel.Kind] = [.zone(docker: false, index: 0), .zone(docker: false, index: Palette.otherIndex), .outside]
        let parts = live.memory.segments.filter { kinds.contains($0.kind) }
        #expect(parts.map(\.kind) == kinds && parts[0].hover == "Code Editor: 0.6 GiB in RAM" && parts[1].hover?.hasPrefix("Other: about ") == true)
        #expect(abs(parts.map(\.fraction).reduce(0, +) - Double(live.memory.outsideMiB) / 49152) < 1e-12)
        #expect(live.memory.ofMachine == "of 48 GiB RAM in use")
        // A part with no zone says its legend item's words under the pointer.
        let room = try #require(live.memory.segments.first { $0.kind == .room }?.hover)
        #expect(room == live.memory.legend.first { $0.kind == .room }?.text && room.hasPrefix("free for new commands"))
        store.setVisible(.popover, false)
        #expect(store.outsideLoop == nil && store.outside == nil)
    }
}
