import CoreslotKit
import Foundation
import Testing
@testable import CoreslotMenubar

private var settings: [String: Any] { ["level": "light", "level_source": "override", "share_mib": 12288, "reserve_extra_mib": 4096, "reserve_source": "config"] }

@MainActor @Suite struct MemoryLevelTests {
    // A coreslot without `coreslot memory` gives no `settings`: no control, and nothing is sent.
    // Mutation: drop the `settings` guard of `setMemory`; the call is sent, red.
    @Test func settingsAbsentHidesControl() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.memoryLevel == nil)
        await store.setMemory(.light)
        await store.setReserve(mib: 1024)
        #expect(fake.calls.isEmpty && store.memoryAsked == nil)
    }

    // Mutation: show the level asked for while the call settles; it reads light before any
    // reading says so, red. Mutation: clear `memoryAsked` when the call ends; the control is
    // enabled before the reading, red.
    @Test func levelFromReadingNotAsk() async {
        let fake = FakeCoreslot()
        fake.edit { $0["settings"] = settings.merging(["level": "max", "share_mib": 0]) { $1 } }
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.memoryLevel == MemoryLevelLine(level: .max, reserveExtraMiB: 4096, keptText: "Max keeps 4 GiB free, plus the 1 GiB margin",
                                                          switching: false, maxGiB: 48))
        await store.setMemory(.light)
        #expect(fake.calls == [["memory", "light"]])
        #expect(store.live!.memoryLevel?.level == .max && store.live!.memoryLevel?.switching == true)
        fake.edit { $0["settings"] = settings }
        await store.readOnce()
        #expect(store.live!.memoryLevel?.level == .light && store.live!.memoryLevel?.switching == false)
        #expect(store.live!.memoryLevel?.keptText == "Light keeps 12 GiB free, plus 4 GiB and the 1 GiB margin")
        await store.setReserve(mib: 0)
        #expect(fake.calls.last == ["memory", "--reserve", "0M"])
    }

    // Mutation: drop `blocked` from the line (always false); red.
    @Test func remoteBlockedDisables() async throws {
        let rig = try Rig()
        try rig.edit { $0["settings"] = settings }
        let store = rig.store()
        await store.hostReader.readAll()
        let doc = try #require(store.document(on: "test-host"))
        rig.mode("slow")
        let first = Task { await store.hostReader.act(.cancel(CoreslotID(doc.tickets[0].id)!), on: "test-host") }
        await waitFor("the cancel in flight") { store.hostReader.machines["test-host"]?.acting != nil }
        guard case .live(let live) = store.popover(host: "test-host").body else { Issue.record("no detail"); return }
        #expect(live.memoryLevel?.blocked == true && live.memoryLevel?.host == "test-host")
        await store.setMemory(.max, host: "test-host")
        await first.value
        #expect(rig.coreslotCalls == ["cancel \(doc.tickets[0].id)"])
    }

    // Mutation: run it through `perform` and drop the outcome; nothing is said, red.
    @Test func memoryActionFailureIsSaid() async {
        let fake = FakeCoreslot()
        fake.edit { $0["settings"] = settings }
        fake.answer("memory", 75, stderr: "coreslot: memory: the state directory cannot be written\n")
        let store = fake.store()
        await store.readOnce()
        await store.setMemory(.medium)
        #expect(store.live!.failure == "coreslot: memory: the state directory cannot be written")
    }
}
