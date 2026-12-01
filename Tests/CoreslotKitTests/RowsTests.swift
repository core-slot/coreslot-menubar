import Foundation
import Testing
@testable import CoreslotKit

/// The busy fixture, its holds and tickets changed by `holds` and `tickets` (keys merged, by index).
private func busy(holds: [Int: [String: Any]] = [:], tickets: [Int: [String: Any]] = [:], _ change: ((inout [String: Any]) -> Void)? = nil) throws -> StatusDocument {
    try StatusDocument.decode(Fixture.data("status-v2-busy.json") { raw in
        var h = raw["holds"] as! [[String: Any]], t = raw["tickets"] as! [[String: Any]]
        for (i, c) in holds { h[i].merge(c) { $1 } }
        for (i, c) in tickets { t[i].merge(c) { $1 } }
        (raw["holds"], raw["tickets"]) = (h, t)
        change?(&raw)
    })
}

/// The busy fixture's first hold, `check@web-app`, asked 8192, with `change` merged.
private func check(_ change: [String: Any] = [:]) throws -> StatusDocument.Hold { try busy(holds: [0: change]).holds[0] }

@Suite struct RowModelTests {
    // Mutation: split a `:` label as an `@` one (command first); `a:b` reads command a, red.
    // Mutation: split at the first `@`; `a@b@c` reads command a, red.
    @Test(arguments: [
        ("a@b", "a", "b"), ("a:b", "b", "a"), ("a", "a", nil), ("a@b:c", "a", "b:c"), ("a@b@c", "a@b", "c"),
        ("web@app", "web", "app"), ("api:test", "test", "api"), ("@b", "@b", nil), ("a:", "a:", nil), ("", "", nil),
    ] as [(String, String, String?)])
    func aLabelSplits(_ label: String, _ command: String, _ repo: String?) {
        let split = LabelSplit(label)
        #expect(split.command == command && split.repo == repo)
    }

    // Mutation: put "quiet" before "stopped"; the order differs, red. Mutation: show three; red.
    // Mutation: drop the `nextVictim` test; the first badge goes, red.
    @Test func badgesComeInTheRowsOrderTwoShownTheRestCounted() throws {
        let doc = try busy()
        let w = doc.watch
        #expect(Badges(doc.holds[0], watch: w).all.map(\.text) == ["next to stop", "stopped once"])
        #expect(Badges(doc.holds[1], watch: w).all.map(\.text) == ["quiet", "idle 30m"])
        #expect(Badges(doc.holds[2], watch: w).all.map(\.text) == ["do not stop", "started now"] && Badges(doc.holds[2], watch: w).more == nil)
        let every = Badges(try check(["stops": 2, "quiet": true, "no_stop": true, "forced": true, "no_cpu_s": 3900]), watch: w)
        #expect(every.all.map(\.text) == ["next to stop", "stopped twice", "quiet", "do not stop", "started now", "idle 1h 05m"])
        #expect(every.all.map(\.tone) == [.red, .purple, .mint, .gray, .blue, .gray])
        #expect(every.shown.map(\.text) == ["next to stop", "stopped twice"])
        #expect(every.more?.text == "+4" && every.more?.hover == "quiet\ndo not stop\nstarted now\nidle 1h 05m")
        #expect(every.all[1].hover == "a reserve set by hand ends with a stop")
        #expect(Badges(try check(["stops": 3]), watch: w).all[1].text == "stopped 3 times")
    }

