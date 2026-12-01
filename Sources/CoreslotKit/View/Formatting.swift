import Foundation

/// Numbers as the app writes them.
package enum Formatting {
    /// As coreslot prints a size: MiB below 1 GiB, else GiB to one decimal, a whole number bare.
    package static func size(_ mib: Int64) -> String {
        guard mib >= 1024 else { return "\(mib) MiB" }
        let tenths = mib / 1024 * 10 + (mib % 1024 * 10 + 512) / 1024
        return tenths % 10 == 0 ? "\(tenths / 10) GiB" : "\(tenths / 10).\(tenths % 10) GiB"
    }

    /// GiB to one decimal, or to two on a quarter one decimal cannot show: "8.0 GiB", "3.25 GiB",
    /// "7.8 GiB". The reserve's figures and field count in quarters of a GiB.
    package static func gib(_ mib: Int64) -> String { gibNumber(mib) + " GiB" }

    /// `gib` without its unit.
    package static func gibNumber(_ mib: Int64) -> String {
        let m = max(0, mib)
        if m % 256 == 0, (m / 256) % 2 == 1 { return "\(m / 1024).\(m % 1024 == 256 ? "25" : "75")" }
        let tenths = (m * 10 + 512) / 1024
        return "\(tenths / 10).\(tenths % 10)"
    }

    /// "59 s" below a minute, then to the nearest minute: "5 min", "2 h 5 min". Any number of
    /// seconds is taken: a NaN or a negative is 0, and the most is `1 << 40`.
    package static func duration(_ seconds: Double) -> String {
        let s = Int64(Clamp.seconds(seconds).rounded())
        if s < 60 { return "\(s) s" }
        let m = s / 60 + (s % 60 >= 30 ? 1 : 0)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// A forecast: "≈ 5 min".
    static func approximately(_ seconds: Int64) -> String { "≈ " + duration(Double(seconds)) }

    /// The first ticket's `expected_wait_s`: a 0 is not a promise that it starts now.
    package static func firstTicketWait(_ s: Int64?) -> String {
        guard let s else { return "no estimate" }
        return s > 0 ? "starts in " + approximately(s) : "next"
    }

    /// A hold's `left_s`, in the popover and the timeline alike: a 0 is not an end now.
    package static func timeLeft(_ s: Int64?) -> String {
        guard let s else { return "no estimate" }
        return s > 0 ? "finishes in " + approximately(s) : "past its usual time"
    }
}
