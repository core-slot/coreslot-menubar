import Darwin
import Foundation

/// Quitting an app of the outside list is the person's own action on their own Mac, as from the
/// Dock: `terminate()` on the instance the list was built from, after a confirmation every time;
/// `forceTerminate()` only when it is still running 10 s later, after a second confirmation. The
/// app never signals a process of this list itself, and asks for no administrator rights.
///
/// The confirmation stands against the person's own misclick: its anchor is the alert's wording,
/// built from the instance the person picked. The exclusions (`OutsideList.Row.quits`: only a
/// `.regular` app or Docker Desktop, never Finder, this app, or an app whose group holds a process
/// of a live hold or ticket) are conveniences; the job check is read again when the person
/// answers. Against quitting the wrong process, the anchor is the running-application instance
/// and its `isTerminated`, read before each call.
package struct Quitting: Sendable {
    package enum Offer: Sendable, Equatable { case quit, quitting, forceQuit }

    package static let forceAfter: TimeInterval = 10

    /// When each app was asked to quit, by pid.
    private var asked: [pid_t: Date] = [:]

    package init() {}

    /// "Quit…"; "Quitting…" once asked; "Force Quit…" when it has not quit 10 s later.
    package func offer(_ app: any RunningApp, now: Date) -> Offer {
        guard let at = asked[app.processIdentifier] else { return .quit }
        return !app.isTerminated && now.timeIntervalSince(at) >= Self.forceAfter ? .forceQuit : .quitting
    }

    /// Asks with `alert`, then calls `terminate()` unless the app has ended meanwhile. True when
    /// called; the 10 s count from the answer, `now` read again then.
    package mutating func quit(_ app: any RunningApp, alert: AlertText.Alert, now: @autoclosure () -> Date, ask: (AlertText.Alert) -> Bool) -> Bool {
        guard offer(app, now: now()) == .quit, ask(alert), !app.isTerminated else { return false }
        asked[app.processIdentifier] = now()
        app.terminate()
        return true
    }

    /// Only while Force Quit is offered: asks again, then calls `forceTerminate()` unless the app
    /// has ended meanwhile. True when called.
    package mutating func forceQuit(_ app: any RunningApp, alert: AlertText.Alert, now: Date, ask: (AlertText.Alert) -> Bool) -> Bool {
        guard offer(app, now: now) == .forceQuit, ask(alert), !app.isTerminated else { return false }
        app.forceTerminate()
        return true
    }

    /// Forgets the apps the list no longer shows, so a pid used again starts afresh.
    package mutating func keep(_ pids: Set<pid_t>) { asked = asked.filter { pids.contains($0.key) } }
}

extension OutsideList {
    /// Apps a coreslot job may be using, by bundle id; a convenience, and incomplete.
    static let mayServeJobs: Set = [
        "com.apple.iphonesimulator", "com.apple.dt.Xcode", "com.google.android.studio", "com.postgresapp.Postgres2", "com.postgresapp.Postgres",
    ]

    /// "Quit Browser? It uses about 2.2 GiB together with Web Helper, which runs in its group.
    /// Browser may ask you to save open work first." Docker Desktop's says what quitting it stops:
    /// coreslot's container jobs among `holds`, and `containers` running. `vmMiB`: the VM's
    /// footprint while the bar draws it apart from Docker's row.
    package static func quitAlert(_ row: Row, holds: [StatusDocument.Hold], containers: Int, vmMiB: Int64?) -> AlertText.Alert {
        let others = row.also.isEmpty ? "" : " together with \(joined(row.also)), which run\(row.also.count == 1 ? "s" : "") in its group"
        var says = [
            row.isDocker && vmMiB != nil ? "With its VM it uses about \(Formatting.gib(row.mib + (vmMiB ?? 0)))." : "It uses about \(Formatting.gib(row.mib))\(others).",
            "\(row.name) may ask you to save open work first.",
        ]
        if row.isDocker {
            let jobs = holds.filter { $0.container == true }.count
            if jobs > 0 { says.append(jobs == 1 ? "1 coreslot job uses Docker; quitting it stops that job's containers." : "\(jobs) coreslot jobs use Docker; quitting it stops their containers.") }
            if containers > 0 { says.append(containers == 1 ? "1 container is running." : "\(containers) containers are running.") }
        }
        let serves = row.app.bundleIdentifier.map(mayServeJobs.contains) == true || row.app.localizedName?.hasPrefix("qemu-system") == true
        if serves, !holds.isEmpty { says.append("A coreslot job may be using it.") }
        return AlertText.Alert(title: "Quit \(row.name)?", message: says.joined(separator: " "), confirm: "Quit")
    }

    package static func forceQuitAlert(_ row: Row) -> AlertText.Alert {
        AlertText.Alert(title: "Force quit \(row.name)?", message: "Anything not saved in it is lost.", confirm: "Force Quit")
    }
}
