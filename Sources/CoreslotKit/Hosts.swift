import Foundation

/// What the app knows of another machine, in memory only: its last document and when it was
/// read, and why the last read gave none.
package struct HostState: Sendable {
    package var document: StatusDocument?
    package var notices: [Notice] = []
    /// When `document` was read.
    package var readAt: Date?
    /// Why the last read gave no document, in the app's words; nil when it gave one.
    package var failure: String?
    /// When the last read ended.
    package var triedAt: Date?
    /// Each hold's footprint over the reads, for the sparklines.
    package var tracks = HoldTracks()

    package init() {}

    /// One read of `host`, ended at `at`. A failed read keeps the last document.
    package mutating func take(_ s: HostStatus, host: String, at: Date) {
        triedAt = at
        guard case .reading(.document(let doc, let n)) = s else {
            failure = switch s {
            case .reading(.notices(let n)): n.first.map { Words.notice($0).header } ?? Words.problem(.malformed).state
            case .reading(.problem(let p)): Words.problem(p).state
            case .reading(.document): nil
            case .failed(let o): Words.remote(o, host: host, action: nil)
            }
            return
        }
        (document, notices, readAt, failure) = (doc, n, at, nil)
        tracks.add(doc, at: at)
        tracks.keep(only: Set(doc.holds.map(\.name)))
    }
}

/// One machine in the Machines section: a level, a small bar and a line; or a grey line saying
/// why there is nothing to show.
package struct Miniature: Sendable, Equatable {
    package let name: String
    /// The watchdog's level in words and as coreslot's code; nil without a document.
    package let level: String?
    package let levelCode: String?
    /// The main bar's parts but Docker's: outside, used, reserved, free, the reserve.
    package let bar: [MemoryBar.Segment]
    package let machineMiB: Int64
    package let line: String
    /// The line is a failure's, grey, and there is no bar.
    package let failed: Bool

    /// `readAt`: when the document was read, said as its age; nil for this Mac's own.
    package init(name: String, document: StatusDocument?, failure: String?, readAt: Date?, triedAt: Date?, now: Date) {
        let ago = { (d: Date) in Formatting.duration(now.timeIntervalSince(d)) + " ago" }
        self.name = SafeText.display(name)
        guard let doc = document, failure == nil else {
            (level, levelCode, bar, machineMiB, failed) = (nil, nil, [], 0, true)
            line = (failure ?? "not read yet") + (triedAt.map { " · tried " + ago($0) } ?? "")
            return
        }
        (level, levelCode, failed) = (Words.level(doc), doc.watch.level, false)
        let bar = MemoryBar(doc)
        self.bar = bar?.segments ?? []
        machineMiB = doc.mem?.machineMiB ?? 0
        let free = doc.mem.map { m in "\(Formatting.gib(m.freeMiB)) free" + (m.machineMiB.map { " of \(Formatting.size($0))" } ?? "") }
        line = ["\(doc.holds.count) running", "\(WaitingCount.of(doc.tickets)) waiting", free, readAt.map(ago)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension CoreslotAction {
    /// The ids it carries, each of which must be in the last document of the host it goes to.
    package var ids: [CoreslotID] { argv.compactMap(CoreslotID.init) }

    /// While it runs: "Cancelling", "Stopping".
    package var word: String {
        switch self {
        case .cancel: "Cancelling"
        case .move: "Moving"
        case .start: "Starting"
        case .watch: "Switching the watchdog"
        case .mark: "Marking"
        case .trim, .trimTo: "Setting the reserve"
        case .stop: "Stopping"
        case .memory: "Setting the memory level"
        case .reserve: "Setting the memory kept free"
        }
    }

    var noun: String {
        switch self {
        case .cancel: "the cancel"
        case .move: "the move"
        case .start: "the start"
        case .watch: "the switch"
        case .mark: "the mark"
        case .trim, .trimTo: "the reserve"
        case .stop: "the stop"
        case .memory: "the memory level"
        case .reserve: "the memory kept free"
        }
    }
}

extension Words {
    /// An action kept back after its confirmation: "The cancel on test-host was not sent: <why>".
    package static func notSent(_ action: CoreslotAction, host: String, why: String) -> String {
        "The" + action.noun.dropFirst(3) + " on \(SafeText.display(host)) was not sent: \(why)"
    }

    /// How an action on `host` ended, or with `action` nil a read; nil when it was done. Every
    /// line from `ssh` or coreslot is escaped.
    package static func remote(_ o: ActionOutcome, host: String, action: CoreslotAction?) -> String? {
        let h = SafeText.display(host)
        switch o {
        case .done: return nil
        case .unreachable(let line): return action == nil ? "unreachable" : "Could not reach \(h): \(SafeText.display(line))"
        case .authNeeded: return "\(h) asks for a password or an unknown host key: log in once with ssh \(h) in Terminal"
        case .notFound: return "coreslot is not found on \(h) (PATH)"
        case .refused(let line): return "\(h): \(line.isEmpty ? "coreslot refused" : SafeText.display(line))"
        case .tooOld(let line):
            let end = if case .stop = action { "stop it on \(h)" } else { "update it" }
            return "coreslot on \(h) does not know this action: \(end)" + (line.isEmpty ? "" : " (\(SafeText.display(line)))")
        case .noAnswer: return action.map { "No answer from \(h): \($0.noun) may have happened. Checking…" } ?? "no answer"
        }
    }
}
