import AppKit
import SwiftUI

/// Label colours, categorical: a label keeps its index for as long as the app knows it.
enum Palette {
    /// Indigo is coreslot's own, so no label takes it.
    private static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .mint, .brown, .cyan, .yellow]
    static let coreslot = Color.indigo
    /// Docker's slate.
    static let docker = Color(red: 0.42, green: 0.48, blue: 0.56)
    static let outside = Color.secondary.opacity(0.55)
    /// The compressor's RAM: a grey of outside's family under strokes (`compressedHatch`), a system tone and no
    /// app's hue, apart from the free tone and from hatching.
    static let compressed = Hue(0xC0C0C6, 0x5B5B61).color
    /// Free for new commands: a light green, apart from the reserve's grey and the empty track.
    static let free = Hue(0xC4E3C9, 0x34543B).color
    /// Each zone's own hue, light and dark: outside's dusty sand, sage, mauve, olive and clay;
    /// Docker's steel, cyan-grey, indigo-grey, teal-blue and periwinkle. Muted (chroma 13 to 22,
    /// the jobs' colours 25 and more), far from the warning orange and the reserve's indigo, and
    /// in lightness turn by turn, so neighbours differ by 12 or more in ΔE2000 and any two of a
    /// family by 9 or more, the two families by 10 or more.
    /// The sixth, plum, is Other's (`otherIndex`): 11.6 or more from the five, 13 or more from Docker's, 12 or more from the greys.
    static let outsideHues = [Hue(0xCEBCA1, 0x897A64), Hue(0x8DA793, 0x516656), Hue(0xCCB1C4, 0x8A7383), Hue(0xA09F84, 0x60604A), Hue(0xD1AAA3, 0x8A6B65),
                              Hue(0xA88AA6, 0x6B5469)]
    static let otherIndex = 5
    static let dockerHues = [Hue(0x5990A9, 0x6797AE), Hue(0x88B0B3, 0x92B7BA), Hue(0x5C627E, 0x636986), Hue(0x4C7C83, 0x56838A), Hue(0xA0ABC8, 0xAEB9D4)]
    private static let hueColors = (outside: outsideHues.map(\.color), docker: dockerHues.map(\.color))

    static func label(_ index: Int) -> Color { colors[index % colors.count] }

    /// Compressed memory is always hatched the other way from coreslot's reserve: grey strokes
    /// falling left to right, 2.5 pt apart, over the compressor's grey, where the reserve's rise in
    /// its own colour 3 pt apart; each stroke cut to the rectangle, half a stroke inside it.
    static func compressedHatch(_ sketch: inout Sketcher, _ rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        sketch.fill(Path(rect), with: compressed)
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        guard r.width > 0, r.height > 0 else { return }
        var lines = Path()
        var x = rect.minX - rect.height
        while x < r.maxX {
            // A stroke falls one point for each point it runs right, from (x, rect.minY).
            let (from, to) = (max(x + r.minY - rect.minY, r.minX), min(x + r.maxY - rect.minY, r.maxX))
            if from < to {
                lines.move(to: CGPoint(x: from, y: rect.minY + (from - x)))
                lines.addLine(to: CGPoint(x: to, y: rect.minY + (to - x)))
            }
            x += 2.5
        }
        sketch.stroke(lines, with: Color.primary.opacity(0.5), lineWidth: 1)
    }

    /// A zone: its own hue over its family's tone, outside's grey or Docker's slate. Closed, the
    /// hue is a faint tint at 0.2, neighbours 3 to 8 apart in ΔE2000, and the part still reads as
    /// one; `sharp`, while its own block is open, the hue whole, as its row's swatch shows it.
    static func zone(_ sketch: inout Sketcher, _ rect: CGRect, docker: Bool, index: Int, sharp: Bool) {
        sketch.fill(Path(rect), with: docker ? self.docker : outside)
        let hues = docker ? hueColors.docker : hueColors.outside
        sketch.fill(Path(rect), with: hues[index % hues.count].opacity(sharp ? 1 : 0.2))
    }

    static func fill(_ kind: MemoryModel.Kind) -> Color {
        switch kind {
        case .hold(let c), .holdReserved(let c): label(c)
        case .outside, .zone(docker: false, _): outside
        case .docker, .zone(docker: true, _): docker
        case .compressed: compressed
        case .used: coreslot
        case .reserved(let short): short ? .orange : coreslot
        case .room: free
        case .reserve: Color.gray.opacity(0.4)
        }
    }

    /// A bar part or swatch of this kind: hatched as the reserve, hatched as compressed memory, or plain.
    static func draw(_ sketch: inout Sketcher, _ rect: CGRect, _ kind: MemoryModel.Kind) {
        if hatched(kind) { hatch(&sketch, rect, fill(kind)) } else if kind == .compressed { compressedHatch(&sketch, rect) } else { sketch.fill(Path(rect), with: fill(kind)) }
    }

    /// The parts drawn hatched: what coreslot reserves beyond use.
    static func hatched(_ kind: MemoryModel.Kind) -> Bool {
        switch kind {
        case .reserved, .holdReserved: true
        default: false
        }
    }

    /// Waiting is always hatching: diagonal strokes over a faint fill of the same colour, each
    /// stroke cut to the rectangle, half a stroke inside it.
    static func hatch(_ sketch: inout Sketcher, _ rect: CGRect, _ color: Color) {
        guard rect.width > 0, rect.height > 0 else { return }
        sketch.fill(Path(rect), with: color.opacity(0.18))
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        guard r.width > 0, r.height > 0 else { return }
        var lines = Path()
        var x = rect.minX - rect.height
        while x < r.maxX {
            // A stroke rises one point for each point it runs right, from (x, rect.maxY).
            let (from, to) = (max(x + rect.maxY - r.maxY, r.minX), min(x + rect.maxY - r.minY, r.maxX))
            if from < to {
                lines.move(to: CGPoint(x: from, y: rect.maxY - (from - x)))
                lines.addLine(to: CGPoint(x: to, y: rect.maxY - (to - x)))
            }
            x += 3
        }
        sketch.stroke(lines, with: color.opacity(0.85), lineWidth: 1)
    }
}

