import Foundation

/// "Start now" on a waiting ticket: `coreslot start <id>`.
package enum StartNowAlert {
    /// Whether it asks first: only when the ticket does not fit the room, or the watchdog's level
    /// is not green, an empty level (no recent reading) included. Keys of one reading, no rule of
    /// coreslot's.
    package static func needed(_ t: StatusDocument.Ticket, mem: StatusDocument.Mem?, watch: StatusDocument.Watch) -> Bool {
        guard let mem else { return true }
        return t.needMiB > (mem.roomMiB ?? mem.freeMiB) || watch.level != "green"
    }

    /// The confirmation, with the quiet window's sentence while a quiet job runs.
    /// `host`: another machine's, named in the title.
    package static func alert(_ t: StatusDocument.Ticket, mem: StatusDocument.Mem?, holds: [StatusDocument.Hold], host: String? = nil) -> AlertText.Alert {
        let command = LabelSplit.named(t.label)
        let figures = "It needs \(Formatting.gib(t.needMiB))" + (mem.map { " and \(Formatting.gib($0.freeMiB)) is free" } ?? "") + ". "
        let quiet = holds.filter(\.quiet).first.map { " A quiet window of \(LabelSplit.named($0.label)) is open: this job starts beside it." } ?? ""
        return AlertText.Alert(
            title: "Start \(command)\(AlertText.on(host)) now?",
            message: figures + "It starts whatever the room, reserves its full need, and other jobs wait until memory frees; "
                + "the watchdog may stop it like any job." + quiet,
            confirm: "Start now")
    }
}
