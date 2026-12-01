import CoreslotKit
import Foundation
import Testing
@testable import CoreslotMenubar

@MainActor @Suite struct QueueTests {
    // Mutation: name the row above the gap (`ids[gap - 1]`); 2 dropped into gap 1 goes before 0, red.
    // Mutation: drop the "already there" test; a drop into its own gaps sends a move, red.
    // Mutation: skip the reorder while a move runs; the row jumps back before the reading, red.
    @Test func aDropBetweenRowsGoesBeforeTheRowBelow() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        let ids = store.live!.waiting.map(\.id)
        #expect(Store.place(gap: 0, moving: 2, in: ids).map(argv) == ["--first"])
        #expect(Store.place(gap: 3, moving: 0, in: ids).map(argv) == ["--last"])
        #expect(Store.place(gap: 1, moving: 1, in: ids) == nil && Store.place(gap: 2, moving: 1, in: ids) == nil)
        await store.move(store.live!.waiting[2].ticket, to: Store.place(gap: 1, moving: 2, in: ids)!)
        #expect(fake.calls == [["move", ids[2], "--before", ids[1]]])
        // The row stays where it was dropped until the reading after the call.
        #expect(store.live!.waiting.map(\.id) == [ids[0], ids[2], ids[1]] && store.live!.waiting[1].state == "Moving…")
        #expect(store.live!.waiting.map(\.position) == [1, 2, 3])
        await store.readOnce()
        #expect(store.live!.waiting.map(\.id) == ids && store.live!.waiting.allSatisfy { $0.state == nil })
    }

    // Mutation: offer "Move to front" on the head; row 0's menu gains it, red.
    @Test func theMenuMovesOnlyWhereThereIsRoom() async {
        let store = FakeCoreslot().store()
        await store.readOnce()
        #expect(store.live!.waiting.map(\.menu) == [
            [.moveDown, .moveBack, .startNow, .quiet(false), .noStop(false), .cancel],
            [.moveFront, .moveUp, .moveDown, .moveBack, .startNow, .quiet(false), .noStop(true), .cancel],
            [.moveFront, .moveUp, .startNow, .quiet(true), .noStop(false), .cancel],
        ])
    }

    // Mutation: clear "Starting…" when `start` exits 0; the row loses it before any reading, red.
    // Mutation: keep it while the request goes unanswered; the unanswered words never show, red.
    // Mutation: ask whenever starting; `store.ask` records an issue, red.
    @Test func aStartReadsStartingUntilTheTicketLeavesOrGoesUnanswered() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        let lint = store.live!.waiting[0]
        await store.startNow(lint.ticket)
        #expect(fake.calls == [["start", lint.id]] && store.live!.waiting[0].state == "Starting…")
        await store.readOnce()
        #expect(store.live!.waiting[0].state == "Starting…" && store.live!.waiting[0].note == nil)
        fake.edit { $0["start_requests"] = [["ticket": lint.id, "age_s": 11.0, "unanswered": true]] }
        await store.readOnce()
        #expect(store.live!.waiting[0].state == nil)
        #expect(store.live!.waiting[0].note == "lint's run does not answer: it is stopped, stalled, or an older coreslot")
        let web = store.live!.waiting[2]
        await store.startNow(web.ticket)
        #expect(store.live!.waiting[2].state == "Starting…")
        fake.edit { raw in raw["tickets"] = Array((raw["tickets"] as! [[String: Any]]).prefix(2)) }
        await store.readOnce()
        #expect(store.starting.isEmpty)
    }

    // Mutation: never ask; the yellow start runs without its alert, red.
    @Test func itAsksWhenMemoryIsNotGreenAndAStartDeclinedRunsNothing() async {
        let fake = FakeCoreslot()
        fake.edit { raw in var w = raw["watch"] as! [String: Any]; w["level"] = "yellow"; raw["watch"] = w }
        let store = fake.store()
        var asked: [String] = []
        store.ask = { title, message, _ in asked.append(title + " " + message); return false }
        await store.readOnce()
        await store.startNow(store.live!.waiting[0].ticket)
        #expect(asked.count == 1 && asked[0].contains("A quiet window of test is open"))
        #expect(fake.calls.isEmpty && store.starting.isEmpty)
    }

    // Mutation: let the telemetry's reason win over a quiet hold; the first reading shows the
    // reasons, not the quiet chip, red. Mutation: show an unknown code unescaped; red.
    @Test func whileAQuietJobRunsEveryTicketWaitsForIt() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        let rows = store.live!.waiting
        #expect(rows.allSatisfy { $0.chip?.text == "Waits for test to end (quiet window)" && $0.chip?.tone == .mint && $0.trailing == "after test" })
        #expect(rows[2].note == "when it starts, the others wait" && rows[2].marks.map(\.text) == ["quiet"])
        #expect(store.live!.quietLine == "While test runs, no new job starts")
        let unknown = WaitingRow.chip(.init(reason: "new\u{202E}code"), needMiB: 1024, realMemory: false, ageS: 0, quiet: nil)
        #expect(unknown?.text == #"new\u{202E}code"# && unknown?.tone == nil)
        let short = WaitingRow.chip(.init(reason: "room_short", roomMiB: 2048), needMiB: 3072, realMemory: false, ageS: 0, quiet: nil)
        #expect(short?.text == "Needs 3 GiB, 2 GiB free" && short?.tone == .orange)
    }

    private func argv(_ p: Place) -> [String] { Array(CoreslotAction.move(CoreslotID(String(repeating: "0", count: 20) + "-0000000000-000000")!, p).argv.dropFirst(2)) }
}
