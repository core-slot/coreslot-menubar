import AppKit
import CoreslotKit
import Observation

/// The places that show the live view; while any is visible the view is at most 2 s behind.
enum Surface: Hashable { case popover, timeline }

/// Where readings come from: the `coreslot` found on this machine, or, in a debug build, a fixture.
struct Feed: Sendable {
    /// Where the `coreslot` to use is now: the one chosen in Settings, when given, alone; else the one found.
    let find: @Sendable (_ chosen: URL?) -> URL?
    let runner: Runner
    #if DEBUG
    /// Fixtures only: the record read here instead of at the document's `state_dir`, the
    /// fixture's clock, and the record's state as the variant names it.
    var stateDir: URL? = nil
    var clock: @Sendable () -> Date = { Date() }
    var record: RecordState? = nil
    #else
    let stateDir: URL? = nil, record: RecordState? = nil
    func clock() -> Date { Date() }
    #endif
    var inspector: any ProcessInspector = DarwinProcessInspector()
    /// Sends a signal; 0 or the errno.
    var signal: @Sendable (pid_t, Int32) -> Int32 = { kill($0, $1) == 0 ? 0 : errno }
    /// The choices made in Settings are kept in the app's defaults; a fixture keeps none.
    var keepsChoices = false
    /// What the outside list is built from: the process table, and the session's apps. Only
    /// `live` reads the real ones; by default nothing is listed, so no test can reach them. Both
    /// are read off the main actor.
    var processTable: any ProcessTable = NoProcesses()
    var apps: @Sendable () -> [any RunningApp] = { [] }
    /// The `ssh` that reads and acts on other machines.
    var ssh = URL(filePath: "/usr/bin/ssh")

    static let live = Feed(
        find: { chosen in
            chosen.map { Locate.find(override: $0, directories: [], path: nil) }
                ?? Locate.find(override: nil, directories: Locate.standardDirectories, path: ProcessInfo.processInfo.environment["PATH"])
        },
        runner: .process, keepsChoices: true, processTable: DarwinProcessTable(), apps: { NSWorkspace.shared.runningApplications })
}

private struct NoProcesses: ProcessTable {
    func list() -> [ProcessEntry]? { [] }
}

/// The one store the views lay out. `CoreslotKit` decides; this only keeps what it says.
@MainActor @Observable
final class Store {
    private(set) var reading: StatusReading?
    /// When `reading` was taken, by `feed.clock`.
    private(set) var readAt: Date?
    private(set) var binary: CoreslotBinary?
    private(set) var record = RecordSnapshot()
    private(set) var recordState: RecordState = .unknown
    private(set) var report: Report?
    /// The last `status --docker` reading; nil until one is taken. Draw `dockerShown`.
    private(set) var docker: DockerReading?
    /// When `docker` was asked for.
    private(set) var dockerAt: Date?
    private(set) var labelColors = LabelColors()
    /// Holds whose process the app could not read: no stop button, and the quiet line says so.
    /// Only the popover shows it, so it is read only while the popover is visible.
    private(set) var unchecked: Set<String> = []
    /// Chosen in Settings: another `coreslot` than the one found.
    private(set) var chosenBinary: URL?
    /// Chosen in Settings, for development: a state directory of its own, passed to every
    /// `coreslot` the app runs as `CORESLOT_STATE_DIR`.
    private(set) var chosenStateDir: URL?
    /// Reserves asked with `trim --to` that no reading shows yet, by hold name; only the actions
    /// and the readings change them.
    var reserves: [String: ReserveAsk] = [:]
    /// The reserve field open on a row; at most one is.
    var editing: ReserveEdit?
    /// A move sent, and the tickets asked to start, until a reading settles them.
    var moving: Move?
    var starting: Set<String> = []
    /// The waiting row being dragged, and the gap under the pointer: an insertion line there, or
    /// the "Start now" zone (`start`).
    var drag: (id: String, gap: Int?, start: Bool)?
    /// The watchdog's mode asked for, until a reading follows the call.
    var watchAsked: WatchAsk?
    /// The share of this Mac kept free for the person, from the last reading that gave it; kept
    /// while a reading has no `mem`, nil from a coreslot older than `coreslot memory <pct>%`.
    var reservePct: Int?
    /// What the slider asks for, shown in place of the reading's figure until a reading shows the
    /// value written, or the write is refused; the write in flight and the last value written.
    var reserveAsked: Int?
    var reserveWriting = false
    @ObservationIgnored var reserveSent: Int?
    @ObservationIgnored var reserveWrite: Task<Void, Never>?
    /// Chosen in Settings, off by default: the count of waiting jobs beside the glyph.
    var showsWaitingCount: Bool {
        didSet { defaults?.set(showsWaitingCount, forKey: Self.countKey) }
    }
    /// Why the last action failed, said under the lists until `until`.
    var failure: (text: String, until: Date)?
    /// The outside list's last scan; `outsideUnread` when the process table could not be listed.
    var outside: OutsideList?
    var outsideUnread = false
    /// Scans every 5 s while the popover is open, and only then (`scanWhileOpen`).
    @ObservationIgnored var outsideLoop: Task<Void, Never>?
    /// The apps asked to quit: "Quitting…", then "Force Quit…".
    var quitting = Quitting()
    /// Chosen in Settings: the `ssh` hosts shown under Machines, as typed; none by default.
    var hostNames: [String] {
        didSet {
            defaults?.set(hostNames, forKey: Self.hostsKey)
            hostReader.set(hosts: hostNames)
        }
    }
    /// The machine whose detail the popover shows; nil for this Mac.
    var shownHost: String? { didSet { hostReader.shown = shownHost } }
    /// Asks before an action: a standard alert; a test answers instead.
    @ObservationIgnored var ask: @MainActor (_ title: String, _ message: String, _ confirm: String) -> Bool = Confirm.ask

