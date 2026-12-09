#if DEBUG
import AppKit
import CoreslotKit
import SwiftUI

/// Debug-only launch flags. `--fixture NAME` runs the whole app over a recorded state;
/// `--present NAME[,NAME…]|all [--appearance light|dark]` opens the popover's content over each in
/// an ordinary window, or for `timeline[-RANGE][:NAME][@SECONDS]` the timeline window over that
/// variant (the queue by default) at that range (15m, 1h, 6h, 24h; 15m by default), scrolled back
/// by SECONDS if given, and prints
/// `present-window <kind> <name> <window number>` per window, then `present-ready`. `--fixtures-dir DIR` names the fixtures; by default they are found from the
/// executable up to `Package.swift`. `--answer yes|no` answers every confirmation unseen and
/// prints its text to stderr; with `--ask-stop LABEL` the first stoppable hold of that label is
/// asked to stop once: together they drive a stop through the app's own path. `settings` shows
/// Settings over the queue with launch at login as this copy finds it, `settings:VARIANT` over that variant, and `settings-on`,
/// `settings-approval` and `settings-off` with the service's status shown as that. `--measure`
/// runs the live app through phases and prints what each cost (see `measureIfAsked`).
@MainActor
enum Present {
    struct Variant: Sendable {
        let name: String
        var fixture = "queue"
        var version = Version(0, 8, 0)
        var record: RecordState?
        var change: (@Sendable (inout [String: Any]) -> Void)?
        var result: (@Sendable (Data) -> RunResult)?
        /// What `status --json --docker` answers: `docker-ok.json` with this change; without it, a
        /// coreslot that does not know the flag (exit 64).
        var docker: (@Sendable (inout [String: Any]) -> Void)?
        /// False: the app cannot read any hold's process.
        var readable = true
        /// Two hours of made-up record before the queue's moment, for the timeline's look.
        var night = false
        /// What the app was doing when the popover is shown: actions pending, a field open.
        var seed: (@MainActor @Sendable (Store) -> Void)?
        /// The bar split by job, the first job's parts outlined.
        var byJob = false
        /// The outside block open.
        var outside = false
        /// The outside block's Other open.
        var otherOpen = false
        /// The pointer on the bar part at this place; the legend item of this kind held down.
        var pointsAt: Int?
        var presses: MemoryModel.Kind?
        /// The Docker block open.
        var dockerOpen = false
        /// Machines in Settings: over `ssh`, test-host is unreachable, lab-host asks for a key,
        /// any other answers with this variant's document.
        var hosts: [String] = []
        /// The visible height of the screen the popover is capped by; the window's own screen's by default.
        var screenHeight: CGFloat?
        /// The made-up process table of a Mac that compresses and swaps heavily.
        var compressed = false

        /// The 0.7.0 document is the queue fixture with keys removed; its record is the queue's.
        var telemetry: String { fixture == "0.7.0" ? "queue" : fixture }
    }

