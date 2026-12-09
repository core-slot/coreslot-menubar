import Foundation
import Testing
@testable import CoreslotKit

private func document(_ name: String, _ change: ((inout [String: Any]) -> Void)? = nil) throws -> StatusDocument {
    try StatusDocument.decode(Fixture.data(name, change))
}

private func mem(_ raw: inout [String: Any], _ key: String, _ value: Any) {
    var m = raw["mem"] as! [String: Any]
    m[key] = value
    raw["mem"] = m
}

@Suite struct IconStateTests {
    @Test(arguments: [
        ("status-idle.json", IconState.idle), ("status-stopped.json", .idle),
        ("status-queue.json", .waiting(fill: 0)), ("status-no-typical.json", .waiting(fill: 0)),
        ("status-cancelled.json", .running(fill: 0)), ("status-dead.json", .running(fill: 0)),
        ("status-0.7.0.json", .waiting(fill: 0)),
    ])
    func perFixture(_ name: String, _ want: IconState) throws {
        #expect(IconState(.document(try document(name), [])) == want)
    }

    // Mutation: show a reading of notices alone as idle, like a document with nothing in it; red.
    @Test func perNoticeAndProblem() throws {
        let old = try document("status-0.7.0.json")
        #expect(IconState(.document(old, [.tooOld])) == .waiting(fill: 0))
        let queue = try document("status-queue.json")
        for n: Notice in [.degraded("x"), .formatNotUnderstood(""), .configError("x")] {
            #expect(IconState(.document(queue, [n])) == .waiting(fill: 0), "\(n)")
        }
        #expect(IconState(.notices([.schema(2)])) == .unavailable && IconState(.notices([.tooOld])) == .unavailable)
        for p: Problem in [.notFound, .stateUnreadable, .failed(exitCode: 70), .malformed, .timedOut] {
            #expect(IconState(.problem(p)) == .unavailable, "\(p)")
        }
    }

    // Mutation: round the fill down; 12000 of 16384 is 2.9 quarters and shows 2, red.
    @Test func pressureAndTheFill() throws {
        for level in ["yellow", "red", "floor"] {
            let doc = try document("status-queue.json") { raw in
                var w = raw["watch"] as! [String: Any]
                w["level"] = level
                raw["watch"] = w
            }
            #expect(IconState(.document(doc, [])) == .pressure, "\(level)")
        }
        let full = try document("status-cancelled.json") { mem(&$0, "reserved_mib", 12000) }
        #expect(IconState(.document(full, [])) == .running(fill: 3))
        let over = try document("status-cancelled.json") { mem(&$0, "reserved_mib", 40000) }
        #expect(IconState(.document(over, [])) == .running(fill: 4))
    }
}

@Suite struct MemoryBarTests {
    private static func sum(_ s: some Sequence<MemoryBar.Segment>) -> Int64 { s.reduce(0) { $0 + $1.mib } }

    // Mutation: leave the reserve out of the segments; no bar adds up to the machine, red.
    @Test(arguments: Fixture.statusNames.filter { $0 != "status-0.7.0.json" })
    func aBarAddsUpToTheMachine(_ name: String) throws {
        let doc = try document(name) { raw in
            var holds = raw["holds"] as! [[String: Any]]
            for i in holds.indices { holds[i]["footprint_mib"] = 700 * (i + 1) }
            raw["holds"] = holds
        }
        let bar = try #require(MemoryBar(doc))
        let m = try #require(doc.mem)
        #expect(Self.sum(bar.segments) == m.machineMiB && Self.sum(bar.byJob) == m.machineMiB)
        #expect(bar.segments.suffix(2).map(\.kind) == [.reserve, .room] && bar.segments.first { $0.kind == .reserve }?.mib == m.reserveMiB!)
        #expect(bar.segments.first { $0.kind == .room }?.mib == m.roomMiB)
        #expect(bar.shortfallMiB == nil)
        let held = doc.holds.reduce(0) { $0 + $1.footprintMiB }
        #expect(bar.segments.first == MemoryBar.Segment(kind: .outside, mib: m.machineMiB! - m.headroomMiB! - held))
    }

