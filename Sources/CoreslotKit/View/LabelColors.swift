import Foundation

/// Each label's colour, in turn: a label takes the next colour in turn that no live label (a running
/// or waiting job's) shows, when it is first seen and again when it comes back to life to find its
/// colour shown, its past runs then repainted; a label already live keeps its colour. A label not
/// seen for `forgetS`, the longest range shown, is forgotten.
package struct LabelColors: Sendable {
    static let forgetS: TimeInterval = 24 * 60 * 60

    private var colors: [String: (index: Int, seen: Date)] = [:]
    private var next = 0
    private var live: Set<String> = []

    package init() {}

    package subscript(_ label: String) -> Int? { colors[label]?.index }

    /// The labels known, in colour order.
    package var labels: [String] { colors.sorted { $0.value.index < $1.value.index }.map(\.key) }

    /// The labels of one reading, seen at `now`, of which `live` are running or waiting (nil when
    /// the document could not be read: those live before stay so), with `palette` colours in turn;
    /// then those unseen for `forgetS` go.
    package mutating func see(_ labels: [String], live: Set<String>? = [], palette: Int = 1, at now: Date) {
        let live = live ?? self.live
        let n = max(1, palette)
        // Those live before keep their colours; the rest take theirs around them.
        var shown = Set(live.intersection(self.live).compactMap { colors[$0].map { $0.index % n } })
        for label in labels {
            var index = colors[label]?.index ?? next
            let waking = live.contains(label) && !self.live.contains(label)
            if colors[label] == nil || waking && shown.contains(index % n) {
                // Past the colours shown; when every one is, a new label takes the next in turn and
                // one come back keeps its own.
                if let skip = (0..<n).first(where: { !shown.contains((next + $0) % n) }) {
                    index = next + skip
                    next = index + 1
                } else if colors[label] == nil {
                    next += 1
                }
            }
            if live.contains(label) { shown.insert(index % n) }
            colors[label] = (index, now)
        }
        self.live = live
        colors = colors.filter { now.timeIntervalSince($0.value.seen) < Self.forgetS }
    }
}