    // Mutation: show "(set X)" whenever `target_mib` is present; the target equal to the need asked
    // shows it, red. Mutation: flag `used` at `footprint >= need`; the equal case is tinted, red.
    @Test func theFiguresLine() throws {
        let f = Figures(try check(), peakMiB: 4096)
        #expect(f.text == "used 3.1 GiB · peak 4.0 GiB · reserved 4.2 GiB (set 3.0)")
        #expect(f.reservedHover == "coreslot keeps more while it has too few readings of check, or while check's recent use needs it, and comes back to 3.0 GiB after\nasked 8.0 GiB")
        #expect(!f.usedOver && f.usedHover == nil)
        let back = Figures(try check(["target_mib": 8192, "need_mib": 8192]), peakMiB: nil)
        #expect(back.reserved == "reserved 8.0 GiB" && back.reservedHover == nil && back.peak == "peak 3.1 GiB")
        let plain = Figures(try check(["target_mib": NSNull(), "asked_mib": 4300, "trimmed": false]), peakMiB: 100)
        #expect(plain.reserved == "reserved 4.2 GiB" && plain.reservedHover == nil && plain.peak == "peak 3.1 GiB")
        let equal = Figures(try check(["footprint_mib": 4300]), peakMiB: nil)
        #expect(!equal.usedOver)
        let over = Figures(try check(["footprint_mib": 5528]), peakMiB: nil)
        #expect(over.usedOver && over.usedHover == "uses 1.2 GiB more than its reserve; the watchdog answers if memory runs short")
    }

    // Mutation: count down (`abs`) for a start ahead of the clock; "5s" instead of "0s", red.
    // Mutation: round the minutes up; 179 s reads "3m", red.
    @Test(arguments: [(42, "42s"), (59, "59s"), (60, "1m"), (179, "2m"), (180, "3m"), (3599, "59m"), (3600, "1h 00m"), (3900, "1h 05m"),
                      (36000 + 660, "10h 11m"), (-5, "0s")] as [(Int64, String)])
    func theTimer(_ seconds: Int64, _ want: String) {
        let start: Int64 = 1_794_600_000_000_000_000
        #expect(RunTimer.text(startNS: start, now: Date(timeIntervalSince1970: Double(start / 1_000_000_000 + seconds))) == want)
    }

    // Mutation: "runs" whatever the count; the two-job line reads "runs", red. Mutation: name the
    // label unescaped; U+202E is applied, red.
    @Test func theQuietLines() throws {
        let one = try busy()
        #expect(QuietLine.text(one.holds) == "While test runs, no new job starts")
        #expect(QuietLine.waiting(one.holds).map { [$0.chip, $0.right] } == ["Waits for test to end (quiet window)", "after test"])
        let two = try busy(holds: [0: ["quiet": true], 2: ["quiet": true, "label": "e2e\u{202E}x@web-app"]])
        #expect(QuietLine.text(two.holds) == "While check, test and e2e\\u{202E}x run, no new job starts")
        let none = try busy(holds: [1: ["quiet": false]])
        #expect(QuietLine.text(none.holds) == nil && QuietLine.waiting(none.holds) == nil)
        #expect(QuietLine.text(Array(two.holds.prefix(2))) == "While check and test run, no new job starts")
    }

    // Mutation: count every ticket (`tickets.count`); the dead one counts, red.
    @Test func theWaitingCount() throws {
        #expect(WaitingCount.of(try busy().tickets) == 3)
        #expect(WaitingCount.of(try busy(tickets: [0: ["state": "dead", "position": 0], 1: ["state": "stalled"]]).tickets) == 2)
    }
}

@Suite struct ReserveFieldTests {
    // Mutation: round the floor down; 3200 MiB gives 3072, below what the job uses, red.
    @Test func theFloorIsTheFootprintRoundedUpToTheStep() throws {
        let zero = ReserveField(try check(["footprint_mib": 0]))
        #expect(zero.floorMiB == 256 && zero.upperMiB == 8192 && zero.offered && zero.usesAll == nil)
        let f = ReserveField(try check(["footprint_mib": 3200]))
        #expect(f.floorMiB == 3328 && f.offered)
        #expect(f.clamp(1000) == (3328, "At least 3.25 GiB: check uses that now"))
        #expect(f.clamp(6144) == (6144, nil))
        #expect(f.clamp(9000) == (8192, "At most 8.0 GiB: what check asked for"))
        #expect(ReserveField(try check(["footprint_mib": 3328])).floorMiB == 3328)
    }

    // Mutation: offer the field at footprint >= asked (`floorMiB <= upperMiB`); red.
    @Test func aJobUsingAllItAskedForIsNotOffered() throws {
        for footprint in [8192, 8000, 9000] {
            let f = ReserveField(try check(["footprint_mib": footprint]))
            #expect(!f.offered && f.usesAll == "check uses all it asked for", "\(footprint)")
        }
    }