    // The busy fixture: outside 23 778 MiB, footprints 3174 + 1200 + 5000, reserved 3118.
    // Mutation: leave Docker uncut (`max(0, $0)`); 40 000 MiB of it runs past the machine and
    // outside goes below 0, red.
    // Mutation: leave Docker inside outside (outside `left`); the bar runs past the machine, red.
    @Test(arguments: [nil, 5632, 40000] as [Int64?])
    func theBusyBarWithAndWithoutDockerAddsUpToTheMachine(_ docker: Int64?) throws {
        let doc = try document("status-v2-busy.json")
        let bar = try #require(MemoryBar(doc, dockerMiB: docker))
        #expect(Self.sum(bar.segments) == 49152 && Self.sum(bar.byJob) == 49152)
        #expect(bar.segments.allSatisfy { $0.mib >= 0 })
        let shown = docker.map { min($0, 23778) }
        #expect(bar.segments == [.init(kind: .outside, mib: 23778 - (shown ?? 0))] + (shown.map { [.init(kind: .docker, mib: $0)] } ?? [])
            + [.init(kind: .used, mib: 9374), .init(kind: .reserved, mib: 3118), .init(kind: .reserve, mib: 8192), .init(kind: .room, mib: 4690)])
    }

    // Mutation: interleave each hold's use and reserve (solid, hatch, solid, hatch); the in-use
    // boundary splits, red.
    @Test func theByJobSplitKeepsOneInUseBoundary() throws {
        let bar = try #require(MemoryBar(try document("status-v2-busy.json"), dockerMiB: 5632))
        #expect(bar.byJob.map(\.kind) == [.outside, .docker, .holdUsed(0), .holdUsed(1), .holdUsed(2),
                                          .holdReserved(0), .holdReserved(1), .holdReserved(2), .reserve, .room])
        #expect(bar.byJob.map(\.mib) == [18146, 5632, 3174, 1200, 5000, 1126, 848, 1144, 8192, 4690])
        // In use ends where coreslot's use ends, in both bars.
        let inUse = { (s: [MemoryBar.Segment]) in s.prefix { if case .holdReserved = $0.kind { false } else { $0.kind != .reserved } } }
        #expect(Self.sum(inUse(bar.byJob)) == 49152 - 16000 && Self.sum(inUse(bar.segments)) == 49152 - 16000)
    }

    // Free memory 1808 MiB beside the reserve, against 3118 reserved: 1310 short.
    // Mutation: cut from the left (the first hold's part first); [0, 664, 1144], red.
    // Mutation: leave the parts uncut; the bar runs past the machine, red.
    @Test func aShortfallCutsTheHatchesFromTheRight() throws {
        let doc = try document("status-v2-busy.json") { mem(&$0, "headroom_mib", 10000); mem(&$0, "room_mib", -1310) }
        let bar = try #require(MemoryBar(doc))
        #expect(Self.sum(bar.byJob) == 49152)
        #expect(bar.byJob.filter { if case .holdReserved = $0.kind { true } else { false } }.map(\.mib) == [1126, 682, 0])
        #expect(bar.segments.first { $0.kind == .reserved }?.mib == 1808)
        #expect(bar.shortfall == "Jobs hold 1.3 GiB more than is free")
    }

    // What the holds reserve may fall short of what the document says is reserved: the rest is
    // drawn in coreslot's colour, so the split bar still adds up.
    // Mutation: drop the remainder segment; the split bar falls short of the machine, red.
    @Test func whatNoHoldAccountsForStaysReserved() throws {
        let doc = try document("status-v2-busy.json") { mem(&$0, "room_mib", 3690) }
        let bar = try #require(MemoryBar(doc))
        #expect(Self.sum(bar.byJob) == 49152)
        #expect(bar.byJob.first { $0.kind == .reserved }?.mib == 1000)
    }

    // Mutation: leave the footprints uncut; the outside segment goes negative, red.
    @Test func footprintsAboveMemoryInUseAreCutToIt() throws {
        let doc = try document("status-queue.json") { raw in
            var holds = raw["holds"] as! [[String: Any]]
            for i in holds.indices { holds[i]["footprint_mib"] = 10000 }
            raw["holds"] = holds
        }
        let bar = try #require(MemoryBar(doc))
        let m = try #require(doc.mem)
        #expect(Self.sum(bar.segments) == m.machineMiB)
        #expect(bar.segments.first { $0.kind == .outside }?.mib == 0)
        #expect(bar.byJob.map(\.mib).dropFirst().prefix(2) == [10000, m.machineMiB! - m.headroomMiB! - 10000])
    }

    // Under a shortfall the reserved part is cut to what free memory has beside the reserve.
    // Mutation: draw the reserved figure unclipped; 2000, red.
    @Test func theReservedPartIsCutToWhatIsFree() throws {
        let doc = try document("status-queue.json") {
            mem(&$0, "headroom_mib", 500); mem(&$0, "reserve_mib", 1024); mem(&$0, "room_mib", -2524)
        }
        let bar = try #require(MemoryBar(doc))
        #expect(bar.segments.first { $0.kind == .reserved }?.mib == 0 && bar.shortfallMiB == 2524)
    }

    @Test func noBarWithoutMem() throws {
        #expect(MemoryBar(try document("status-0.7.0.json")) == nil)
        #expect(MemoryBar(try document("status-queue.json") { $0["mem"] = NSNull() }) == nil)
    }

    // Mutation: decode `mem.room_mib` unclamped; `headroom − reserve − Int64.min` traps, red (crash).
    @Test func aRoomOfInt64MinCannotTrap() throws {
        let bar = try #require(MemoryBar(try document("status-queue.json") { mem(&$0, "room_mib", Int64.min) }))
        #expect(bar.shortfallMiB == 1 << 40)
    }

    // Mutation: clip the shortfall to 0 (`room < 0 ? 0 : nil`); red.
    @Test func aNegativeRoomKeepsTheWidthAndSaysTheShortfall() throws {
        let doc = try document("status-queue.json") { mem(&$0, "room_mib", -3000) }
        let bar = try #require(MemoryBar(doc))
        let m = try #require(doc.mem)
        #expect(Self.sum(bar.segments) == m.machineMiB)
        #expect(bar.shortfallMiB == 3000)
        #expect(bar.segments.first { $0.kind == .room }?.mib == 0)
        #expect(bar.segments.first { $0.kind == .reserved }?.mib == m.headroomMiB! - m.reserveMiB!)
    }

    // coreslot's use and its reserve beyond use are two items, the reserved one while its part is
    // drawn; one case throughout. Mutation: one coreslot item for both; red. Mutation: key the
    // reserved item on its figure, not on the part drawn; red. Mutation: show the used item while
    // only the reserved part is drawn; red. Mutation: keep the reserve's
    // item, which the popover adds; red. Mutation: a capitalised item; red.
    @Test func theLegend() throws {
        let doc = try document("status-v2-busy.json")
        #expect(try #require(MemoryBar(doc, dockerMiB: 5632)).legend().map(\.text) == [
            "outside 17.7 GiB", "Docker 5.5 GiB", "coreslot used 9.2 GiB", "coreslot reserved 3.0 GiB", "free for coreslot 4.6 GiB",
        ])
        let short = try #require(MemoryBar(try document("status-v2-busy.json") { mem(&$0, "headroom_mib", 8192); mem(&$0, "room_mib", -1000) }))
        #expect(short.legend().map(\.kind) == [.outside, .coreslot, .room])
        let reserving = try #require(MemoryBar(try document("status-idle.json") { mem(&$0, "room_mib", 1000) }))
        #expect(reserving.legend().map(\.kind) == [.outside, .reserved, .room])
        let idle = try #require(MemoryBar(try document("status-idle.json")))
        #expect(!idle.legend().contains { $0.kind == .coreslot || $0.kind == .docker })
    }

    // Mutation: drop the container note, or say "reserved more" at 0; red.
    @Test func theListUnderTheSplitBar() throws {
        #expect(MemoryBar.jobRows(try document("status-v2-busy.json").holds).map(\.text) == [
            "3.1 GiB used · 1.1 GiB reserved more", "1.2 GiB used · 0.8 GiB reserved more", "4.9 GiB used · 1.1 GiB reserved more",
        ])
        let rows = MemoryBar.jobRows(try document("status-v2-docker.json") { raw in
            var holds = raw["holds"] as! [[String: Any]]
            holds[1]["need_mib"] = 900
            raw["holds"] = holds
        }.holds)
        #expect(rows.map(\.note) == ["container: its memory is in Docker", nil])
        #expect(rows.map(\.text) == ["0.3 GiB used · 1.7 GiB reserved more", "0.9 GiB used"])
    }

    // Mutation: take the footprint whatever the state, or when the VM is not identified; red.
    @Test func dockerIsDrawnOnlyFromAnOkReadingThatFoundTheVM() throws {
        let ok = interpretDocker(RunResult(exitCode: 0, stdout: try Fixture.data("docker-ok.json")))
        #expect(MemoryBar.docker(ok) == 16494)
        let lost = interpretDocker(RunResult(exitCode: 0, stdout: try Fixture.data("docker-ok.json") { raw in
            var d = raw["docker"] as! [String: Any]
            d["vm"] = ["mem_mib": 16009, "identified": false, "footprint_mib": 16494]
            raw["docker"] = d
        }))
        #expect(MemoryBar.docker(lost) == nil)
        let other = interpretDocker(RunResult(exitCode: 0, stdout: try Fixture.data("docker-ok.json") { raw in
            var d = raw["docker"] as! [String: Any]
            d["state"] = "no_reading"
            raw["docker"] = d
        }))
        #expect(MemoryBar.docker(other) == nil && MemoryBar.docker(nil) == nil)
    }
}

