import Foundation
import Testing
@testable import CoreslotKit

/// Made-up `ps` lines: nothing here runs `ssh` or `ps`.
@Suite struct RemoteProcessesTests {
    private let ps = """
    501
        1     0     0  12000 /sbin/launchd
      310     1   501  60000 /System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager
     1000     1   501 900000 /Applications/Example Browser.app/Contents/MacOS/Example Browser
     1001  1000   501 1400000 /Applications/Example Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
     1500     1   501 150000 /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal
     1501  1500   501  20000 /bin/zsh
    41001  1501   501 3200000 /opt/homebrew/bin/coreslot
     1600     1   501 400000 /opt/homebrew/bin/node
     not a line
     1700     1   502 300000 /Applications/Other User.app/Contents/MacOS/Other User
    """

    // Mutation: an app for every `.app` on the path; WindowManager gets a row, red.
    // Mutation: the innermost `.app`; the browser's helper is a row of its own, red.
    // Mutation: drop the line that does not parse into a crash or an entry; red.
    @Test func appsAreBundlesUnderApplicationsWithEverythingInThem() throws {
        let t = try #require(RemoteProcesses(ps))
        #expect(t.uid == 501 && t.entries.count == 9)
        #expect(t.apps.map(\.localizedName) == ["Example Browser", "Terminal"] && t.apps.map(\.processIdentifier) == [1000, 1500])
        #expect(t.entries.first { $0.pid == 1001 }?.name == "Example Browser" && t.entries.first { $0.pid == 1600 }?.name == "node")
        #expect(t.entries.first { $0.pid == 1001 }?.resident == 1_400_000 << 10)
        #expect(RemoteProcesses.bundle("/System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager") == nil)
        #expect(RemoteProcesses.bundle("/System/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari")?.hasSuffix("/Safari.app") == true)
    }

    // What a hostile or broken host may print: negative, zero and huge pids and sizes, a name of
    // 10 000 characters, a line cut short. Bad lines are skipped and names cut to 256 scalars.
    // Mutation: accept any Int64 size; the negative and the 2^60 KiB lines are kept, red.
    // Mutation: no cap on the name; red.
    @Test func aHostileTableIsBounded() throws {
        let long = String(repeating: "x", count: 10_000)
        let bad = ["501", " -5 1 501 100 /bin/a", " 0 1 501 100 /bin/b", " 7 -1 501 100 /bin/c", " 8 1 501 -100 /bin/d",
                   " 9 1 501 1152921504606846976 /bin/e", " 10 1 501 100", " 11 1 501 100 /Applications/\(long).app/Contents/MacOS/x"]
        let t = try #require(RemoteProcesses(bad.joined(separator: "\n")))
        let bounded: Bool = t.entries.allSatisfy { e in e.pid > 0 && e.resident >= 0 && e.name.unicodeScalars.count <= 256 }
        #expect(t.entries.map(\.pid) == [11] && bounded)
    }

    // The whole path the popover takes for another machine, at the largest sizes a table can give:
    // seven apps of 16 384 processes at 2^32 KiB each (2^36 MiB an app), the person's tools, outside
    // at 2^36 and 2^40 MiB, so the five are scaled with figures whose product is 2^72.
    // Every zone, hover, row text, Other, the legend and the covering line are built without a trap.
    // Mutation: scale the five in Int64 in `OutsideList.zones`; it traps, red.
    @Test func theLargestTableGoesThroughThePopoversPathWithoutATrap() throws {
        var lines = ["501"]
        for app in 0..<7 {
            for i in 0..<16_384 {
                let pid = 1000 + app * 20_000 + i, ppid = i == 0 ? 1 : 1000 + app * 20_000
                lines.append(" \(pid) \(ppid) 501 \(RemoteProcesses.maxKiB) /Applications/App \(app).app/Contents/MacOS/App \(app)")
            }
        }
        lines += (0..<1000).map { " \(900_000 + $0) 1 501 \(RemoteProcesses.maxKiB) /opt/tool" }
        let t = try #require(RemoteProcesses(lines.joined(separator: "\n")))
        #expect(t.entries.count == 7 * 16_384 + 1000 && t.apps.count == 7)
        let list = try #require(OutsideScan(table: t, apps: { t.apps }, uid: t.uid, me: -1).scan(holds: [], tickets: [], dockerVMPresent: false, readsMemory: false))
        let outsides: [Int64] = [1 << 36, 1 << 40]
        for outside in outsides {
            let z = list.zones(outsideMiB: outside)
            let inside: Bool = z.zones.allSatisfy { zone in zone.mib >= 0 && zone.mib <= outside && zone.hover != nil }
            #expect(inside)
            let other = list.other(outsideMiB: outside)
            let texts: [String?] = [other?.detail, other?.parts, list.compressedLegend(outsideMiB: outside), list.swapLine, list.yours.detail,
                                    list.covering(shortMiB: outside), OutsideList.remoteNote("build-host")]
            #expect(texts.count == 7 && list.rows.map { r in r.detail }.count == 7)
            #expect(list.twoTone(ramMiB: list.rows[0].ramMiB, compressedMiB: 0, outsideMiB: outside).ram <= 1)
        }
    }

    // Mutation: take the uid of the first process instead of the first line; red.
    @Test func noUidNoTable() {
        #expect(RemoteProcesses("    1     0     0  12000 /sbin/launchd\n") == nil && RemoteProcesses("") == nil)
    }

    // The browser with its helper; Terminal with its shell, without the job's tree under it; the
    // person's node and WindowManager (no app) are their other processes. Nothing is compressed,
    // nothing quits from here.
    // Mutation: a process outside any bundle in no group; the shell leaves Terminal's row, red.
    // Mutation: scan without the document's holds; Terminal's 3.0 GiB job counts in its row, red.
    // Mutation: let RemoteApp.terminate() report true; red.
    @Test func theScanGroupsAppsAndLeavesOutTheJobs() throws {
        let t = try #require(RemoteProcesses(ps))
        let hold = try StatusDocument.decode(Fixture.data("status-v2-busy.json")).holds.filter { $0.pid == 41001 }
        let list = try #require(OutsideScan(table: t, apps: { t.apps }, uid: t.uid, me: -1).scan(holds: hold, tickets: [], dockerVMPresent: false, readsMemory: false))
        #expect(list.rows.map(\.name) == ["Example Browser", "Terminal"] && list.rows.map(\.ramMiB) == [2246, 166])
        #expect(list.rows.allSatisfy { $0.compressedMiB == 0 && !$0.app.terminate() } && list.yours.ramMiB == 449)
        #expect(OutsideList.remoteNote("build-host").hasPrefix("Read with ps on build-host every minute"))
    }
}
