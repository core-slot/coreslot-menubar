import SwiftUI

/// Whether one block is open: closed until clicked.
struct Disclosure: Equatable {
    private(set) var isOpen = false

    mutating func toggle() { isOpen.toggle() }

    /// The chevron points right, and turns down as the block opens.
    var chevronDegrees: Double { isOpen ? 90 : 0 }
    /// Read out with the line.
    var state: String { isOpen ? "expanded" : "collapsed" }
}

/// This Mac's two blocks, outside and Docker, each a line that opens. The line, the bar's part and
/// its legend item open and close the same block; both close with the popover, nothing is kept.
struct Disclosures: Equatable {
    enum Block { case outside, docker }
    private(set) var outside = Disclosure()
    private(set) var docker = Disclosure()

    subscript(block: Block) -> Disclosure { block == .outside ? outside : docker }

    /// A click on the bar's part or its legend item; true when it opened the block.
    @discardableResult mutating func barClicked(_ block: Block) -> Bool {
        toggle(block)
        return self[block].isOpen
    }

    mutating func lineClicked(_ block: Block) { toggle(block) }

    mutating func popoverClosed() { self = Disclosures() }

    /// Read out with the line, the bar's part and the legend item.
    func hint(_ block: Block) -> String {
        (self[block].isOpen ? "Hides " : "Shows ") + (block == .outside ? "what outside coreslot is made of" : "the Docker block")
    }

    /// A zone of the bar is drawn sharp while its own block is open, muted otherwise.
    func sharpens(_ kind: MemoryModel.Kind) -> Bool {
        guard case .zone(let docker, _) = kind else { return false }
        return self[docker ? .docker : .outside].isOpen
    }

    private mutating func toggle(_ block: Block) {
        if block == .outside { outside.toggle() } else { docker.toggle() }
    }

    /// A block, or the by-job list, opens and closes as a disclosure does: its content slides in
    /// with the popover's height following; at once under Reduce Motion.
    static func animation(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .default }
}

extension AnyTransition {
    /// An opened block's content, coming down from under its line.
    static var disclosure: AnyTransition { .move(edge: .top).combined(with: .opacity) }
}

/// A block's line: what it holds, then a chevron; a click opens or closes the block.
struct DisclosureLine<Label: View>: View {
    @Binding var disclosures: Disclosures
    let block: Disclosures.Block
    @ViewBuilder let label: Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { withAnimation(Disclosures.animation(reduceMotion: reduceMotion)) { disclosures.lineClicked(block) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(disclosures[block].chevronDegrees))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(disclosures[block].state)
        .accessibilityHint(disclosures.hint(block))
    }
}