@Suite struct WordsTests {
    // Mutation: leave out the headroom, or give `free_mib` or the unclamped headroom as it; red.
    // Mutation: the old "free for new commands"; red.
    @Test func theFreeMemoryAndWhatItIsTakenFrom() throws {
        let doc = try document("status-queue.json") { raw in
            mem(&raw, "free_mib", 0)
            mem(&raw, "headroom_mib", 15_616)
            mem(&raw, "machine_mib", 49_152)
        }
        #expect(Words.free(try #require(doc.mem)) == "0 MiB free for coreslot of 15.3 GiB available")
        let below = try document("status-queue.json") { mem(&$0, "free_mib", 0); mem(&$0, "headroom_mib", -300) }
        #expect(Words.free(try #require(below.mem)) == "0 MiB free for coreslot of 0 MiB available")
        let older = try document("status-queue.json") { mem(&$0, "headroom_mib", NSNull()) }
        #expect(Words.free(try #require(older.mem)) == "\(Formatting.size(older.mem!.freeMiB)) free for coreslot")
    }

    // The idle fixture has no hold; the queue fixture has two.
    // Mutation: say "Learning" for green whenever `learning` > 0; the idle machine after a run, red.
    // Mutation: say "No recent reading" for an empty level whatever the holds; the idle case, red.
    // Mutation: say "Stopping commands" for every red; the red that is not protecting, red.
    // Mutation: put the reason or an unknown code in without SafeText; the U+202E arrives, red.
    @Test(arguments: [
        ("status-idle.json", "", 0, true, "", "Idle"),
        ("status-queue.json", "", 0, true, "", "No recent reading"),
        ("status-idle.json", "unknown", 0, true, "", "Memory reading failed"),
        ("status-idle.json", "green", 1, false, "no coreslot job is running", "Memory normal"),
        ("status-queue.json", "green", 1, true, "", "Learning"),
        ("status-queue.json", "green", 0, true, "", "Memory normal"),
        ("status-queue.json", "yellow", 2, true, "", "Memory tight"),
        ("status-queue.json", "red", 0, true, "", "Stopping commands"),
        ("status-queue.json", "red", 0, false, "", "Memory very tight"),
        ("status-queue.json", "red", 0, false, "cooling\u{202E}", "Memory very tight · not stopping: cooling\\u{202E}"),
        ("status-queue.json", "floor", 0, true, "", "Memory critically low"),
        ("status-queue.json", "violet\u{202E}", 0, true, "", "Memory level violet\\u{202E}"),
    ] as [(String, String, Int, Bool, String, String)])
    func theLevel(_ name: String, _ level: String, _ learning: Int, _ protecting: Bool, _ reason: String, _ want: String) throws {
        let doc = try document(name) {
            $0["watch"] = ($0["watch"] as! [String: Any])
                .merging(["level": level, "learning": learning, "protecting": protecting, "reason": reason]) { $1 }
        }
        #expect(Words.level(doc) == want)
    }

