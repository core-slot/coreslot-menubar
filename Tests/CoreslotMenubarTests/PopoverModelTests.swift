import CoreslotKit
import SwiftUI
import Synchronization
import Testing
@testable import CoreslotMenubar

/// A `coreslot` that answers `status` with a document the test edits, and every action with the
/// answer the test sets for its first word; it records each action's arguments.
final class FakeCoreslot: Sendable {
    private let doc: Mutex<[String: Any]>
    private let answers = Mutex<[String: RunResult]>([:])
    private let recorded = Mutex<[[String]]>([])
    private let clock = Mutex(Date(timeIntervalSince1970: 1_794_600_000))
    private let telemetry: URL
    /// What `status --json --docker` prints; nil answers as a coreslot that does not know it.
    private let docker = Mutex<Data?>(nil)
    /// While true, a `memory` run waits: a write in flight.
    let holdsWrites = Mutex(false)
    static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../CoreslotKitTests/Fixtures")

    /// `fixture`: a status document of the Kit's fixtures, `status-NAME.json`, read with its
    /// `telemetry-NAME` when there is one.
    init(_ fixture: String = "v2-busy") {
        let dir = Self.fixtures
        doc = Mutex((try! JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "status-\(fixture).json")))) as! [String: Any])
        telemetry = dir.appending(path: "telemetry-\(fixture)", directoryHint: .isDirectory)
    }

    func edit(_ change: (inout [String: Any]) -> Void) { doc.withLock { change(&$0) } }

    /// Merges `change` into the hold (or ticket) at `index`.
    func edit(_ key: String, _ index: Int, _ change: [String: Any]) {
        edit { raw in
            var a = raw[key] as! [[String: Any]]
            a[index].merge(change) { $1 }
            raw[key] = a
        }
    }

    func answer(_ word: String, _ code: Int32, stderr: String = "") {
        answers.withLock { $0[word] = RunResult(exitCode: code, stderr: Data(stderr.utf8)) }
    }

    /// `status --docker` prints the Kit's fixture of this name.
    func answerDocker(_ fixture: String) { docker.withLock { $0 = try! Data(contentsOf: Self.fixtures.appending(path: fixture)) } }

    var calls: [[String]] { recorded.withLock { $0 } }
    var now: Date { clock.withLock { $0 } }
    func advance(_ s: TimeInterval) { clock.withLock { $0 += s } }

    /// `table` and `apps`: made-up ones for the outside list; by default the feed's, which list nothing.
    @MainActor func store(table: (any ProcessTable)? = nil, apps: @escaping @Sendable () -> [any RunningApp] = { [] }) -> Store {
        let runner = Runner { [self] _, args, _, _ in
            switch args.first {
            case "version": return RunResult(exitCode: 0, stdout: Data("coreslot 0.14.0 (protocol formats: 2)".utf8))
            case "status" where args.contains("--docker"): return docker.withLock { $0 }.map { RunResult(exitCode: 0, stdout: $0) } ?? RunResult(exitCode: 64)
            case "status": return RunResult(exitCode: 0, stdout: doc.withLock { try! JSONSerialization.data(withJSONObject: $0) })
            case "report": return RunResult(exitCode: 1)
            case let word?:
                recorded.withLock { $0.append(args) }
                while word == "memory", holdsWrites.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
                return answers.withLock { $0[word] } ?? RunResult(exitCode: 0)
            case nil: return RunResult(exitCode: 64)
            }
        }
        // The fake never runs the file; it only has to exist.
        var feed = Feed(find: { _ in URL(filePath: "/bin/sh") }, runner: runner, stateDir: telemetry, clock: { self.now })
        if let table { (feed.processTable, feed.apps) = (table, apps) }
        let store = Store(feed: feed)
        store.ask = { _, _, _ in Issue.record("nothing asks here"); return false }
        return store
    }
}

@MainActor extension Store {
    var live: PopoverModel.Live? { if case .live(let l) = popover.body { l } else { nil } }
    func running(_ i: Int) -> RunningRow { live!.running[i] }
}