    // Mutation: step up to the next multiple without the upper limit; 7936 steps to 8192, red.
    @Test func theLastStepLandsOnANeedOffTheStep() throws {
        let f = ReserveField(try check(["asked_mib": 8000, "footprint_mib": 1000]))
        #expect(f.upperMiB == 8000 && f.step(7936, up: true) == 8000 && f.step(8000, up: false) == 7936)
        #expect(f.step(1024, up: false) == 1024 && f.step(1100, up: true) == 1280 && f.step(1280, up: true) == 1536)
        #expect(f.clamp(8001) == (8000, "At most 7.8 GiB: what check asked for"))
    }

    // Mutation: drop the `need_mib > 0` test; the hold outside the budget is offered, red.
    // Mutation: drop the label test; the hold shown from its name is offered, red.
    // Mutation: drop the container test; red.
    @Test(arguments: [["need_mib": 0], ["label": ""], ["container": true]] as [[String: any Sendable]])
    func notOffered(_ change: [String: any Sendable]) throws {
        let f = ReserveField(try check(change as [String: Any]))
        #expect(!f.offered && f.usesAll == nil)
    }

    @Test func theFieldsOtherWords() {
        #expect(ReserveField.pending(6144) == "→ 6.0 GiB" && ReserveField.notTakenYet == "sent, not taken yet")
        #expect(ReserveField.tooOld(host: nil) == "coreslot on this Mac is too old to set a reserve: update it")
        #expect(ReserveField.tooOld(host: "test-host") == "coreslot on test-host is too old to set a reserve: update it")
    }

    // Mutation: print one decimal always; 3.25 reads 3.3, red.
    @Test(arguments: [(Int64(8192), "8.0 GiB"), (3328, "3.25 GiB"), (3840, "3.75 GiB"), (3584, "3.5 GiB"), (8000, "7.8 GiB"),
                      (256, "0.25 GiB"), (0, "0.0 GiB"), (3174, "3.1 GiB")] as [(Int64, String)])
    func gib(_ mib: Int64, _ want: String) {
        #expect(Formatting.gib(mib) == want)
    }
}

@Suite struct StartNowTests {
    // Mutation: drop the level test; the yellow and the empty level ask nothing, red. Mutation: compare
    // with `>=`; the ticket that fits exactly asks, red.
    @Test func theAlertShowsOnlyWhenItDoesNotFitOrMemoryIsNotGreen() throws {
        let doc = try busy()
        let t = doc.tickets[0]
        let level = { (l: String) in try busy { raw in var w = raw["watch"] as! [String: Any]; w["level"] = l; raw["watch"] = w }.watch }
        #expect(!StartNowAlert.needed(t, mem: doc.mem, watch: doc.watch))
        #expect(!StartNowAlert.needed(try busy(tickets: [0: ["need_mib": 4690]]).tickets[0], mem: doc.mem, watch: doc.watch))
        #expect(StartNowAlert.needed(try busy(tickets: [0: ["need_mib": 4691]]).tickets[0], mem: doc.mem, watch: doc.watch))
        #expect(StartNowAlert.needed(t, mem: doc.mem, watch: try level("yellow")))
        #expect(StartNowAlert.needed(t, mem: doc.mem, watch: try level("")))
        #expect(StartNowAlert.needed(t, mem: nil, watch: doc.watch))
    }

    // Mutation: drop the quiet sentence; red.
    @Test func theAlertsWords() throws {
        let doc = try busy()
        let a = StartNowAlert.alert(doc.tickets[0], mem: doc.mem, holds: doc.holds)
        #expect(a.title == "Start lint now?" && a.confirm == "Start now")
        #expect(a.message == "It needs 3.0 GiB and 4.6 GiB is free. It starts whatever the room, reserves its full need, and other jobs "
            + "wait until memory frees; the watchdog may stop it like any job. A quiet window of test is open: this job starts beside it.")
        #expect(!StartNowAlert.alert(doc.tickets[0], mem: doc.mem, holds: []).message.contains("quiet"))
    }
}