    // Mutation: put `degraded.reason` in the sentence without SafeText; the U+202E arrives, red.
    // Mutation: leave the format error out of its sentence; red.
    // Mutation: say "newer than this app" for every other schema; schema 0, red.
    @Test func theNotices() throws {
        #expect(Words.notice(.tooOld).header == "Update coreslot to 0.8.0 or later")
        #expect(Words.notice(.degraded("lock\u{202E}txt")).header == "coreslot is degraded: lock\\u{202E}txt")
        #expect(Words.notice(.configError("bad\nline")).header == "coreslot's configuration has a problem: bad\\u{000A}line")
        let format = "This coreslot does not understand the state directory's format: update or repair coreslot"
        #expect(Words.notice(.formatNotUnderstood("")).header == format)
        #expect(Words.notice(.formatNotUnderstood("FORMAT: 3\n")).header == format + " (FORMAT: 3\\u{000A})")
        #expect(Words.notice(.schema(2)).header == "This coreslot's status document is newer than this app")
        #expect(Words.notice(.schema(0)).header == "This coreslot's status document has a schema this app does not know")
    }

    // Mutation: drop "on the machine" for a container request; red.
    @Test(arguments: [
        (EventLine.Waiting(reason: "room_short", roomMiB: 400), false, "Needs 1.5 GiB, 400 MiB free"),
        (.init(reason: "room_short", roomMiB: 400), true, "Needs 1.5 GiB, 400 MiB free on the machine"),
        (.init(reason: "room_short"), false, "Needs 1.5 GiB, more than is free"),
        (.init(reason: "behind_head"), false, "Fits, but behind the first in line"),
        (.init(reason: "behind_head", noPass: "too_long"), false, "Fits, but runs longer than the first in line waits"),
        (.init(reason: "behind_head", noPass: "no_typical"), false, "Fits, but behind the first in line"),
        (.init(reason: "behind_ticket", ahead: "t"), false, "Waits its turn"),
        (.init(reason: "section_busy"), false, "Waiting for the queue"),
        (.init(reason: "watch_level"), false, "Memory is tight"),
        (.init(reason: "watch_spacing"), false, "Starting one at a time after memory pressure"),
        (.init(reason: "restart_stale"), false, "Restarting after a memory stop"),
        (.init(reason: "restart_margin"), false, "Restarting after a memory stop"),
        (.init(reason: "quiet"), false, "Waits for a quiet window to end"),
        (.init(reason: "idle_growing"), false, "Memory outside coreslot is growing; starts within 5 min"),
    ] as [(EventLine.Waiting, Bool, String)])
    func theReasons(_ w: EventLine.Waiting, _ realMemory: Bool, _ want: String) {
        #expect(Words.reason(w, needMiB: 1536, realMemory: realMemory, ageS: 5) == want)
    }