    @ObservationIgnored let feed: Feed
    let hostReader: HostReader
    @ObservationIgnored private let reader = RecordReader()
    @ObservationIgnored private var source: StatusSource?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var visible: Set<Surface> = []
    @ObservationIgnored private var lastSample: Date?
    @ObservationIgnored private var holdLiveSince: Date?
    @ObservationIgnored private var reportAt: Date?
    @ObservationIgnored private var reportTask: Task<Void, Never>?
    @ObservationIgnored private var dockerTask: Task<Void, Never>?
    /// Asks for `status --docker` at most once in 30 s, and only while a surface is visible.
    @ObservationIgnored private var dockerSource: DockerSource?
    /// One confirmation at a time.
    @ObservationIgnored private var acting = false
    /// Counts the restarts a new choice in Settings makes; what an older loop brings is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var transitions = LogTransitions()

    private static let binaryKey = "coreslot", stateDirKey = "stateDirectory", countKey = "showWaitingCount", hostsKey = "machines"

    init(feed: Feed) {
        self.feed = feed
        let defaults = feed.keepsChoices ? UserDefaults.standard : nil
        chosenBinary = defaults?.url(forKey: Self.binaryKey)
        chosenStateDir = defaults?.url(forKey: Self.stateDirKey)
        showsWaitingCount = defaults?.bool(forKey: Self.countKey) ?? false
        hostNames = defaults?.stringArray(forKey: Self.hostsKey) ?? []
        hostReader = HostReader(feed: feed)
        hostReader.set(hosts: hostNames)
    }

    private var defaults: UserDefaults? { feed.keepsChoices ? .standard : nil }

    /// The feed's runner, with the chosen state directory laid over each run's environment.
    private var runner: Runner {
        guard let dir = chosenStateDir else { return feed.runner }
        let (base, extra) = (feed.runner, ["CORESLOT_STATE_DIR": dir.path])
        return Runner { await base.run($0, $1, environment: ($2 ?? [:]).merging(extra) { $1 }, timeout: $3) }
    }

    /// Another `coreslot`, or nil for the one found; the app starts over with it.
    func choose(binary url: URL?) {
        chosenBinary = url
        defaults?.set(url, forKey: Self.binaryKey)
        Log.settings.say("coreslot chosen: \(url?.path ?? "the one found")")
        restart()
    }

