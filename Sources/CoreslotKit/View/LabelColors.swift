import Foundation

/// Each label's colour, in turn by first sight: a new label never repaints the others, and takes
/// the next colour in turn that no live label (a running or waiting job's) shows. A label not seen
/// for `forgetS`, the longest range shown, is forgotten.
package struct LabelColors: Sendable {
    static let forgetS: TimeInterval = 24 * 60 * 60

    private var colors: [String: (index: Int, seen: Date)] = [:]
    private var next = 0

    package init() {}

    package subscript(_ label: String) -> Int? { colors[label]?.index }

    /// The labels known, in colour order.
    package var labels: [String] { colors.sorted { $0.value.index < $1.value.index }.map(\.key) }

    /// The labels of one reading, seen at `now`, of which `live` are running or waiting, with
    /// `palette` colours in turn; then those unseen for `forgetS` go.
    package mutating func see(_ labels: [String], live: Set<String> = [], palette: Int = 1, at now: Date) {
        let n = max(1, palette)
        var shown = Set(live.compactMap { colors[$0].map { $0.index % n } })
        for label in labels {
            var index = colors[label]?.index ?? next
            if colors[label] == nil {
                // Past the colours shown, unless every one is: then the next in turn.
                for skip in 0..<n where !shown.contains((next + skip) % n) {
                    index = next + skip
                    break
                }
                next = index + 1
            }
            if live.contains(label) { shown.insert(index % n) }
            colors[label] = (index, now)
        }
        colors = colors.filter { now.timeIntervalSince($0.value.seen) < Self.forgetS }
    }
}