    // Mutation: say the age from 0 s on; the 5 s case gains "· 5 s ago", red.
    @Test func anUnknownReasonAndTheAge() {
        #expect(Words.reason(.init(reason: "new_code"), needMiB: 1, realMemory: false, ageS: 0) == nil)
        #expect(Words.reason(.init(reason: "behind_ticket"), needMiB: 1, realMemory: false, ageS: 20)
            == "Waits its turn · 20 s ago")
        #expect(Words.reason(.init(reason: "behind_ticket"), needMiB: 1, realMemory: false, ageS: 5) == "Waits its turn")
    }

    // Mutation: drop the `restart_` row of `Words.reasons`; a restart's reason has no name, red. Reasons may
    // share a tone, as the legend names each (`eachReasonsTone`).
    @Test func theReasonsHaveNamesForTheLegend() {
        let codes = ["room_short", "behind_head", "behind_ticket", "section_busy", "watch_level", "watch_spacing", "restart_calm", "quiet", "idle_growing"]
        #expect(Set(codes.compactMap(Words.reasonName)).count == codes.count)
        #expect(Words.reasonName("restart_margin") == Words.reasonName("restart_calm") && Words.reasonName("new_code") == nil)
    }

    // Each reason's tone, as its chip and its band on the timeline share it. Mutation: map `quiet` to
    // `.gray`; red. Mutation: give `idle_growing` `.orange`; red. The reasons the app does not show
    // (the yield, Docker's VM wait) have no row: an older coreslot's code reads as unknown.
    @Test func eachReasonsTone() {
        let tones = Dictionary(uniqueKeysWithValues: Words.reasons.map { ($0.key, $0.tone) })
        #expect(tones == ["room_short": .orange, "behind_head": .cyan, "behind_ticket": .cyan, "section_busy": .gray, "watch_level": .red,
                          "watch_spacing": .red, "restart_": .brown, "quiet": .mint, "idle_growing": .green])
        for cut in ["yielding", "vm_room_short", "docker_no_reading"] { #expect(Words.reasonName(cut) == nil, "\(cut)") }
    }

    // Mutation: test `processChecked` before `container`; a container hold that was not checked, red.
    @Test func theQuietLine() {
        #expect(Words.quietLine(container: true, processChecked: false) == "Container work: stop the container")
        #expect(Words.quietLine(container: false, processChecked: false) == "This process could not be checked")
        #expect(Words.quietLine(container: false, processChecked: true) == "Stop it where it was started")
    }
}

