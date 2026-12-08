import Foundation
import Testing
@testable import CoreslotKit

/// The recorded states of `Fixtures/`, written by scripts/make-fixtures.sh.
enum Fixture {
    static let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

    static var statusNames: [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return all.filter { $0.hasPrefix("status-") && $0.hasSuffix(".json") }.sorted()
    }

    static func object(_ name: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data(name)) as? [String: Any])
    }

    /// The fixture's bytes; with `change`, its JSON changed and encoded again.
    static func data(_ name: String, _ change: ((inout [String: Any]) -> Void)? = nil) throws -> Data {
        let bytes = try Data(contentsOf: directory.appending(path: name))
        guard let change else { return bytes }
        var raw = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        change(&raw)
        return try JSONSerialization.data(withJSONObject: raw)
    }
}

@Suite struct StatusTests {
    @Test func theFixturesAreThere() {
        #expect(Fixture.statusNames.count >= 7, "\(Fixture.statusNames)")
    }

    // Mutation: spell the key of Hold.stoppable `stopable` (it then decodes nil), red.
    @Test(arguments: Fixture.statusNames)
    func theNewKeysReadAsTheFixtureHasThem(_ name: String) throws {
        let doc = try StatusDocument.decode(Fixture.data(name))
        let raw = try Fixture.object(name)
        let holds = raw["holds"] as! [[String: Any]]
        let tickets = raw["tickets"] as! [[String: Any]]
        let mem = raw["mem"] as? [String: Any]
        #expect(doc.holds.map(\.stoppable) == holds.map { $0["stoppable"] as? Bool })
        #expect(doc.holds.map(\.leftS) == holds.map { ($0["left_s"] as? NSNumber)?.int64Value })
        #expect(doc.holds.map(\.typicalS) == holds.map { ($0["typical_s"] as? NSNumber)?.int64Value })
        #expect(doc.tickets.map(\.expectedWaitS)
            == tickets.map { ($0["expected_wait_s"] as? NSNumber)?.int64Value })
        #expect(doc.tickets.map(\.name) == tickets.map { $0["name"] as? String })
        #expect(doc.mem?.roomMiB == (mem?["room_mib"] as? NSNumber)?.int64Value)
        #expect(doc.mem?.machineMiB == (mem?["machine_mib"] as? NSNumber)?.int64Value)
    }

    // The queue fixture is the one that gives each new key a value, so the comparison above bites.
    @Test func theQueueFixtureCarriesEveryNewKey() throws {
        let doc = try StatusDocument.decode(Fixture.data("status-queue.json"))
        #expect(doc.holds.count == 2 && doc.tickets.count == 2)
        #expect(Set(doc.holds.compactMap(\.stoppable)) == [true, false])
        #expect(doc.holds.contains { ($0.leftS ?? 0) > 0 })
        #expect(doc.tickets[0].expectedWaitS != nil)
        #expect(doc.tickets[1].expectedWaitS == nil)
        #expect(doc.tickets.allSatisfy { $0.name != nil })
        #expect(doc.mem?.roomMiB != nil && doc.mem?.headroomMiB != nil && doc.mem?.reserveMiB != nil)
    }

    // Mutation: make Hold.leftS non-optional; this goes red.
    @Test func aDocumentOfCoreslot070Decodes() throws {
        let doc = try StatusDocument.decode(Fixture.data("status-0.7.0.json"))
        #expect(doc.holds.count == 2 && doc.tickets.count == 2)
        for h in doc.holds {
            #expect(h.typicalS == nil && h.leftS == nil && h.stoppable == nil)
        }
        for t in doc.tickets {
            #expect(t.name == nil && t.expectedWaitS == nil)
        }
        let mem = try #require(doc.mem)
        #expect(mem.machineMiB == nil && mem.reserveMiB == nil && mem.headroomMiB == nil)
        #expect(mem.roomMiB == nil && mem.freeMiB == 205)
    }

    // Mutation: spell Degraded's `reason` key `reasons`; red, since only this case has a record.
    @Test func anUnknownKeyAtEveryLevelDecodes() throws {
        let extra: [String: Any] = ["later": ["a": [1, "b", NSNull()]]]
        let data = try Fixture.data("status-queue.json") { doc in
            doc.merge(extra) { a, _ in a }
            doc["degraded"] = ["reason": "r", "first_ns": 1].merging(extra) { a, _ in a }
            for key in ["mem", "watch"] {
                doc[key] = (doc[key] as! [String: Any]).merging(extra) { a, _ in a }
            }
            for key in ["holds", "tickets"] {
                doc[key] = (doc[key] as! [[String: Any]]).map { $0.merging(extra) { a, _ in a } }
            }
        }
        let decoded = try StatusDocument.decode(data)
        #expect(decoded.degraded == .init(reason: "r"))
        #expect(decoded.holds.count == 2 && decoded.tickets.count == 2)
    }

    // Mutation: decode `level` strictly (`try c.decode(MemoryLevel.self, …)`); "huge" fails the
    // whole document, red. Mutation: read `share_mib` from `reserve_extra_mib`; red.
    @Test func theSettingsObjectAndItsAbsence() throws {
        let settings: [String: Any] = ["level": "light", "level_source": "override", "share_mib": 8192, "reserve_extra_mib": 4096, "reserve_source": "config"]
        let set = try StatusDocument.decode(Fixture.data("status-v2-busy.json") { $0["settings"] = settings })
        #expect(set.settings == StatusDocument.Settings(level: .light, shareMiB: 8192, reserveExtraMiB: 4096))
        #expect(try StatusDocument.decode(Fixture.data("status-v2-busy.json")).settings == nil)
        #expect(try StatusDocument.decode(Fixture.data("status-v2-busy.json") { $0["settings"] = NSNull() }).settings == nil)
        let huge = try StatusDocument.decode(Fixture.data("status-v2-busy.json") { $0["settings"] = settings.merging(["level": "huge"]) { $1 } })
        #expect(huge.settings == nil && huge.holds.count == set.holds.count && huge.mem == set.mem)
    }

    // Mutation: decode `cancel_requests` with `decode`, so it is required again; red.
    @Test func theKeysTheAppDoesNotNeedMayBeAbsent() throws {
        let absent = ["state_dir_exists", "format", "format_present", "gen", "reconciled_ns", "section", "dead_holds", "cancel_requests", "ignored", "observed_s"]
        let decoded = try StatusDocument.decode(Fixture.data("status-queue.json") { doc in absent.forEach { doc[$0] = nil } })
        #expect(decoded.cancelRequests.isEmpty && decoded.tickets.count == 2)
    }

    // A cancel made in a terminal is in `cancel_requests` as the ticket's id, as `coreslot cancel` printed it.
    // Mutation: decode `cancel_requests` from `dead_holds`; red.
    @Test func aCancelMadeElsewhereIsRead() throws {
        let doc = try StatusDocument.decode(Fixture.data("status-queue.json") { $0["cancel_requests"] = [($0["tickets"] as! [[String: Any]])[1]["id"]!] })
        #expect(doc.cancelRequests == [doc.tickets[1].id] && doc.tickets.map(\.position) == [1, 2])
    }

    // Mutation: decode a hold's `footprint_mib` unclamped (`c.decode(Int64.self, …)`); red.
    // Mutation: decode a ticket's `waited_s` unclamped; 1e300 stays, red.
    @Test func holdAndTicketNumbersAreClamped() throws {
        let decoded = try StatusDocument.decode(Fixture.data("status-queue.json") { doc in
            doc["holds"] = (doc["holds"] as! [[String: Any]]).map {
                $0.merging(["footprint_mib": Int64.max, "need_mib": -5, "start_ns": Int64.min, "held_for_s": -1]) { $1 }
            }
            doc["tickets"] = (doc["tickets"] as! [[String: Any]]).map { $0.merging(["waited_s": 1e300, "created_ns": Int64.max]) { $1 } }
        })
        #expect(decoded.holds.map { [$0.footprintMiB, $0.needMiB, $0.startNS] } == [[1 << 40, 0, 0], [1 << 40, 0, 0]])
        #expect(decoded.holds.map(\.heldForS) == [0, 0] && decoded.tickets.map(\.waitedS) == [0x1p40, 0x1p40])
        #expect(decoded.tickets.map(\.createdNS) == [1 << 62, 1 << 62])
    }

    // Mutation: type Hold.pid as Int32; red.
    @Test func aPidBeyondInt32Decodes() throws {
        let decoded = try StatusDocument.decode(Fixture.data("status-queue.json") { doc in
            doc["holds"] = (doc["holds"] as! [[String: Any]]).map { $0.merging(["pid": 9_999_999_999]) { _, b in b } }
        })
        #expect(decoded.holds.map(\.pid) == [9_999_999_999, 9_999_999_999])
    }

    // Mutation: spell the key of Hold.targetMiB `target`; it decodes nil, red. Mutation: spell
    // Watch.nextVictim's key `victim`; it decodes "", red. Mutation: read `start_requests` from
    // `cancel_requests`; red.
    @Test(arguments: Fixture.statusNames)
    func theV2KeysReadAsTheFixtureHasThem(_ name: String) throws {
        let doc = try StatusDocument.decode(Fixture.data(name))
        let raw = try Fixture.object(name)
        let holds = raw["holds"] as! [[String: Any]], tickets = raw["tickets"] as! [[String: Any]]
        let watch = raw["watch"] as! [String: Any]
        let int = { (o: [String: Any], k: String) in (o[k] as? NSNumber)?.int64Value }
        let flag = { (o: [String: Any], k: String) in o[k] as? Bool ?? false }
        #expect(doc.holds.map(\.targetMiB) == holds.map { int($0, "target_mib") })
        #expect(doc.holds.map(\.askedMiB) == holds.map { int($0, "asked_mib") ?? int($0, "need_mib")! })
        #expect(doc.holds.map(\.noCPUS) == holds.map { int($0, "no_cpu_s") })
        #expect(doc.holds.map { [$0.trimmed, $0.forced, $0.quiet, $0.noStop, $0.ownerExited] }
            == holds.map { h in ["trimmed", "forced", "quiet", "no_stop", "owner_exited"].map { flag(h, $0) } })
        #expect(doc.tickets.map { [$0.quiet, $0.noStop] } == tickets.map { [flag($0, "quiet"), flag($0, "no_stop")] })
        #expect(doc.head == raw["head"] as? String)
        #expect(doc.startRequests.map(\.ticket) == ((raw["start_requests"] as? [[String: Any]]) ?? []).map { $0["ticket"] as! String })
        #expect(doc.watch.nextVictim == watch["next_victim"] as? String ?? "")
        #expect(doc.watch.mode == watch["mode"] as? String && doc.watch.modeSource == watch["mode_source"] as? String)
    }

    // The busy fixture gives every v2 key a value, so the comparison above bites.
    @Test func theBusyFixtureCarriesEveryV2Key() throws {
        let doc = try StatusDocument.decode(Fixture.data("status-v2-busy.json"))
        #expect(doc.holds.count == 3 && doc.tickets.count == 3)
        let h = doc.holds
        #expect(h[0].targetMiB == 3072 && h[0].askedMiB == 8192 && h[0].trimmed && h[0].stops == 1)
        #expect(h[1].quiet && h[1].noCPUS == 1800 && h[2].forced && h[2].noStop)
        #expect(doc.watch.nextVictim == h[0].name && doc.watch.mode == "enforce" && doc.watch.modeSource == "config")
        #expect(doc.head == doc.tickets[0].id && doc.tickets[1].noStop && doc.tickets[2].quiet)
        #expect(doc.startRequests.map { "\($0.ticket) \($0.ageS) \($0.unanswered)" } == ["\(doc.tickets[1].id) 12.5 true"])
    }

    // An older coreslot's document has none of the keys added since 0.8.0: each takes its default.
    // Mutation: decode a hold's `trimmed` with `decode` (required); every older fixture with a hold
    // fails, red. Mutation: take `asked_mib` as 0 when absent; red. Mutation: drop the id read from
    // the name (`?? ""`); red.
    @Test(arguments: Fixture.statusNames.filter { !$0.hasPrefix("status-v2-") })
    func anOlderDocumentTakesTheDefaults(_ name: String) throws {
        let doc = try StatusDocument.decode(Fixture.data(name))
        for h in doc.holds {
            #expect(h.askedMiB == h.needMiB && h.targetMiB == nil && h.noCPUS == nil)
            #expect(!h.trimmed && !h.forced && !h.quiet && !h.noStop)
            #expect(h.id == h.name.split(separator: "-").prefix(3).joined(separator: "-") && h.id.count == 38)
        }
        #expect(doc.tickets.allSatisfy { !$0.quiet && !$0.noStop })
        #expect(doc.head == nil && doc.startRequests.isEmpty)
        #expect(doc.watch.nextVictim == "" && doc.watch.mode == nil && doc.watch.modeUntilNS == 0)
    }
}