    static let variants: [Variant] = [
        .init(name: "idle", fixture: "idle"),
        .init(name: "queue"),
        .init(name: "cancelled", fixture: "cancelled"),
        .init(name: "dead", fixture: "dead"),
        .init(name: "stopped", fixture: "stopped"),
        .init(name: "no-typical", fixture: "no-typical"),
        .init(name: "0.7.0", fixture: "0.7.0", version: Version(0, 7, 0)),
        .init(name: "normal", change: { edit(&$0, "watch") { $0["learning"] = 0 } }),
        .init(name: "yellow", change: level("yellow")),
        .init(name: "red", change: level("red")),
        .init(name: "floor", change: level("floor")),
        .init(name: "degraded", change: {
            $0["degraded"] = ["reason": "the queue could not be read", "first_ns": 1_794_508_090_000_000_000, "count": 3, "malformed": false]
        }, result: exit3),
        .init(name: "format", change: { $0["format"] = 3; $0["format_understood"] = false }, result: exit3),
        .init(name: "config-error", change: {
            $0["config_error"] = "config.toml: line 4: unknown key \"reserv\""
            $0["mem"] = NSNull()
            edit(&$0, "tickets") { $0["expected_wait_s"] = NSNull() }
        }, result: exit3),
        .init(name: "schema-2", result: { _ in RunResult(exitCode: 0, stdout: Data(#"{"schema": 2}"#.utf8)) }),
        .init(name: "not-found"),
        .init(name: "state-unreadable", result: { _ in RunResult(exitCode: 3) }),
        .init(name: "exit-64", result: { _ in RunResult(exitCode: 64) }),
        .init(name: "exit-70", result: { _ in RunResult(exitCode: 70) }),
        .init(name: "malformed", result: { _ in RunResult(exitCode: 0, stdout: Data(#"{"schema": 1, "holds": ["#.utf8)) }),
        .init(name: "timeout", result: { _ in RunResult(exitCode: 143, timedOut: true) }),
        .init(name: "record-off", record: .looksOff),
        .init(name: "shortfall", change: {
            edit(&$0, "mem") { $0["reserved_mib"] = 5864; $0["room_mib"] = -2950; $0["free_mib"] = 0 }
            edit(&$0, "holds") { h in
                let long = h["label"] as? String == "demo:long"
                h["footprint_mib"] = long ? 900 : 300
                if long { h["need_mib"] = 5800 }
            }
        }),
        .init(name: "untrusted", change: {
            $0["degraded"] = ["reason": "lock\u{202E}txt.exe\nnext", "first_ns": 1_794_508_090_000_000_000, "count": 1, "malformed": false]
            var holds = $0["holds"] as! [[String: Any]]
            holds[0]["label"] = "build\u{0007}\\x \u{202E}gpj.exe"
            holds[1]["container"] = true
            $0["holds"] = holds
            var tickets = $0["tickets"] as! [[String: Any]]
            tickets[1]["label"] = "zero\u{200B}width\u{E0041}tag"
            $0["tickets"] = tickets
        }, result: exit3),
        .init(name: "many", change: { many(&$0) }),
        // 40 waiting and 6 running jobs with every block open, under a 13-inch MacBook Air's
        // visible height: 956 points less the 37-point menu bar beside the notch, the Dock hidden.
        .init(name: "crowded", change: { many(&$0, tickets: 40) }, docker: twelve, byJob: true, outside: true, dockerOpen: true, screenHeight: 919),
        .init(name: "unchecked", readable: false),
        // A container job and a plain one beside Docker's VM: the main bar's Docker part and the
        // block, closed, then open.
        .init(name: "docker", fixture: "v2-docker", docker: { _ in }),
        .init(name: "docker-open", fixture: "v2-docker", change: custom, docker: { _ in }, dockerOpen: true),
        .init(name: "docker-many", docker: twelve, dockerOpen: true),
        .init(name: "docker-other-engine", docker: { edit(&$0, "docker") { $0["state"] = "other_engine" } }, dockerOpen: true),
        .init(name: "docker-not-running", docker: { edit(&$0, "docker") { d in
            d["state"] = "not_running"
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
        } }, dockerOpen: true),
        // A state other than ok, closed: its words stay on the line.
        .init(name: "docker-no-answer", docker: { edit(&$0, "docker") { d in
            d["state"] = "no_reading"
            d["reason"] = "deadline"
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
        } }),
        .init(name: "night", night: true),
        .init(name: "record-off-night", record: .looksOff, night: true),
        .init(name: "busy", fixture: "v2-busy"),
        .init(name: "reserve-states", fixture: "v2-busy", seed: { s in
            guard let holds = s.document?.holds, holds.count == 3 else { return }
            let clamped = ReserveField(holds[1]).clamp(256)
            s.editing = ReserveEdit(name: holds[1].name, mib: clamped.mib, text: Formatting.gibNumber(clamped.mib), message: clamped.message)
            s.reserves = [holds[0].name: ReserveAsk(mib: 4096, phase: .notTaken), holds[2].name: ReserveAsk(mib: 5632, phase: .sending)]
            s.failure = (ReserveField.tooOld, s.now.addingTimeInterval(3600))
        }),
        // No quiet job, so each ticket's own reason shows; web@app dragged over the gap above api:build.
        .init(name: "queue-v2", fixture: "v2-busy", change: { edit(&$0, "holds") { $0["quiet"] = false } }, seed: { s in
            guard let t = s.document?.tickets, t.count == 3 else { return }
            s.drag = (t[2].id, 1, false)
        }),
        .init(name: "quiet", fixture: "v2-busy", change: { edit(&$0, "holds") { $0["quiet"] = $0["label"] as? String != "check@web-app" } }),
        .init(name: "machines", fixture: "v2-busy", hosts: ["build-host", "test-host", "lab-host"]),
        // build-host's detail: a cancel in flight there, and a start that got no answer.
        .init(name: "remote-detail", fixture: "v2-busy", seed: { s in
            guard let t = s.document(on: "build-host")?.tickets, let a = CoreslotID(t[0].id), let b = CoreslotID(t[1].id) else { return }
            s.shownHost = "build-host"
            s.hostReader.machines["build-host"]?.acting = (.cancel(a), "\(CoreslotAction.cancel(a).word) on build-host…")
            s.hostReader.machines["build-host"]?.note = (Words.remote(.noAnswer, host: "build-host", action: .start(b))!, s.now.addingTimeInterval(3600))
        }, hosts: ["build-host"]),
        .init(name: "remote-stale", fixture: "v2-busy", seed: { s in
            s.shownHost = "build-host"
            s.hostReader.machines["build-host"]?.state.readAt = s.now.addingTimeInterval(-75)
        }, hosts: ["build-host"]),
        // Outside, Docker's VM, coreslot split by job with check's parts outlined, free, the reserve.
        .init(name: "bar-byjob", fixture: "v2-busy", docker: { _ in }, byJob: true),
        outside("outside", open: false),
        outside("outside-open", open: true),
        // Other open: the apps past the largest, with Quit, and system and other users.
        outside("outside-other", open: true, otherOpen: true),
        // The pointer on the bar's second part, its text under the bar; the free part's item held down.
        { var v = outside("bar-hover", open: false); v.pointsAt = 1; return v }(),
        .init(name: "bar-pressed", fixture: "v2-busy", presses: .room),
        // Lint short while the largest come to more than the outside part: they are scaled to fit.
        outside("outside-short", open: false, headroomMiB: 20000),
        // A 48 GiB Mac, the holds at three quarters, outside 27.4 GiB; two browsers mostly
        // compressed or in swap, the compressor holding 35.2 GiB in 14 GiB of RAM, 15 GiB in swap.
        .init(name: "compressed", fixture: "v2-busy", change: {
            edit(&$0, "mem") { $0.merge(["headroom_mib": 14070, "room_mib": 3584, "free_mib": 3584, "reserved_mib": 9344]) { $1 } }
            edit(&$0, "holds") { h in
                let (footprint, need, asked) = [3174: (2400, 3200, 8192), 1200: (900, 1536, 1536), 5000: (3750, 4608, 4608)][h["footprint_mib"] as? Int ?? 0]!
                h.merge(["footprint_mib": footprint, "need_mib": need, "asked_mib": asked]) { $1 }
                if h["target_mib"] != nil { h["target_mib"] = 2304 }
            }
        }, outside: true, compressed: true),
        // Three jobs, the outside and Docker blocks open: every colour of the bar.
        { var v = outside("palette", open: true); v.dockerOpen = true; return v }(),
        // 1.3 GiB short: the reserved part cut to free memory beside the reserve, in the warning tint.
        .init(name: "bar-shortfall", fixture: "v2-busy", change: {
            edit(&$0, "mem") { $0.merge(["headroom_mib": 10000, "room_mib": -1310, "free_mib": 0, "reserved_mib": 12492]) { $1 } }
        }),
        .init(name: "watch-observe", fixture: "v2-busy", change: {
            edit(&$0, "watch") { $0.merge(["mode": "observe", "level": "red", "protecting": false, "reason": "observe mode logs what it would stop and stops nothing"]) { $1 } }
        }),
        .init(name: "watch-nobody", fixture: "v2-busy", change: {
            edit(&$0, "holds") { $0["no_stop"] = true }
            edit(&$0, "watch") { w in
                w.merge(["level": "red", "protecting": false, "next_victim": "",
                         "reason": "a round can stop no running command: each is the oldest, still learning, never stopped or marked do-not-stop"]) { $1 }
            }
        }),
        // Idle, with this Mac's 48 GiB and 38.6 GiB outside coreslot: the reserve at 0, 25 and 60 %.
        reserve(0), reserve(25), reserve(60),
    ]

    /// A 48 GiB Mac with nothing running, as one read: 38.6 GiB used outside coreslot, the reserve at `pct`.
    private static func reserve(_ pct: Int64) -> Variant {
        let (machine, headroom, kept) = (Int64(49152), Int64(9619), 49152 * pct / 100)
        return .init(name: "reserve-\(pct)", fixture: "idle", change: { $0["mem"] = [
            "reserved_mib": 0, "free_mib": max(0, headroom - kept), "machine_mib": machine, "reserve_mib": kept, "reserve_pct": pct,
            "headroom_mib": headroom, "room_mib": headroom - kept, "outside_mib": machine - headroom, "outside_pct": (machine - headroom) * 100 / machine,
        ] })
    }

    /// The confirmations and a refusal, over the queue fixture. An alert draws only while it runs
    /// modally, so one may be named per launch, and it is shown after every other window.
    static let alerts = ["alert-stop", "alert-cancel", "alert-refused", "alert-start", "alert-quit", "alert-force-quit"]

    /// Settings over the queue; nil is launch at login as this copy finds it.
    static let settings: [String: LoginItem.State?] = [
        "settings": nil, "settings-on": .enabled, "settings-approval": .requiresApproval, "settings-off": .notRegistered,
    ]

    static let answer: Bool? = switch value("--answer", CommandLine.arguments) {
    case nil: nil
    case "yes": true
    case "no": false
    case let other?: fail("--answer takes yes or no, not \(other)")
    }

    static var askStop = value("--ask-stop", CommandLine.arguments)

    static func log(_ line: String) {
        FileHandle.standardError.write(Data("\(line)\n".utf8))
    }

    static func runIfAsked(_ args: [String]) -> Bool {
        guard let list = value("--present", args) else { return false }
        let fixtures = fixturesDirectory(args)
        let chosen = list == "all" ? variants.map(\.name) + ["icons", "chips"] + timelines + settings.keys.sorted() : list.split(separator: ",").map(String.init)
        if chosen.filter(alerts.contains).count > 1 { fail("name one of \(alerts.joined(separator: ", ")) per launch") }
        for name in chosen where !["icons", "chips"].contains(name) && !alerts.contains(name) && timeline(name) == nil && settings[name] == nil
            && !variants.contains(where: { [$0.name, "settings:\($0.name)"].contains(name) }) {
            fail("no variant \(name); the variants are \(variants.map(\.name).joined(separator: ", ")), icons, chips, \(alerts.joined(separator: ", ")), \(settings.keys.sorted().joined(separator: ", ")), timeline[-15m|-1h|-6h|-24h][:VARIANT] and all")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        switch value("--appearance", args) {
        case nil: break
        case "light": app.appearance = NSAppearance(named: .aqua)
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        case let other?: fail("--appearance takes light or dark, not \(other)")
        }
        Task {
            for (i, name) in chosen.enumerated() {
                if name == "icons" {
                    show(IconBoard(), kind: "icons", name: name, at: i)
                    continue
                }
                if name == "chips" {
                    show(ChipBoard(), kind: "chips", name: name, at: i)
                    continue
                }
                if alerts.contains(name) { continue }
                let over = variants.first { "settings:\($0.name)" == name }
                if settings[name] != nil || over != nil {
                    let store = Store(feed: feed(over ?? variants.first { $0.name == "queue" }!, fixtures: fixtures, live: false))
                    await store.readOnce()
                    show(SettingsView(store: store, loginItem: (settings[name] ?? nil).map { LoginItem(showing: $0) } ?? LoginItem()), kind: "settings", name: name, at: i)
                    continue
                }
                if let (range, variant, back) = timeline(name) {
                    let store = Store(feed: feed(variant, fixtures: fixtures, live: false))
                    await store.readOnce()
                    let end = back.map { store.now.addingTimeInterval(-$0) }
                    show(TimelineView(store: store, range: range, end: end).frame(width: 980, height: 760), kind: "timeline", name: name, at: i)
                    continue
                }
                let variant = variants.first { $0.name == name }!
                let store = Store(feed: feed(variant, fixtures: fixtures, live: false))
                store.hostNames = variant.hosts
                store.setVisible(.popover, true)
                await store.readOnce()
                // As the open popover scans, at once rather than 5 s on, over the made-up process table.
                await store.scanOutside()
                variant.seed?(store)
                let screen = variant.screenHeight.map { FixtureScreen(frame: CGRect(x: 0, y: 0, width: 1470, height: $0 + 37), visibleFrame: CGRect(x: 0, y: 0, width: 1470, height: $0)) }
                show(PopoverView(store: store, openTimeline: {}, screen: screen).environment(\.revealsRowActions, true).environment(\.opensByJob, variant.byJob)
                    .environment(\.opensOutside, variant.outside).environment(\.opensDocker, variant.dockerOpen)
                    .environment(\.opensOther, variant.otherOpen).environment(\.pointsAtBar, variant.pointsAt)
                    .environment(\.pressesLegend, variant.presses),
                     kind: "popover", name: name, at: i)
            }
            try? await Task.sleep(for: .milliseconds(500))
            if let name = chosen.first(where: alerts.contains) { return runAlert(name, fixtures: fixtures) }
            print("present-ready")
            fflush(stdout)
        }
        app.activate()
        app.run()
        return true
    }

    /// The feed of `--fixture NAME`, the whole app over one variant; nil without the flag.
    static func fixtureFeed(_ args: [String]) -> Feed? {
        guard let name = value("--fixture", args) else { return nil }
        guard let v = variants.first(where: { $0.name == name }) else {
            fail("no variant \(name); the variants are \(variants.map(\.name).joined(separator: ", "))")
        }
        return feed(v, fixtures: fixturesDirectory(args), live: true)
    }

    /// `--measure PHASE:SECONDS[,PHASE:SECONDS…]`, each PHASE `closed`, `popover` or `timeline`:
    /// the live app runs the phases in turn, then quits. For `popover` the popover's content, and
    /// for `timeline` the timeline window at 24 h, is open in an ordinary window above the others,
    /// in place of a person who opened it; `closed` opens nothing. Prints `measure pid <pid>`,
    /// `measure <phase> begins`, and at each phase's end its wall time and the CPU time of the app
    /// and of the `coreslot` runs it reaped, from `getrusage`, each as a share of one core.
    static func measureIfAsked(store: Store) {
        guard let list = value("--measure", CommandLine.arguments) else { return }
        let phases = list.split(separator: ",").map { item -> (String, Int) in
            let p = item.split(separator: ":")
            guard p.count == 2, ["closed", "popover", "timeline"].contains(String(p[0])), let s = Int(p[1]), s > 0 else {
                fail("--measure takes PHASE:SECONDS[,PHASE:SECONDS…], each PHASE closed, popover or timeline")
            }
            return (String(p[0]), s)
        }
        log("measure pid \(getpid())")
        Task {
            for (phase, seconds) in phases {
                let window: NSWindow? = switch phase {
                case "popover":
                    measured(PopoverView(store: store, openTimeline: {}).background(WindowVisibility { store.setVisible(.popover, $0) }))
                case "timeline":
                    measured(TimelineView(store: store, range: .day).frame(width: 980, height: 760)
                        .background(WindowVisibility { store.setVisible(.timeline, $0) }))
                default: nil
                }
                let (me, children, from) = (cpu(RUSAGE_SELF), cpu(RUSAGE_CHILDREN), ContinuousClock.now)
                log("measure \(phase) begins")
                try? await Task.sleep(for: .seconds(seconds))
                let d = (ContinuousClock.now - from).components
                let wall = Double(d.seconds) + Double(d.attoseconds) / 1e18
                let (a, c) = (cpu(RUSAGE_SELF) - me, cpu(RUSAGE_CHILDREN) - children)
                log(String(format: "measure %@ %.1f s: app %.2f s cpu, %.3f %% of a core; children %.2f s cpu, %.3f %% of a core",
                           phase, wall, a, 100 * a / wall, c, 100 * c / wall))
                window?.close()
            }
            NSApp.terminate(nil)
        }
    }

    private static func measured(_ view: some View) -> NSWindow {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        // Above the others, as the menu bar's panel is, so it stays on screen.
        window.level = .floating
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        window.setFrameTopLeftPoint(NSPoint(x: screen.minX + 40, y: screen.maxY - 40))
        window.orderFrontRegardless()
        return window
    }

    /// User and system CPU seconds of `who`.
    private static func cpu(_ who: Int32) -> Double {
        var u = rusage()
        getrusage(who, &u)
        let s = { (t: timeval) in Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    /// What `all` shows of the timeline: each range over the queue, and the record looking off.
    static let timelines = [
        "timeline-15m", "timeline-1h", "timeline-6h", "timeline-24h", "timeline:record-off",
        "timeline-15m:night", "timeline-1h:night", "timeline-6h:night", "timeline-24h:night", "timeline-1h:record-off-night",
    ]

    /// `timeline[-RANGE][:VARIANT][@SECONDS]`; nil for any other name.
    private static func timeline(_ name: String) -> (Series.Range, Variant, TimeInterval?)? {
        guard name.hasPrefix("timeline") else { return nil }
        let at = name.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let parts = at[0].dropFirst("timeline".count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let ranges: [String: Series.Range] = ["": .quarterHour, "-15m": .quarterHour, "-1h": .hour, "-6h": .sixHours, "-24h": .day]
        guard let range = ranges[String(parts.first ?? "")] else { return nil }
        let back = at.count > 1 ? TimeInterval(at[1]) : nil
        if at.count > 1 && back == nil { return nil }
        let variant = parts.count > 1 ? String(parts[1]) : "queue"
        return variants.first { $0.name == variant }.map { (range, $0, back) }
    }

    private static var windows: [NSWindow] = []

    private static func show(_ view: some View, kind: String, name: String, at index: Int) {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        host.sceneBridgingOptions = [.toolbars]
        let window = NSWindow(contentViewController: host)
        window.styleMask = kind == "timeline" ? [.titled, .closable, .resizable] : [.titled, .closable]
        window.title = "\(kind) · \(name)"
        window.isReleasedWhenClosed = false
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let columns = max(1, Int(screen.width / 430))
        window.setFrameTopLeftPoint(NSPoint(
            x: screen.minX + CGFloat(index % columns) * 430, y: screen.maxY - CGFloat(index / columns % 8) * 40))
        window.orderFrontRegardless()
        windows.append(window)
        print("present-window \(kind) \(name) \(window.windowNumber)")
        fflush(stdout)
    }

    /// Runs the alert modally until it is answered; its number and `present-ready` are printed
    /// once it is on screen.
    private static func runAlert(_ name: String, fixtures: URL) {
        guard let doc = try? StatusDocument.decode(Data(contentsOf: fixtures.appending(path: "status-queue.json"))),
              let hold = doc.holds.first(where: { $0.stoppable == true }), let ticket = doc.tickets.first
        else { fail("cannot read status-queue.json in \(fixtures.path)") }
        let args = ["coreslot", "run", "--restart=yes", "--label", "build\u{202E}gpj.exe", "--", "make", "test\u{2028}all"]
        let alert = switch name {
        case "alert-start":
            // The busy fixture's head, while its quiet job runs.
            if let busy = try? StatusDocument.decode(Data(contentsOf: fixtures.appending(path: "status-v2-busy.json"))), let head = busy.tickets.first {
                Confirm.make(StartNowAlert.alert(head, mem: busy.mem, holds: busy.holds))
            } else { fail("cannot read status-v2-busy.json in \(fixtures.path)") }
        case "alert-stop":
            Confirm.make(AlertText.stop(hold, pid: pid_t(hold.pid), facts: ProcessFacts(
                executable: FixtureInspector.root, startSeconds: 0, arguments: args)))
        case "alert-cancel": Confirm.make(AlertText.cancel(ticket))
        case "alert-quit", "alert-force-quit":
            // Docker Desktop's, beside a container job and three containers; the browser's second alert.
            if let v2 = try? StatusDocument.decode(Data(contentsOf: fixtures.appending(path: "status-v2-docker.json"))),
               let list = OutsideScan(table: FixtureProcesses(), apps: { fixtureApps }).scan(holds: v2.holds, tickets: v2.tickets, dockerVMPresent: true),
               let docker = list.rows.first(where: \.isDocker), let browser = list.rows.first {
                Confirm.make(name == "alert-quit" ? OutsideList.quitAlert(docker, holds: v2.holds, containers: 3, vmMiB: 16494) : OutsideList.forceQuitAlert(browser))
            } else { fail("cannot read status-v2-docker.json in \(fixtures.path)") }
        default: Confirm.make(AlertText.refusal(.refused(""))!.alert)
        }
        // The modal loop runs inside this task, so the main queue waits; a timer of its mode does not.
        // The window on screen is not `alert.window` but one the system draws for it: this
        // process's only window on screen.
        RunLoop.main.add(Timer(timeInterval: 0.5, repeats: false) { _ in
            let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let number = shown.first { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }?[kCGWindowNumber as String] as? Int ?? 0
            print("present-window alert \(name) \(number)")
            print("present-ready")
            fflush(stdout)
        }, forMode: .modalPanel)
        alert.runModal()
    }

    /// A variant's readings: `status` and `report` answer from the fixture, nothing else runs.
    private static func feed(_ v: Variant, fixtures: URL, live: Bool) -> Feed {
        let original: Data
        do { original = try Data(contentsOf: fixtures.appending(path: "status-\(v.fixture).json")) } catch {
            fail("cannot read the fixture status-\(v.fixture).json in \(fixtures.path): \(error)")
        }
        var stdout = original
        if let change = v.change, var raw = (try? JSONSerialization.jsonObject(with: original)) as? [String: Any] {
            change(&raw)
            stdout = (try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])) ?? original
        }
        let status = v.result?(stdout) ?? RunResult(exitCode: 0, stdout: stdout)
        let report = RunResult(exitCode: 0, stdout: (try? Data(contentsOf: fixtures.appending(path: "report.json"))) ?? Data())
        var telemetry = fixtures.appending(path: "telemetry-\(v.telemetry)", directoryHint: .isDirectory)
        let then = newest(status: original, telemetry: telemetry)
        if v.night { telemetry = night(before: then) }
        let launched = Date()
        let found = v.name != "not-found"
        let dockerAnswer: RunResult = {
            guard let change = v.docker, let data = try? Data(contentsOf: fixtures.appending(path: "docker-ok.json")),
                  var raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return RunResult(exitCode: 64) }
            change(&raw)
            return RunResult(exitCode: 0, stdout: (try? JSONSerialization.data(withJSONObject: raw)) ?? data)
        }()
        let runner = Runner { _, args, _, _ -> RunResult in
            switch args.first {
            case "status" where args.contains("--docker"): return dockerAnswer
            case "status": return status
            case "report": return report
            case "version": return RunResult(exitCode: 0, stdout: Data("coreslot \(v.version.isDevelopment ? "0.0.0" : "\(v.version)") (protocol formats: 2)".utf8))
            case "-o": // ssh: the host, then the remote string, last
                let host = args.dropLast().last ?? ""
                if host == "test-host" { return RunResult(exitCode: 255, stderr: Data("ssh: connect to host test-host port 22: Connection refused\n".utf8)) }
                if host == "lab-host" { return RunResult(exitCode: 255, stderr: Data("lab-host: Permission denied (publickey,password).\n".utf8)) }
                if args.last == RemoteProcesses.command { return RunResult(exitCode: 0, stdout: Data(remotePS.utf8)) }
                return args.last?.hasSuffix(" status --json") == true ? status : RunResult(exitCode: 0)
            default: return RunResult(exitCode: 64)
            }
        }
        // A fixture's moment is its newest time; `--present` stays there, `--fixture` moves on.
        let clock: @Sendable () -> Date
        if live {
            clock = { then.addingTimeInterval(Date().timeIntervalSince(launched)) }
        } else {
            clock = { then }
        }
        // The runner is a fake: the binary only has to exist, so it is this presenter itself, never run.
        return Feed(
            find: { _ in found ? Bundle.main.executableURL : nil }, runner: runner, stateDir: telemetry, clock: clock, record: v.record,
            inspector: FixtureInspector(readable: v.readable), signal: { _, _ in EPERM },
            processTable: FixtureProcesses(compressed: v.compressed), apps: { fixtureApps })
    }

    /// Two hours of made-up record before `then`, written under the temporary directory, never a
    /// state directory: runs of three labels with waits and their reasons, a watchdog stop and its
    /// restart, a run that went on after its timeout, a six-minute silence and a failed reading.
    private nonisolated static func night(before then: Date) -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "coreslot-present-night-\(getpid())", directoryHint: .isDirectory)
        for sub in ["telemetry", "log"] {
            try? FileManager.default.createDirectory(at: dir.appending(path: sub), withIntermediateDirectories: true)
        }
        let end = Int64(then.timeIntervalSince1970), start = end - 7200
        let labels = ["demo:build", "demo:test", "demo:lint"], peaks: [Int64] = [2600, 1500, 700]
        typealias Run = (k: Int, attempt: Int64, arrival: Int64, admitted: Int64, end: Int64)
        var runs: [Run] = []
        for k in 0..<15 {
            let arrival = start + 300 + Int64(k) * 440, wait = Int64(k % 3) * 50, ran = 200 + Int64(k % 4) * 70
            runs.append((k, 1, arrival, arrival + wait, arrival + wait + ran))
            if k == 5 { runs.append((k, 2, arrival + wait + ran + 3, arrival + wait + ran + 48, arrival + wait + ran + 308)) }
        }
        let ns = { (s: Int64) in s * 1_000_000_000 }
        var events: [String] = [], log: [String] = []
        for r in runs {
            let (label, peak, id) = (labels[r.k % 3], peaks[r.k % 3], "night-\(r.k)")
            var n = 0
            let line = { (t: Int64, e: String, extra: String) -> String in
                n += 1
                return #"{"v":1,"e":"\#(e)","run":"\#(id)","attempt":\#(r.attempt),"n":\#(n),"time_ns":\#(ns(t)),"label":"\#(label)"\#(extra)}"#
            }
            events.append(line(r.arrival, "enqueue", #","ticket":"t-\#(id)-\#(r.attempt)","typical_s":300,"real_memory":false,"need_mib":\#(peak)"#))
            let reason = r.attempt > 1 ? "restart_calm" : r.k % 2 == 0 ? "room_short" : "behind_head"
            for t in stride(from: r.arrival, to: r.admitted, by: 30) {
                events.append(line(t, "waiting", #","reason":"\#(reason)","room_mib":400"#))
            }
            events.append(line(r.admitted, "admitted", #","hold":"h-\#(id)-\#(r.attempt)""#))
            let stopped = r.k == 5 && r.attempt == 1, timedOut = r.k == 9
            let record = #"{"time_ns":\#(ns(r.arrival)),"label":"\#(label)","waited_s":\#(r.admitted - r.arrival),"ran_s":\#(r.end - r.admitted),"mem_peak_kib":\#(peak * 1024),"exit":\#(stopped ? 137 : 0),"fail_open":"\#(timedOut ? "timeout" : "")""#
            log.append(record + (stopped ? #","stops":1}"# : "}"))
            let marks = stopped ? #","stopped_by":"watchdog_red","signal":"KILL""# : timedOut ? #","fail_open":"timeout""# : ""
            events.append(line(r.end, "ended", #","hold":"h-\#(id)-\#(r.attempt)","record":\#(record)}\#(marks)"#))
        }
        events.append(#"{"v":1,"e":"memory","time_ns":\#(ns(end - 10)),"top":[{"name":"proc-1","footprint_mib":4885},{"name":"proc-2","footprint_mib":1508},{"name":"proc-3","footprint_mib":1323}],"vm":{"name":"proc-vm","footprint_mib":2210}}"#)
        var samples: [String] = []
        for t in stride(from: start, through: end, by: 2) where !(end - 4800..<end - 4440).contains(t) {
            if t == end - 3000 {
                samples.append(#"{"v":1,"time_ns":\#(ns(t)),"headroom_ok":false,"headroom_mib":0,"reserve_mib":256,"room_mib":0,"jobs":[]}"#)
                continue
            }
            let live = runs.filter { $0.admitted <= t && t < $0.end }
            let jobs = live.map { r -> (String, String, Int64, Int64) in
                let peak = peaks[r.k % 3]
                return ("h-night-\(r.k)-\(r.attempt)", labels[r.k % 3], peak * min(120, t - r.admitted) / 120, peak)
            }
            let outside = 6200 + Int64(800 * sin(Double(t) / 900))
            let held = jobs.reduce(0) { $0 + $1.2 }, growth = jobs.reduce(0) { $0 + $1.3 - $1.2 }
            let headroom = 16384 - outside - held
            let list = jobs.map { #"{"hold":"\#($0.0)","label":"\#($0.1)","footprint_mib":\#($0.2)}"# }.joined(separator: ",")
            samples.append(#"{"v":1,"time_ns":\#(ns(t)),"headroom_ok":true,"headroom_mib":\#(headroom),"reserve_mib":256,"room_mib":\#(headroom - 256 - growth),"jobs":[\#(list)]}"#)
        }
        for (file, lines) in [("telemetry/samples.jsonl", samples), ("telemetry/events.jsonl", events), ("log/runs.jsonl", log)] {
            try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dir.appending(path: file))
        }
        return dir
    }

    /// The fixture's newest moment: its last line, or when its status document was read.
    private static func newest(status: Data, telemetry: URL) -> Date {
        var ns: Double = 0
        if let doc = try? StatusDocument.decode(status) {
            for h in doc.holds { ns = max(ns, Double(h.startNS) + h.heldForS * 1e9) }
            for t in doc.tickets { ns = max(ns, Double(t.createdNS) + t.waitedS * 1e9) }
            let top = (try? JSONSerialization.jsonObject(with: status)) as? [String: Any] // the app decodes no `reconciled_ns`
            ns = max(ns, (top?["reconciled_ns"] as? NSNumber)?.doubleValue ?? 0)
        }
        for log in ["telemetry/samples.jsonl", "telemetry/events.jsonl", "log/runs.jsonl"] {
            let text = (try? String(contentsOf: telemetry.appending(path: log), encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") {
                let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
                if let t = (o?["time_ns"] as? NSNumber)?.doubleValue { ns = max(ns, t) }
            }
        }
        return Date(timeIntervalSince1970: ns / 1e9)
    }

    private static func fixturesDirectory(_ args: [String]) -> URL {
        if let dir = value("--fixtures-dir", args) { return URL(filePath: dir, directoryHint: .isDirectory) }
        var dir = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        while let d = dir, d.path != "/" {
            if FileManager.default.fileExists(atPath: d.appending(path: "Package.swift").path) {
                return d.appending(path: "Tests/CoreslotKitTests/Fixtures", directoryHint: .isDirectory)
            }
            dir = d.deletingLastPathComponent()
        }
        fail("no Package.swift above the executable; pass --fixtures-dir DIR")
    }

    private static func value(_ flag: String, _ args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag) else { return nil }
        guard i + 1 < args.count else { fail("\(flag) needs a value") }
        return args[i + 1]
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("coreslot-menubar: \(message)\n".utf8))
        exit(64)
    }

    private static let exit3: @Sendable (Data) -> RunResult = { RunResult(exitCode: 3, stdout: $0) }

    /// Twelve containers in Docker's answer.
    private static let twelve: @Sendable (inout [String: Any]) -> Void = { raw in
        edit(&raw, "docker") { d in
            d["containers"] = (1...12).map { ["id": String(format: "%064x", $0), "name": "service-\($0)-1", "image": "registry/service-\($0):1.\($0)", "project": "shop", "usage_mib": $0 * 90, "limit_mib": 16009] as [String: Any] }
        }
    }

    private static func level(_ level: String) -> @Sendable (inout [String: Any]) -> Void {
        { edit(&$0, "watch") { $0["level"] = level; $0["learning"] = 0 } }
    }

    /// The outside block, closed or open, over a made-up process table, against lint's 3.2 GiB
    /// short, with `headroomMiB`; one app asked to quit 3 s ago and one 12 s ago, so "Quitting…" and
    /// "Force Quit…" show.
    private static func outside(_ name: String, open: Bool, otherOpen: Bool = false, headroomMiB: Int? = nil) -> Variant {
        .init(name: name, fixture: "v2-busy", change: { raw in
            custom(&raw)
            edit(&raw, "tickets") { if $0["label"] as? String == "lint@web-app" { $0["need_mib"] = 8000 } }
            if let headroomMiB { edit(&raw, "mem") { $0["headroom_mib"] = headroomMiB } }
        }, docker: { _ in }, seed: { s in
            for (name, ago) in [("Team Chat", 3.0), ("Code Studio", 12.0)] {
                guard let row = s.outside?.rows.first(where: { $0.name == name }) else { continue }
                _ = s.quitting.quit(row.app, alert: OutsideList.quitAlert(row, holds: [], containers: 0, vmMiB: nil), now: s.now.addingTimeInterval(-ago)) { _ in true }
            }
        }, outside: open, otherOpen: otherOpen)
    }

    /// A 0.17 reading's reserve, 16 % of the machine, from an older fixture's: what it no longer
    /// keeps is free, so coreslot's reserved part stays as it was.
    private nonisolated static func custom(_ raw: inout [String: Any]) {
        edit(&raw, "mem") { m in
            guard let machine = m["machine_mib"] as? Int, let old = m["reserve_mib"] as? Int, let room = m["room_mib"] as? Int, let free = m["free_mib"] as? Int else { return }
            let kept = machine * 16 / 100
            (m["reserve_pct"], m["reserve_mib"], m["room_mib"], m["free_mib"]) = (16, kept, room + old - kept, free + old - kept)
        }
    }

    /// Edits the object at `key`, or each object of the array at `key`.
    private nonisolated static func edit(_ raw: inout [String: Any], _ key: String, _ change: (inout [String: Any]) -> Void) {
        if var o = raw[key] as? [String: Any] {
            change(&o)
            raw[key] = o
        } else if var a = raw[key] as? [[String: Any]] {
            for i in a.indices { change(&a[i]) }
            raw[key] = a
        }
    }

    /// Six running and `tickets` waiting rows, more than the popover shows without scrolling.
    private nonisolated static func many(_ raw: inout [String: Any], tickets count: Int = 7) {
        let holds = raw["holds"] as! [[String: Any]], tickets = raw["tickets"] as! [[String: Any]]
        let base = holds[1]
        raw["holds"] = (0..<6).map { i -> [String: Any] in
            var h = base
            h["name"] = "0179450810285104000\(i)-0000092760-000004-demo_job\(i)"
            h["label"] = "demo:job\(i)"
            h["footprint_mib"] = 200 + i * 150
            h["need_mib"] = 400 + i * 150
            h["typical_s"] = 60 * (i + 1)
            h["left_s"] = i == 2 ? 0 : 30 * (i + 1)
            h["held_for_s"] = 30.0 * Double(i + 1)
            h["stoppable"] = i % 2 == 0
            return h
        }
        raw["tickets"] = (0..<count).map { i -> [String: Any] in
            var t = tickets[0]
            let id = String(format: "017945081028584340%02d-0000092767-000001", i)
            t["name"] = "\(id)-demo_next\(i)"
            t["id"] = id
            t["label"] = "demo:next\(i)"
            t["position"] = i + 1
            t["waited_s"] = Double(max(0, 90 - i * 10))
            t["expected_wait_s"] = i == 0 ? 120 : NSNull()
            return t
        }
        edit(&raw, "mem") { $0["reserved_mib"] = 4650; $0["room_mib"] = 0; $0["free_mib"] = 0 }
    }
}

/// A fixture's pids are not this machine's: every hold reads as a process running the root
/// directory, which no check accepts, so nothing is ever signalled; or, unreadable, as none.
/// The outside list's apps over `FixtureProcesses`, with made-up names: quitting one only says so.
private let fixtureApps = [
    FixtureApp(2100, "Example Browser"), FixtureApp(2200, "Code Studio"), FixtureApp(2210, "Preview Helper"), FixtureApp(2300, "Team Chat"),
    FixtureApp(2400, "Shell Window"), FixtureApp(2500, "Docker Desktop", bundle: OutsideScan.dockerBundle, regular: false),
    FixtureApp(2600, "Finder", bundle: "com.apple.finder"), FixtureApp(2700, "Menu Helper", regular: false), FixtureApp(2900, "Other Browser"),
]

private final class FixtureApp: RunningApp, Sendable {
    let processIdentifier: pid_t
    let localizedName: String?
    let bundleIdentifier: String?
    let isRegular: Bool
    let isTerminated = false

    init(_ pid: pid_t, _ name: String, bundle: String? = nil, regular: Bool = true) {
        (processIdentifier, localizedName, bundleIdentifier, isRegular) = (pid, name, bundle, regular)
    }

    func terminate() -> Bool { said("quit") }
    func forceTerminate() -> Bool { said("force quit") }

    private func said(_ what: String) -> Bool {
        FileHandle.standardError.write(Data("fixture app \(localizedName ?? "") asked to \(what); nothing quits\n".utf8))
        return false
    }
}

/// What `ps` answers on build-host: made-up apps, their helpers, the busy fixture's jobs under a
/// shell, the person's command-line tools and the system's. No real process is read.
private let remotePS = """
501
    1     0     0  12000 /sbin/launchd
  300     1     0 180000 /usr/libexec/kernel_service
  310     1   501  60000 /System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager
 1000     1   501 900000 /Applications/Example Browser.app/Contents/MacOS/Example Browser
 1001  1000   501 1400000 /Applications/Example Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
 1002  1000   501 700000 /Applications/Example Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
 1100     1   501 1100000 /Applications/Code Studio.app/Contents/MacOS/Code Studio
 1101  1100   501 500000 /Applications/Code Studio.app/Contents/Frameworks/Code Studio Helper.app/Contents/MacOS/Code Studio Helper
 1200     1   501 650000 /Applications/Team Chat.app/Contents/MacOS/Team Chat
 1300     1   501 300000 /System/Applications/Notes.app/Contents/MacOS/Notes
 1400     1   501 220000 /System/Applications/Calendar.app/Contents/MacOS/Calendar
 1500     1   501 150000 /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal
 1501  1500   501  20000 /bin/zsh
41001  1501   501 3200000 /opt/homebrew/bin/coreslot
41002  1501   501 1200000 /opt/homebrew/bin/coreslot
41003  1501   501 5000000 /opt/homebrew/bin/coreslot
 1600     1   501 400000 /opt/homebrew/bin/node
 1601     1   501 250000 /usr/bin/python3
"""

/// A made-up process table: the busy fixture's jobs under the shell window's coalition, Docker
/// Desktop with its VM, and the person's other processes, all in RAM. `compressed`: the
/// `compressed` variant's Mac instead, each process's footprint less its RAM compressed. No real process or figure is read.
private struct FixtureProcesses: ProcessTable {
    var compressed = false

    func list() -> [ProcessEntry]? {
        let me = getuid()
        let q = { (pid: Int32, ppid: Int32, coalition: UInt64?, mib: Int64, name: String, ram: Int64?) in
            ProcessEntry(pid: pid, ppid: ppid, uid: me, name: name, coalition: coalition, footprint: mib << 20, resident: (ram ?? mib) << 20,
                         compressed: (mib - (ram ?? mib)) << 20)
        }
        if compressed {
            return [
                q(2100, 1, 21, 17000, "Example Browser", 3000), q(2900, 1, 29, 16000, "Other Browser", 6000), q(2200, 1, 22, 2700, "Code Studio", 2200),
                q(2300, 1, 23, 1100, "Team Chat", 800), q(2600, 1, 26, 250, "Finder", 200), q(2801, 1, 28, 1500, "node", 1000),
            ]
        }
        let p = { (pid: Int32, ppid: Int32, coalition: UInt64?, mib: Int64, name: String) in q(pid, ppid, coalition, mib, name, nil) }
        return [
            p(2100, 1, 21, 1200, "Example Browser"), p(2101, 2100, 21, 800, "Helper"), p(2102, 2100, 21, 600, "Helper"), p(2103, 2100, 21, 400, "Helper"),
            p(2200, 1, 22, 900, "Code Studio"), p(2210, 2200, 22, 200, "Preview Helper"), p(2300, 1, 23, 700, "Team Chat"),
            p(2400, 1, 24, 120, "Shell Window"), p(2401, 2400, 24, 30, "zsh"),
            p(41001, 2401, 24, 3174, "coreslot"), p(41002, 2401, 24, 1200, "coreslot"), p(41003, 2401, 24, 5000, "coreslot"),
            p(41010, 2401, 24, 15, "coreslot"), p(41011, 2401, 24, 15, "coreslot"), p(41012, 2401, 24, 15, "coreslot"),
            p(2500, 1, 25, 200, "Docker Desktop"), p(2510, 2500, 25, 300, "com.docker.backend"),
            p(2520, 2510, 25, 16494, "com.apple.Virtualization.VirtualMachine"),
            p(2600, 1, 26, 120, "Finder"), p(2700, 1, 27, 40, "Menu Helper"),
            p(2801, 1, 28, 300, "node"), p(2802, 1, 29, 200, "node"), p(2803, 1, 30, 150, "node"), p(2804, 1, 31, 400, "language-server"),
            p(2805, 1, 32, 250, "python3"), p(2806, 1, 33, 20, "git"), p(2807, 1, 34, 10, "ssh-agent"),
            ProcessEntry(pid: 1, ppid: 0, uid: 0, name: "launchd", coalition: nil, footprint: 0),
        ]
    }

    func memory() -> SystemMemory {
        SystemMemory(compressor: .init(occupiedMiB: compressed ? 14336 : 0, storedMiB: compressed ? 36045 : 0), swapMiB: compressed ? 15360 : 0)
    }
}

private struct FixtureScreen: ScreenFrames {
    let frame: CGRect
    let visibleFrame: CGRect
}

private struct FixtureInspector: ProcessInspector {
    static let root = FileID(URL(filePath: "/"))!
    let readable: Bool

    func facts(_ pid: pid_t) -> ProcessFacts? {
        readable ? ProcessFacts(executable: Self.root, startSeconds: 0, arguments: ["coreslot"]) : nil
    }
}

/// Every state of the menu bar icon, at its size and enlarged.
private struct IconBoard: View {
    private let states: [(String, IconState)] = [
        ("idle", .idle), ("running 0", .running(fill: 0)), ("running 1", .running(fill: 1)),
        ("running 2", .running(fill: 2)), ("running 3", .running(fill: 3)), ("running 4", .running(fill: 4)),
        ("waiting 0", .waiting(fill: 0)), ("waiting 2", .waiting(fill: 2)), ("waiting 4", .waiting(fill: 4)),
        ("pressure", .pressure), ("unavailable", .unavailable),
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(states, id: \.0) { name, state in
                GridRow {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Image(nsImage: MenuBarIcon.image(for: state))
                    Image(nsImage: MenuBarIcon.image(for: state)).resizable().interpolation(.high).frame(width: 72, height: 72)
                }
            }
        }
        .padding(20)
    }
}

/// Every waiting row's chip as the queue builds it: each reason the app knows, the quiet window's
/// from a quiet hold, and a code it does not know.
private struct ChipBoard: View {
    private let chips: [(String, (text: String, tone: ReasonTone?)?)] = [
        ("room_short", .init(reason: "room_short", roomMiB: 2048)), ("behind_head", .init(reason: "behind_head")),
        ("behind_head too_long", .init(reason: "behind_head", noPass: "too_long")), ("behind_ticket", .init(reason: "behind_ticket")),
        ("section_busy", .init(reason: "section_busy")), ("watch_level", .init(reason: "watch_level")),
        ("watch_spacing", .init(reason: "watch_spacing")), ("restart_calm", .init(reason: "restart_calm")),
        ("quiet, no quiet hold", .init(reason: "quiet")), ("idle_growing", .init(reason: "idle_growing")),
        ("unknown", .init(reason: "vm_room_short")),
    ].map { (name: String, w: EventLine.Waiting) in (name, WaitingRow.chip(w, needMiB: 12186, realMemory: false, ageS: 0, quiet: nil)) }
        + [("quiet hold", WaitingRow.chip(nil, needMiB: 0, realMemory: false, ageS: 0, quiet: "Waits for check to end (quiet window)"))]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(chips, id: \.0) { name, chip in
                GridRow {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    if let chip { ChipView(text: chip.text, tone: chip.tone, hover: nil) }
                }
            }
        }
        .padding(20)
    }
}
#endif