@Suite struct ProblemWordsTests {
    // Mutation: give a failed `status` the state-unreadable words; exit 70 no longer says its
    // status, and the two states read the same, red.
    // Mutation: drop the brew command from the not-found fix, red.
    @Test func eachProblemIsOneStateWithItsFix() {
        let all: [Problem] = [.notFound, .stateUnreadable, .failed(exitCode: 70), .malformed, .timedOut]
        let states = all.map { Words.problem($0).state }
        #expect(Set(states).count == all.count)
        #expect(Words.problem(.stateUnreadable).state == "coreslot cannot read its state")
        #expect(Words.problem(.stateUnreadable).fix.contains("coreslot doctor"))
        #expect(Words.problem(.failed(exitCode: 70)).state == "coreslot status failed with exit status 70")
        #expect(Words.problem(.notFound).fix.contains("0.8.0"))
        #expect(Words.problem(.notFound).fix.contains("brew install core-slot/tap/coreslot"))
    }

    // Mutation: drop the negative case; -24 reads "failed with exit status -24", red.
    @Test func aStartFailureIsNotAnExitStatus() {
        #expect(Words.problem(.failed(exitCode: -EMFILE)) == ("coreslot status could not be run (system error 24)", "The next reading tries again."))
    }
}

@Suite struct FormattingTests {
    // Mutation: floor the minutes; 2 h 4 min 59 s reads "2 h 4 min", red.
    // Mutation: convert with `Int64(seconds.rounded())`, without `Clamp.seconds`; NaN traps, red (crash).
    @Test(arguments: [
        (0, "0 s"), (59.4, "59 s"), (61, "1 min"), (7500, "2 h 5 min"), (7499, "2 h 5 min"), (7200, "2 h"),
        (-3, "0 s"), (.nan, "0 s"), (1e10, "2777777 h 47 min"), (.infinity, "305419896 h 36 min"),
    ] as [(Double, String)])
    func aDuration(_ s: Double, _ want: String) {
        #expect(Formatting.duration(s) == want)
    }