    /// Another state directory, or nil for coreslot's own; the app starts over with it.
    func choose(stateDir url: URL?) {
        chosenStateDir = url
        defaults?.set(url, forKey: Self.stateDirKey)
        Log.settings.say("state directory chosen: \(url?.path ?? "coreslot's own")")
        restart()
    }

    private func restart() {
        generation += 1
        loop?.cancel()
        (loop, source, binary, report, reportAt, reportTask) = (nil, nil, nil, nil, nil, nil)
        (docker, dockerAt, dockerSource) = (nil, nil, nil)
        (lastSample, holdLiveSince) = (nil, nil)
        // An action in flight finishes into nothing: what it left pending goes with it.
        (reserves, editing, moving, starting, drag, watchAsked) = ([:], nil, nil, [], nil, nil)
        (reservePct, reserveAsked, reserveSent) = (nil, nil, nil)
        transitions.restarted()
        start()
    }

    var now: Date { feed.clock() }

    /// The Docker reading to draw: none once it is older than `DockerSource.shownFor`, as one
    /// taken before the popover was last closed is.
    var dockerShown: DockerReading? { DockerSource.shown(docker, taken: dockerAt, now: now) }

    var icon: IconState { reading.map(IconState.init) ?? .idle }

    /// Beside the glyph, when chosen: this Mac's waiting and stalled tickets; nothing at 0.
    var waitingCount: Int? {
        guard showsWaitingCount, let n = document.map({ WaitingCount.of($0.tickets) }), n > 0 else { return nil }
        return n
    }

    /// The document; a reading of notices alone has none, and feeds nothing.
    var document: StatusDocument? {
        guard case .document(let doc, _) = reading else { return nil }
        return doc
    }

    func start() {
        guard loop == nil else { return }
        let generation = generation
        loop = Task { await run(generation) }
    }

    func setVisible(_ surface: Surface, _ on: Bool) {
        if on { visible.insert(surface) } else { visible.remove(surface) }
        #if DEBUG
        Present.log("visible \(surface) \(on)")
        #endif
        let interval = StatusSource.interval(visible: !visible.isEmpty)
        if on { refreshReport() }
        if on, surface == .popover { checkHolds() }
        if surface == .popover { hostReader.setOpen(on); scanWhileOpen(on) }
        guard let source else { return }
        Task {
            await source.setInterval(interval)
            if on { await source.readNow() }
        }
    }

    /// This Mac's document, or with `host` that machine's last.
    func document(on host: String?) -> StatusDocument? { host.map { hostReader.machines[$0]?.state.document } ?? document }

    /// Asks before withdrawing a waiting request, then runs `coreslot cancel`, on `host` when given.
    func askToCancel(_ ticket: StatusDocument.Ticket, host: String? = nil) {
        let id = SafeText.display(ticket.id)
        if let host { return remote(AlertText.cancel(ticket, host: host), CoreslotID(ticket.id).map { .cancel($0) }, on: host) }
        guard let binary, !acting, let cid = CoreslotID(ticket.id) else { return Log.actions.say("cancel not asked, \(acting ? "another action is in flight" : "no coreslot"): ticket \(id)") }
        acting = true
        Log.actions.say("cancel asked: ticket \(id)")
        Task {
            defer { acting = false }
            guard Confirm.ask(AlertText.cancel(ticket)) else { return Log.actions.say("cancel declined: ticket \(id)") }
            switch await cancel(cid, using: binary, runner: runner) {
            case .requested:
                Log.actions.say("cancel requested: ticket \(id)")
                await source?.readNow() // `status` lists the request, as it does one made elsewhere
            case .refused(let now):
                Log.actions.say("cancel refused, exit 75; status now \(LogTransitions.Kind(now).text): ticket \(id)")
                await ingest(now)
                Confirm.tell(AlertText.cancelRefused(ticketID: ticket.id, now: now))
            case .failed(let problem):
                Log.actions.say("cancel failed: \(AlertText.cancelFailed(problem)) Ticket \(id)", failure: true)
                Confirm.tell(AlertText.cancelFailed(problem))
            }
        }
    }

    /// Checks the hold's process, asks, checks again, and only then sends `SIGTERM`. On another
    /// machine, asks and runs `coreslot stop`, which checks the process there.
    func askToStop(_ hold: StatusDocument.Hold, host: String? = nil) {
        if let host { return remote(AlertText.stop(hold, host: host), CoreslotID(hold.id).map { .stop($0) }, on: host) }
        let (runner, inspector, name) = (runner, feed.inspector, SafeText.display(hold.name))
        let who = "pid \(hold.pid), started unknown, hold \(name)"
        guard let binary, !acting else { return Log.actions.say("stop not asked, \(acting ? "another action is in flight" : "no coreslot"): \(who)") }
        acting = true
        Log.actions.say("stop asked: \(who)")
        Task {
            defer { acting = false }
            let end = await stop(holdName: hold.name, using: binary, runner: runner, inspector: inspector,
                                 ask: { @MainActor in Confirm.ask(AlertText.stop(hold, pid: $0, facts: $1)) }, signal: feed.signal)
            // The pid and the start time of one read: the check that ended it, or the last before the signal.
            let who = { (r: (pid: pid_t?, started: Int64?)) in "pid \(r.pid.map(String.init) ?? String(hold.pid)), started \(r.started.map(String.init) ?? "unknown"), hold \(name)" }
            switch end {
            case .notAsked(let c), .notSent(let c):
                guard let words = AlertText.refusal(c) else { return }
                Log.actions.say("stop not sent, \(words.log): \(who(c.read))", failure: words.failure)
                Confirm.tell(words.alert)
            case .declined(let c): Log.actions.say("stop declined: \(who(c.read))")
            case .signalled(let outcome, let c):
                let words = AlertText.stopOutcome(outcome)
                let started = if case .changed(let s) = outcome { s } else { c.read.started }
                Log.actions.say("stop \(words.log): SIGTERM to \(who((c.read.pid, started)))", failure: outcome != .sent)
                if let alert = words.alert { Confirm.tell(alert) }
                await source?.readNow()
            }
        }
    }

    /// Asks `alert`, then runs `action` on `host`; nothing for an id outside the grammar.
    private func remote(_ alert: AlertText.Alert, _ action: CoreslotAction?, on host: String) {
        guard let action else { return }
        Task { if ask(alert.title, alert.message, alert.confirm) { await hostReader.act(action, on: host) } }
    }

    /// Runs `action` with the `coreslot` in use; `then` sees how it ended before the next reading
    /// is asked for. A failure is said under the lists for 10 s, escaped; a 64 in the words
    /// `tooOld`. An answer that comes after a new choice in Settings is dropped.
    func act(_ action: CoreslotAction, tooOld: String = "coreslot on this Mac is too old for this: update it",
             then: (ActionOutcome) -> Void = { _ in }) async {
        let (generation, what) = (generation, action.argv.joined(separator: " "))
        guard let binary else { return fail(what, "coreslot was not found") }
        let outcome = await perform(action, via: .local(binary.url), runner: runner)
        guard generation == self.generation else { return }
        then(outcome)
        switch outcome {
        case .done: Log.actions.say("\(what): done")
        case .refused(let line): fail(what, line.isEmpty ? "coreslot refused" : SafeText.display(line))
        case .tooOld: fail(what, tooOld)
        case .noAnswer: fail(what, "coreslot did not answer in time; it may have acted")
        case .notFound: fail(what, "coreslot was not found")
        case .unreachable(let line): fail(what, SafeText.display(line))
        case .authNeeded: fail(what, "ssh asks for a password or a host key")
        }
        await source?.readNow()
    }

    private func fail(_ what: String, _ text: String) {
        failure = (text, now.addingTimeInterval(10))
        Log.actions.say("\(what): \(text)", failure: true)
    }

    /// The one polling loop; a new choice in Settings cancels it from outside and starts another.
    private func run(_ generation: Int) async {
        let source = newSource()
        self.source = source
        await source.setInterval(StatusSource.interval(visible: !visible.isEmpty))
        for await polled in source.readings() where generation == self.generation { await take(polled) }
    }

    private func newSource() -> StatusSource {
        let (find, chosen) = (feed.find, chosenBinary)
        return StatusSource(find: { find(chosen) }, runner: runner)
    }

    /// The `coreslot` a reading came from, then the reading.
    private func take(_ p: Polled) async {
        transitions.located(p.binary).map(Log.status.say)
        let appeared = binary == nil && p.binary != nil
        binary = p.binary
        if appeared { refreshReport() }
        await ingest(p.reading)
    }

    #if DEBUG
    /// One reading, the record and the report, outside the poller: a fixture shown once.
    func readOnce() async {
        await take(await newSource().read())
        await reportTask?.value
        await dockerTask?.value
        await hostReader.readAll()
    }
    #endif

    func ingest(_ r: StatusReading) async {
        let at = feed.clock()
        (reading, readAt) = (r, at)
        settle(document)
        transitions.reading(r).forEach(Log.status.say)
        let doc = document
        holdLiveSince = doc?.holds.isEmpty == false ? holdLiveSince ?? at : nil
        if visible.contains(.popover) { checkHolds() }
        let dir = feed.stateDir ?? doc.flatMap { $0.stateDir.isEmpty ? nil : URL(filePath: $0.stateDir, directoryHint: .isDirectory) }
        let snapshot = await reader.update(stateDir: dir, doc: doc, at: at)
        if snapshot.newSamples > 0 { lastSample = at }
        record = snapshot
        transitions.read(errors: snapshot.errors).forEach(Log.telemetry.say)
        let labels = (doc?.holds.map(\.label) ?? []) + (doc?.tickets.map(\.label) ?? []) + snapshot.runs.attempts.values.map(\.label)
        let live = doc.map { Set($0.holds.map(\.label) + $0.tickets.map(\.label)) }
        labelColors.see(labels, live: live, palette: Palette.jobColors.count, at: at)
        recordState = feed.record ?? RecordState(now: at, lastSample: lastSample, holdLiveSince: holdLiveSince)
        #if DEBUG
        let summary = doc.map { "holds \($0.holds.count) tickets \($0.tickets.count) attempts \(snapshot.runs.attempts.count)" } ?? "no document"
        Present.log("reading \(icon) \(summary) record \(recordState)")
        #endif
        if !visible.isEmpty {
            refreshReport()
            refreshDocker()
        }
        #if DEBUG
        if let label = Present.askStop, let h = doc?.holds.first(where: { $0.label == label && $0.stoppable == true }) {
            Present.askStop = nil
            askToStop(h)
        }
        #endif
    }

    private func checkHolds() { unchecked = Set((document?.holds ?? []).filter { !canInspect($0, inspector: feed.inspector) }.map(\.name)) }

    /// `coreslot status --json --docker`; the source keeps it to once in 30 s while a surface is visible.
    private func refreshDocker() {
        guard let binary else { return }
        let source = dockerSource ?? DockerSource(runner: runner)
        dockerSource = source
        let (generation, at) = (generation, feed.clock())
        dockerTask = Task {
            guard let r = await source.read(binary, at: at), generation == self.generation else { return }
            (docker, dockerAt) = (r, at)
            #if DEBUG
            let model = DockerModel(r)
            Present.log("docker \(model.onMac ?? model.note ?? "none") rows \(model.rows.count)")
            #endif
        }
    }

    /// `coreslot report --days 1 --json`, at most once a minute: coreslot does the counting.
    private func refreshReport() {
        guard let binary, reportTask == nil, reportAt.map({ feed.clock().timeIntervalSince($0) >= 60 }) ?? true
        else { return }
        let (runner, url, generation) = (runner, binary.url, generation)
        reportTask = Task {
            let r = await runner.run(url, ["report", "--days", "1", "--json"], environment: nil, timeout: .seconds(10))
            guard generation == self.generation else { return }
            if r.exitCode == 0, !r.timedOut, let decoded = try? JSONDecoder().decode(Report.self, from: r.stdout) {
                report = decoded
            }
            reportAt = feed.clock()
            reportTask = nil
        }
    }
}

/// What the record held at one reading.
struct RecordSnapshot: Sendable {
    var stateDir: URL?
    var runs = Runs()
    var tracks = HoldTracks()
    /// Memory over time from the samples, one series per range.
    var series = Dictionary(uniqueKeysWithValues: Series.Range.allCases.map { ($0, Series(range: $0)) })
    var memory: MemoryLine?
    /// The run log's last 24 hours, oldest first.
    var finished: [RunLogLine] = []
    /// How many sample lines the last update read.
    var newSamples = 0
    /// Why a log could not be read in the last update.
    var errors: [String] = []
}

/// Tails the telemetry and the run log of the state directory `status` names, off the main actor.
/// It only reads: nothing under the state directory is ever written.
actor RecordReader {
    static let keepS: Int64 = 24 * 60 * 60
    private static let chunk = 1 << 20
    /// At most this many chunks of each log per update: a backlog is read over several updates.
    private static let chunksPerUpdate = 16

    private var snapshot = RecordSnapshot()
    private var samples: JSONLTail?
    private var events: JSONLTail?
    private var runLog: JSONLTail?

    func update(stateDir: URL?, doc: StatusDocument?, at: Date) -> RecordSnapshot {
        if let stateDir, stateDir != snapshot.stateDir {
            snapshot = RecordSnapshot(stateDir: stateDir)
            samples = JSONLTail(stateDir: stateDir, log: .samples)
            events = JSONLTail(stateDir: stateDir, log: .events)
            runLog = JSONLTail(stateDir: stateDir, log: .runs)
        }
        let (cut, atNS) = (at.addingTimeInterval(-Double(Self.keepS)), at.nanosecondsSince1970)
        let cutNS = cut.nanosecondsSince1970
        (snapshot.newSamples, snapshot.errors) = (0, [])
        drain(&samples) { line in
            guard let s = SampleLine(line: line), s.timeNS >= cutNS else { return }
            snapshot.newSamples += 1
            snapshot.tracks.add(s, now: at)
            for r in Series.Range.allCases { snapshot.series[r]?.add(s, now: at) }
        }
        drain(&events) { line in
            if let e = EventLine(line: line) {
                if e.timeNS >= cutNS { snapshot.runs.apply(e) }
            } else if let m = MemoryLine(line: line), placed(m.timeNS, nowNS: atNS, spanS: Self.keepS),
                      // The newest usable line by its time, as the series places samples.
                      !(snapshot.memory.map { placed($0.timeNS, nowNS: atNS, spanS: Self.keepS) && $0.timeNS > m.timeNS } ?? false) {
                snapshot.memory = m
            }
        }
        drain(&runLog) { line in
            if let r = RunLogLine(line: line), r.timeNS >= cutNS { snapshot.finished.append(r) }
        }
        snapshot.finished.removeAll { $0.timeNS < cutNS }
        snapshot.runs.prune(endedBefore: cut, live: doc)
        if let doc {
            snapshot.tracks.add(doc, at: at)
            snapshot.tracks.keep(only: Set(doc.holds.map(\.name)))
        }
        return snapshot
    }

    /// The complete lines there now, a chunk at a time, up to `chunksPerUpdate` chunks; the rest
    /// comes with the next update. A read can give no lines before the end, so the tail's own
    /// `atEnd` ends the loop. A log that cannot be read gives none until it can.
    private func drain(_ tail: inout JSONLTail?, _ each: (Data) -> Void) {
        guard var t = tail else { return }
        for _ in 0..<Self.chunksPerUpdate {
            let lines: [Data], stream = t.current.deletingPathExtension().lastPathComponent // an error may be either generation's
            do { lines = try t.read(maxBytes: Self.chunk) } catch { snapshot.errors.append("\(stream): errno \((error as? POSIXError)?.code.rawValue ?? -1)"); break }
            lines.forEach(each)
            if t.atEnd { break }
        }
        tail = t
    }
}