@MainActor @Suite struct PopoverModelTests {
    // Mutation: drop the ask when `trim --to` exits 0; the row shows the old figure before any
    // reading shows the target, red.
    @Test func aReserveStaysPendingUntilAReadingShowsTheTarget() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        let hold = store.running(0).hold
        await store.setReserve(hold, mib: 4096)
        #expect(fake.calls == [["trim", hold.id, "--to", "4096M"]])
        #expect(store.running(0).pending?.text == "→ 4.0 GiB" && store.running(0).pending?.spinner == true)
        await store.readOnce() // its run has not written the target yet
        #expect(store.running(0).pending?.text == "→ 4.0 GiB sent, not taken yet")
        fake.edit("holds", 0, ["target_mib": 4096, "need_mib": 4096])
        await store.readOnce()
        #expect(store.running(0).pending == nil && store.running(0).figures.reserved == "reserved 4.0 GiB (set 4.0)")
    }

    // A run older than `trim --to` never shows the target. Mutation: never give up on it; the row
    // stays "sent, not taken yet", red. Mutation: give up after one reading; the second check is red.
    // Mutation: keep the ask on Follow use; the last check is red.
    @Test func aReserveNotTakenEndsAfterThreeReadingsOrOnFollowUse() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        let hold = store.running(0).hold
        await store.setReserve(hold, mib: 4096)
        await store.readOnce()
        await store.readOnce()
        #expect(store.running(0).pending?.text == "→ 4.0 GiB sent, not taken yet")
        await store.readOnce()
        #expect(store.running(0).pending == nil)
        #expect(store.live?.failure == "\(LabelSplit(hold.label).command) did not take the reserve of 4.0 GiB")
        await store.setReserve(hold, mib: 4096)
        await store.followUse(hold)
        #expect(store.running(0).pending == nil)
    }

    // Mutation: keep the ask after a refusal; the row stays "→ 4.0 GiB", red.
    // Mutation: drop the line at 5 s, or never; one of the two checks is red.
    @Test func aRefusalRestoresTheFigureAndSaysWhyFor10s() async {
        let fake = FakeCoreslot()
        fake.answer("trim", 75, stderr: "coreslot: trim: no live hold \u{202E}x (it has ended)\nmore\n")
        let store = fake.store()
        await store.readOnce()
        await store.setReserve(store.running(0).hold, mib: 4096)
        #expect(store.running(0).pending == nil)
        #expect(store.live?.failure == #"coreslot: trim: no live hold \u{202E}x (it has ended)"#)
        fake.advance(9)
        #expect(store.live?.failure != nil)
        fake.advance(1)
        #expect(store.live?.failure == nil)
    }

    // Mutation: show coreslot's own line for a 64; the usage line is shown, red.
    @Test func aCoreslotWithoutToIsTooOld() async {
        let fake = FakeCoreslot()
        fake.answer("trim", 64, stderr: "coreslot: flag provided but not defined: -to\n")
        let store = fake.store()
        await store.readOnce()
        await store.setReserve(store.running(0).hold, mib: 4096)
        #expect(store.running(0).pending == nil)
        #expect(store.live?.failure == "coreslot on this Mac is too old to set a reserve: update it")
    }

    // Mutation: offer "Follow use" without asking `ReserveField` whether the hold may be trimmed;
    // the container hold gets it, red. Mutation: offer "Back to the asked need" always; api:test
    // (reserving what it asked) gets it, red.
    @Test func theContextMenuFollowsTheHoldsKind() async {
        let store = FakeCoreslot().store()
        await store.readOnce()
        #expect(store.live!.running.map(\.menu) == [
            [.setReserve, .backToAsked, .followUse, .quiet(false), .noStop(false), .stop],
            [.setReserve, .followUse, .quiet(true), .noStop(false), .stop],
            [.setReserve, .followUse, .quiet(false), .noStop(true)],
        ])
        let docker = FakeCoreslot("v2-docker").store()
        await docker.readOnce()
        #expect(docker.running(0).hold.container == true && docker.running(0).menu == [.quiet(false), .noStop(false)])
    }

    // Mutation: send the typed value unclamped; 2.0 GiB below the floor is sent, red.
    // Mutation: parse the field's text even when it shows the stepped value; 7.8 GiB is sent as 7987M, red.
    @Test func theFieldClampsAndSendsTheSteppedValueExactly() async {
        let fake = FakeCoreslot()
        fake.edit("holds", 0, ["asked_mib": 8000])
        let store = fake.store()
        await store.readOnce()
        let hold = store.running(0).hold
        store.openReserve(hold)
        store.editing?.text = "2"
        await store.submitReserve(hold)
        #expect(fake.calls.isEmpty && store.editing?.message == "At least 3.25 GiB: check uses that now" && store.editing?.text == "3.25")
        store.editing?.text = "7.75"
        store.stepReserve(hold, up: true)
        #expect(store.editing?.text == "7.8")
        await store.submitReserve(hold)
        #expect(store.editing == nil && fake.calls == [["trim", hold.id, "--to", "8000M"]])
    }

    // Mutation: say minutes below a minute; "42 minutes", red.
    @Test(arguments: [(0, "0 seconds"), (1, "1 second"), (42, "42 seconds"), (60, "1 minute"), (179, "2 minutes"), (3600, "1 hour"), (3900, "1 hour 5 minutes"), (7260, "2 hours 1 minute")] as [(Int64, String)])
    func theTimerIsSpoken(_ s: Int64, _ words: String) {
        #expect(RunningRow.spoken(s) == words)
    }
}

