import CoreslotKit
import Foundation
import Testing
@testable import CoreslotMenubar

/// A 48 GiB machine whose outside uses `outside` MiB, the reserve at `pct`.
private func mem(_ pct: Int, outside: Int = 29491) -> [String: Any] {
    ["reserved_mib": 0, "free_mib": 0, "machine_mib": 49152, "reserve_mib": 49152 * pct / 100, "reserve_pct": pct,
     "headroom_mib": 49152 - outside, "room_mib": 0, "outside_mib": outside, "outside_pct": outside * 100 / 49152]
}

@MainActor @Suite struct ReserveTests {
    // Mutation: show the reserve's figure at 0 too; the line reads "0.0 GiB · 0 %", red. Mutation:
    // show it from a coreslot without `reserve_pct` (`Optional(… ?? 0)`); the older reading has a line, red.
    @Test func thePopoversLine() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.reserve == nil)
        fake.edit { $0["mem"] = mem(0) }
        await store.readOnce()
        #expect(store.live!.reserve == "none")
        fake.edit { $0["mem"] = mem(20) }
        await store.readOnce()
        #expect(store.live!.reserve == "9.6 GiB · 20 %")
    }

    // 29491 of 49152 MiB outside is 59.99 %: 19661 MiB, 40 %, is left. Mutation: take what is left
    // as 100 − the outside's rounded-down percent; 41 % is said, red. Mutation: warn at the limit
    // too (`>=`); 40 % warns, red.
    @Test(arguments: [
        (20, "Right now everything outside coreslot uses **60 %** (28.8 GiB), so about **40 %** is actually available to coreslot.",
         " A reserve above 40 % means nothing starts on this Mac until that use drops.", false),
        (40, "Right now everything outside coreslot uses **60 %** (28.8 GiB), so about **40 %** is actually available to coreslot.",
         " A reserve above 40 % means nothing starts on this Mac until that use drops.", false),
        (55, "Right now everything outside coreslot uses **60 %** (28.8 GiB), so about **40 %** is actually available to coreslot.",
         " At 55 % nothing new starts on this Mac until that use drops.", true),
    ])
    func theHintFromTheReading(_ pct: Int, _ facts: String, _ limit: String, _ over: Bool) throws {
        let read = try JSONDecoder().decode(StatusDocument.Mem.self, from: JSONSerialization.data(withJSONObject: mem(20)))
        #expect(Reserve.hint(read, pct: pct) == Reserve.Hint(facts: facts, limit: limit, over: over))
        #expect(Reserve.hint(nil, pct: pct) == nil)
    }

    // Rounded down, as coreslot keeps it: 1 % of 128050 MiB is 1280 MiB. Mutation: round up
    // (`(m * p + 99) / 100`); 1281 MiB reads 1.3 GiB, red.
    @Test func theValueBesideTheSlider() {
        #expect(Reserve.value(20, machineMiB: 49152) == "20 % · 9.6 GiB")
        #expect(Reserve.value(1, machineMiB: 128050) == "1 % · 1.25 GiB")
        #expect(Reserve.value(0, machineMiB: 49152) == "0 %")
        #expect(Reserve.value(30, machineMiB: nil) == "30 %")
    }

    // The slider's figure is the reading's, kept while a reading has no `mem`. Mutation: clear it
    // on a reading without `mem`; the slider goes away, red. Mutation: report a refusal as done;
    // the second call returns true, red.
    @Test func theWriteAndTheReadingAfterIt() async {
        let fake = FakeCoreslot()
        fake.edit { $0["mem"] = mem(0) }
        let store = fake.store()
        await store.readOnce()
        #expect(store.reservePct == 0)
        #expect(await store.setReservePercent(25))
        #expect(fake.calls == [["memory", "25%"]] && store.reservePct == 0)
        fake.edit { $0["mem"] = NSNull() }
        await store.readOnce()
        #expect(store.reservePct == 0)
        fake.edit { $0["mem"] = mem(25) }
        await store.readOnce()
        #expect(store.reservePct == 25)
        fake.answer("memory", 64, stderr: "coreslot: usage")
        #expect(await !store.setReservePercent(30))
        #expect(store.live!.failure != nil)
    }
}
