import CoreslotKit
import SwiftUI

/// The share of this Mac's memory coreslot keeps free for the person, as `status` reads it.
enum Reserve {
    /// How to change the custom reserve, under the pointer on its legend item and its part.
    static let tip = "Kept free for you, never used by coreslot. Set it in Settings › Keep free for you."
    struct Hint: Equatable {
        /// What the outside uses and what is left to coreslot, with Markdown bold.
        let facts: String
        let limit: String
        /// The reserve is more than is left: nothing new starts.
        let over: Bool
    }

    /// The popover's line: "9.6 GiB · 20 %", or "none" at 0; nil from a coreslot without the reserve.
    static func line(_ mem: StatusDocument.Mem) -> String? {
        mem.reservePct.map { $0 == 0 ? "none" : "\(Formatting.gib(mem.reserveMiB ?? 0)) · \($0) %" }
    }

    /// "20 % · 9.6 GiB": the reserve as coreslot keeps it, rounded down to the MiB.
    static func value(_ pct: Int, machineMiB: Int64?) -> String {
        guard let m = machineMiB, pct > 0 else { return "\(pct) %" }
        return "\(pct) % · \(Formatting.gib(m * Int64(pct) / 100))"
    }

    /// From the MiB figures, so what is left is never more than it is; nil without a reading.
    static func hint(_ mem: StatusDocument.Mem?, pct: Int) -> Hint? {
        guard let m = mem?.machineMiB, m > 0, let outside = mem?.outsideMiB else { return nil }
        let left = Int(max(0, m - outside) * 100 / m)
        return Hint(facts: "Right now everything outside coreslot uses **\(100 - left) %** (\(Formatting.gib(outside))), so about **\(left) %** is actually available to coreslot.",
                    limit: pct > left ? " At \(pct) % nothing new starts on this Mac until that use drops."
                        : " A reserve above \(left) % means nothing starts on this Mac until that use drops.",
                    over: pct > left)
    }
}

extension Store {
    /// `coreslot memory <pct>%`. Running jobs are not stopped, so nothing is asked; false when it
    /// did not take, said under the lists. The slider shows the reading's figure again.
    func setReservePercent(_ pct: Int) async -> Bool {
        var done = false
        await act(.reserve(pct: min(max(pct, 0), 100))) { done = $0 == .done }
        return done
    }

    /// The slider moved: the latest value is written 0.4 s after the last move, one write at a time.
    func askReserve(_ pct: Int) {
        reserveAsked = pct
        guard !reserveWriting else { return } // the write in flight is followed by this value
        reserveWrite?.cancel()
        reserveWrite = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { await writeReserve() } }
    }

    /// Writes until the latest value was sent; a refusal gives the knob back to the reading.
    private func writeReserve() async {
        reserveWriting = true
        defer { reserveWriting = false }
        while let want = reserveAsked, want != reserveSent {
            reserveSent = want
            guard await setReservePercent(want) else { return (reserveAsked, reserveSent) = (nil, nil) }
        }
    }
}

/// One slider, 0–100 %, once a reading gives the reserve; a move is written as `askReserve` says.
struct ReserveSection: View {
    let store: Store

    var body: some View {
        if let read = store.reservePct {
            let (mem, pct) = (store.document?.mem, store.reserveAsked ?? read)
            Section {
                LabeledContent("Keep free for you") { Text(Reserve.value(pct, machineMiB: mem?.machineMiB)).monospacedDigit() }
                Slider(value: Binding(get: { Double(pct) }, set: { store.askReserve(Int($0.rounded())) }), in: 0...100) { Text("Keep free for you") }
                    .labelsHidden()
                VStack(alignment: .leading, spacing: 8) {
                    Text("coreslot leaves this share of the Mac's memory to you and starts its commands only in the rest.")
                    if let hint = Reserve.hint(mem, pct: pct) {
                        Text("\(Text((try? AttributedString(markdown: hint.facts)) ?? AttributedString(hint.facts)))\(Text(hint.limit).foregroundStyle(hint.over ? .red : .secondary))")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