    // Mutation: print whole GiB with ".0" ("1.0 GiB"), which coreslot does not; red.
    @Test(arguments: [(Int64(1023), "1023 MiB"), (1024, "1 GiB"), (1536, "1.5 GiB"), (1100, "1.1 GiB")] as [(Int64, String)])
    func aSize(_ mib: Int64, _ want: String) {
        #expect(Formatting.size(mib) == want)
    }

    // Mutation: read a 0 as "≈ 0 s" for the first ticket; red.
    // Mutation: say "finishes in " before every `left_s`, as the timeline did; red.
    @Test func theForecasts() {
        #expect(Formatting.firstTicketWait(61) == "starts in ≈ 1 min")
        #expect(Formatting.firstTicketWait(0) == "next")
        #expect(Formatting.firstTicketWait(nil) == "no estimate")
        #expect(Formatting.timeLeft(59) == "finishes in ≈ 59 s")
        #expect(Formatting.timeLeft(0) == "past its usual time")
        #expect(Formatting.timeLeft(nil) == "no estimate")
    }
}

@Suite struct SafeTextTests {
    // Mutation: let U+2028 through (drop `.lineSeparator`); red.
    // Mutation: drop the default-ignorable check; U+034F, U+3164 and U+E0100 pass, red.
    // Mutation: drop `.unassigned`; the noncharacter U+FDD0 passes, red.
    @Test func everyHiddenCharacterIsShownAndDistinctStringsStayDistinct() {
        let inputs = [
            "demo:a\u{202E}b", "demo:a\u{200B}b", "demo:a\u{E0041}b", "demo:a\u{2028}b", "demo:a\nb",
            "demo:a\\u{202E}b", "demo:ab", "demo:a\u{034F}b", "demo:a\u{3164}b", "demo:a\u{E0100}b",
            "demo:a\(Character(Unicode.Scalar(0xFDD0)!))b", // a noncharacter, unassigned for good; no literal takes it
        ]
        let shown = inputs.map(SafeText.display)
        #expect(Set(shown).count == inputs.count)
        #expect(shown[0] == "demo:a\\u{202E}b" && shown[2] == "demo:a\\u{E0041}b" && shown[4] == "demo:a\\u{000A}b")
        #expect(shown[3] == "demo:a\\u{2028}b")
        #expect(shown[5] == "demo:a\\\\u{202E}b")
        #expect(shown[7...] == ["demo:a\\u{034F}b", "demo:a\\u{3164}b", "demo:a\\u{E0100}b", "demo:a\\u{FDD0}b"])
        let hidden: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator, .unassigned]
        for s in shown {
            #expect(s.unicodeScalars.allSatisfy { !hidden.contains($0.properties.generalCategory) && !$0.properties.isDefaultIgnorableCodePoint },
                    "\(Array(s.unicodeScalars))")
        }
    }
}

@Suite struct LabelColorsTests {
    // Mutation: number a new label by the count (`colors.count`); "c" takes "b"'s colour, red.
    // Mutation: never forget (drop the filter); "a" stays, red. Mutation: forget by first sight (set
    // `seen` only for a new label); "b", seen 1 s before, goes, red.
    @Test func aLabelUnseenFor24HoursIsForgottenAndNoColourIsGivenTwice() {
        var c = LabelColors()
        let t0 = Date(timeIntervalSince1970: 0), day = LabelColors.forgetS
        c.see(["a", "b"], at: t0)
        c.see(["b"], at: t0.addingTimeInterval(day - 1))
        c.see([], at: t0.addingTimeInterval(day))
        c.see(["c"], at: t0.addingTimeInterval(day))
        #expect(c["a"] == nil && c["b"] == 1 && c["c"] == 2 && c.labels == ["b", "c"])
    }