private struct Screen: ScreenFrames {
    let frame: CGRect
    let visibleFrame: CGRect
}

@MainActor @Suite struct PopoverHeightTests {
    // A 13-inch MacBook Air, 956 points high and 919 below the menu bar, and a larger screen with
    // the Dock at the bottom. Mutation: cap by the whole frame; red. Mutation: a constant cap; red.
    @Test func noTallerThanItsScreensVisibleHeight() {
        let air = Screen(frame: CGRect(x: 0, y: 0, width: 1470, height: 956), visibleFrame: CGRect(x: 0, y: 0, width: 1470, height: 919))
        let large = Screen(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 76, width: 1728, height: 1004))
        #expect(PopoverModel.maxHeight(on: air) == 903 && PopoverModel.maxHeight(on: large) == 988)
    }

    // The menu bar extra's window is as tall as the popover's least height, `--present`'s as its
    // ideal one: both are the content's, up to the cap. Mutation: the body a bare ScrollView under
    // the popover's maximum height; its least height is the header and the footer alone, red.
    @Test func asTallAsItsContentUpToTheScreen() async {
        let store = FakeCoreslot().store()
        await store.readOnce()
        let tall = wholeHeight(store, below: 2000), short = wholeHeight(store, below: 400)
        #expect(tall > 400)
        #expect(abs(short - 384) <= 0.5)
    }

    // The same for another machine's detail and for notices alone, this Mac's body then only the
    // machines. Mutation: as above; each state's least height is its header's, red.
    @Test func anotherMachineAndNoticesAloneTooAreTheirContentsHeight() async throws {
        let rig = try Rig()
        let remote = rig.store()
        await remote.hostReader.readAll()
        remote.shownHost = "test-host"
        #expect(remote.hostReader.machines["test-host"]?.state.document != nil)
        _ = wholeHeight(remote, below: 2000)
        let fake = FakeCoreslot()
        fake.edit { $0["schema"] = 2 }
        let notices = fake.store()
        await notices.readOnce()
        notices.hostNames = ["test-host"] // after the read: never read, so no ssh runs
        #expect({ if case .noticeOnly = notices.popover.body { true } else { false } }())
        _ = wholeHeight(notices, below: 2000)
    }

    /// Expects the popover's least height (the menu bar extra's window) to be its ideal one and
    /// above its header's alone, on a screen `visible` points high below the menu bar; the ideal.
    private func wholeHeight(_ store: Store, below visible: CGFloat) -> CGFloat {
        let screen = Screen(frame: CGRect(x: 0, y: 0, width: 1470, height: visible + 37), visibleFrame: CGRect(x: 0, y: 0, width: 1470, height: visible))
        func host(_ view: some View) -> NSHostingController<some View> {
            let host = NSHostingController(rootView: view)
            host.sizingOptions = .preferredContentSize
            NSWindow(contentViewController: host).contentView?.layoutSubtreeIfNeeded()
            return host
        }
        let popover = host(PopoverView(store: store, openTimeline: {}, screen: screen))
        let model = store.shownHost.map(store.popover(host:)) ?? store.popover
        let header = host(HeaderView(model: model, openTimeline: {}, host: store.shownHost).frame(width: 400)).preferredContentSize.height
        let (least, ideal) = (popover.sizeThatFits(in: CGSize(width: 400, height: 0)).height, popover.preferredContentSize.height)
        #expect(abs(least - ideal) <= 0.5)
        #expect(least > header + 0.5)
        return ideal
    }
}