/// A row's zone on the bar, as its open block draws it; the same room is kept for a row without one.
struct ZoneSwatch: View {
    let docker: Bool
    let zone: Int?

    var body: some View {
        Sketch { context, size in
            if let zone { Palette.zone(&context, CGRect(origin: .zero, size: size), docker: docker, index: zone, sharp: true) }
        }
        .frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2)).accessibilityHidden(true)
    }
}

/// A colour as 0xRRGGBB in sRGB, one for the light appearance and one for the dark.
struct Hue: Hashable {
    let light: UInt32, dark: UInt32

    init(_ light: UInt32, _ dark: UInt32) { (self.light, self.dark) = (light, dark) }

    var color: Color {
        let (light, dark) = (light, dark)
        return Color(nsColor: NSColor(name: nil) { Self.rgb($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) })
    }

    private static func rgb(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

/// Draws as a `Canvas` would, but as ordinary path and text views. Each redraw of a `Canvas`
/// takes about 50 MiB of graphics memory for a moment, and the views redraw on every reading;
/// paths and text take none.
struct Sketch: View {
    let draw: (inout Sketcher, CGSize) -> Void

    init(_ draw: @escaping (inout Sketcher, CGSize) -> Void) { self.draw = draw }

    var body: some View {
        GeometryReader { g in
            let items = Sketcher.items(draw, g.size)
            ZStack(alignment: .topLeading) {
                ForEach(items.indices, id: \.self) { items[$0].view }
            }
        }
        .contentShape(Rectangle())
    }
}

/// What a `Sketch` draws: fills, strokes and text, in order.
struct Sketcher {
    fileprivate enum Item {
        case fill(Path, Color), stroke(Path, Color, StrokeStyle), text(Text, CGPoint)

        @ViewBuilder var view: some View {
            switch self {
            case .fill(let p, let c): p.fill(c)
            case .stroke(let p, let c, let style): p.stroke(c, style: style)
            case .text(let t, let at): t.position(at)
            }
        }
    }

    fileprivate var items: [Item] = []

    fileprivate static func items(_ draw: (inout Sketcher, CGSize) -> Void, _ size: CGSize) -> [Item] {
        var s = Sketcher()
        draw(&s, size)
        return s.items
    }

    mutating func fill(_ path: Path, with color: Color) { items.append(.fill(path, color)) }

    mutating func stroke(_ path: Path, with color: Color, lineWidth: CGFloat = 1) {
        stroke(path, with: color, style: StrokeStyle(lineWidth: lineWidth))
    }

    mutating func stroke(_ path: Path, with color: Color, style: StrokeStyle) { items.append(.stroke(path, color, style)) }

    /// Centred at the point, as `GraphicsContext.draw(_:at:)` places it.
    mutating func draw(_ text: Text, at point: CGPoint) { items.append(.text(text, point)) }
}

/// Places its children in rows, wrapping where the next does not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, bounds.width) {
            for (i, x) in zip(row.items, row.xs) {
                subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, _ width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + lineSpacing))
            }
            var row = rows[rows.count - 1]
            let x = row.items.isEmpty ? 0 : row.width + spacing
            row.items.append(i)
            row.xs.append(x)
            row.width = x + size.width
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