    // Mutation: take the next colour in turn whatever is shown (drop the skip); "g" takes "c"'s, red.
    // Mutation: do not count a new live label as shown (drop the insert); "y" takes "x"'s colour, red.
    @Test func aNewLabelTakesTheNextColourNoLiveLabelShows() {
        var c = LabelColors()
        let t = Date(timeIntervalSince1970: 0)
        c.see(["a", "b", "c"], live: ["a", "b", "c"], palette: 4, at: t)
        c.see(["c", "d"], live: ["c", "d"], palette: 4, at: t)
        #expect(c["a"] == 0 && c["b"] == 1 && c["c"] == 2 && c["d"] == 3)
        // a and b are done: e and f take their colours, in turn.
        c.see(["c", "d", "e", "f"], live: ["c", "d", "e", "f"], palette: 4, at: t)
        #expect(c["e"] == 4 && c["f"] == 5)
        // d is done; next in turn is 6, c's colour, so g takes 7, d's.
        c.see(["c", "e", "f", "g"], live: ["c", "e", "f", "g"], palette: 4, at: t)
        #expect(c["g"] == 7)
        // e is done: x takes its colour; then every colour is shown, so y takes the next in turn.
        c.see(["c", "f", "g", "x", "y"], live: ["c", "f", "g", "x", "y"], palette: 4, at: t)
        #expect(c["x"] == 8 && c["y"] == 9)
    }

    // Mutation: keep a label's colour when it comes back to life (drop `waking`); "a" stays blue beside "e", red.
    // Mutation: recolour every label that comes back; "c" leaves its free colour, red.
    // Mutation: count every live label's colour as shown, its own too (drop `intersection`); "c" leaves its free colour, red.
    @Test func aLabelBackToLifeTakesAFreeColourIfItsOwnIsShown() {
        var c = LabelColors()
        let t = Date(timeIntervalSince1970: 0)
        c.see(["a", "b", "c", "d"], live: ["a", "b", "c", "d"], palette: 4, at: t)
        // a and d are done; e comes, and takes a's blue.
        c.see(["b", "c", "e"], live: ["b", "c", "e"], palette: 4, at: t)
        #expect(c["e"] == 4)
        // a starts again while e shows blue: e keeps it, a takes the free yellow.
        c.see(["a", "b", "c", "e"], live: ["a", "b", "c", "e"], palette: 4, at: t)
        #expect(c["e"] == 4 && c["a"] == 7)
        // All but b end; c comes back to find its colour free: it keeps it.
        c.see(["b"], live: ["b"], palette: 4, at: t)
        c.see(["b", "c"], live: ["b", "c"], palette: 4, at: t)
        #expect(c["c"] == 2)
    }

    // A reading that failed (no document) says nothing of what is live: no job is taken to have
    // stopped and come back. Mutation: read nil as nothing live (`live ?? []`); e changes colour, red.
    @Test func aFailedReadingRepaintsNoLiveJob() {
        var c = LabelColors()
        let t = Date(timeIntervalSince1970: 0)
        c.see(["a", "b", "c", "d", "e"], live: ["a", "b", "c", "d", "e"], palette: 4, at: t)
        c.see(["a", "c", "d", "e"], live: ["a", "c", "d", "e"], palette: 4, at: t)
        #expect(c["a"] == 0 && c["e"] == 4)
        c.see([], live: nil, palette: 4, at: t)
        c.see(["a", "c", "d", "e"], live: ["a", "c", "d", "e"], palette: 4, at: t)
        #expect(c["a"] == 0 && c["c"] == 2 && c["d"] == 3 && c["e"] == 4)
    }
}
