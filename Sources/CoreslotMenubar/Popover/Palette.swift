import AppKit
import SwiftUI

/// Apple's system colours, split: the jobs' own, solid, and the rest's, hatched, so no job's
/// colour is ever seen on anything else. A job's reserve beyond use is hatched in its own colour.
enum Palette {
    /// The jobs' colours, solid, each label's in turn (`LabelColors`). Neither these nor their near
    /// twins (red for pink, teal for cyan) colour anything else.
    static let jobColors: [Color] = [.blue, .purple, .pink, .yellow]
    /// coreslot's own, and its reserve's while there is room for it.
    static let coreslot = Color.indigo
    /// Every zone's, hatched: outside's `Zone.named` largest, then Other's grey; Docker's take the
    /// same, in the same order, as the two blocks sit apart on the bar. Orange means memory is short
    /// or tight; no app, zone or job uses it.
    static let zoneColors: [Color] = [.cyan, .mint, .green, .brown, .gray]
    static let otherIndex = 4
    /// The containers on Docker's own bar; the VM itself is Other's grey there and on the main bar.
    static let docker = Color.teal
    /// Outside's and Docker's closed parts on the main bar: a neutral grey and a steel blue-grey,
    /// well apart, and apart from the reserve's grey and Other's, which an open block's rest takes.
    static let outsideHue = Hue(0x5C5C61, 0x737378), dockerHue = Hue(0x6A93C8, 0x4F86D6)
    static let (outsideClosed, dockerClosed) = (outsideHue.color, dockerHue.color)
    /// What coreslot's jobs reserve beyond their use: a lighter indigo than its use.
    static let reserved = Hue(0xA9A7EE, 0x9C9AF0).color
    /// Outside coreslot in the timeline's chart.
    static let outside = Color.secondary.opacity(0.55)
    /// The compressor's RAM: a grey darker than Other's in the light, lighter in the dark.
    static let compressed = Hue(0x48484A, 0xD1D1D6).color
    /// Free for coreslot: a light green, apart from the reserve's grey and the empty track.
    static let free = freeHue.color
    /// Free memory and the reserve, the room on the bar: light in the dark as in the light.
    static let freeHue = Hue(0xC4E3C9, 0xA9D3B0), reserveHue = Hue(0xB8B8BE, 0xC4C4CA)
    static let reserve = reserveHue.color

    static func label(_ index: Int) -> Color { jobColors[index % jobColors.count] }

    static func fill(_ kind: MemoryModel.Kind) -> Color {
        switch kind {
        case .hold(let c): label(c)
        case .holdReserved(let c): label(c).opacity(0.5)
        case .outside: outsideClosed
        case .docker: dockerClosed
        case .zone(_, let i): zoneColors[i % zoneColors.count]
        case .compressed: compressed
        case .used: coreslot
        case .reserved(let short): short ? .orange : reserved
        case .room: free
        case .reserve: reserve
        }
    }

    /// A bar part or swatch of this kind, hatched or plain.
    static func draw(_ sketch: inout Sketcher, _ rect: CGRect, _ kind: MemoryModel.Kind) {
        if hatched(kind) { hatch(&sketch, rect, fill(kind)) } else { sketch.fill(Path(rect), with: fill(kind)) }
    }

    /// Hatched is what coreslot does not manage: outside, Docker and the custom reserve; its own
    /// parts and free memory are flat.
    static func hatched(_ kind: MemoryModel.Kind) -> Bool {
        switch kind {
        case .hold, .holdReserved, .used, .reserved, .room: false
        case .reserve, .outside, .zone, .docker, .compressed: true
        }
    }

    /// The one hatching: broad bands rising left to right, each half the part's height wide, in two
    /// close tones of the colour with no gap between them, cut to the part.
    static func hatch(_ sketch: inout Sketcher, _ rect: CGRect, _ color: Color) {
        guard rect.width > 0, rect.height > 0 else { return }
        sketch.fill(Path(rect), with: color.opacity(0.45))
        sketch.fill(bands(rect), with: color.opacity(0.65))
    }

    /// The deeper tone's bands in `rect`, counted from the drawing's left edge, so that parts of one
    /// bar at one height continue each other's bands.
    static func bands(_ rect: CGRect) -> Path {
        let h = rect.height
        var bands = Path()
        var x = ((rect.minX - h) / h).rounded(.down) * h
        while x < rect.maxX {
            bands.addLines([CGPoint(x: x, y: rect.maxY), CGPoint(x: x + h / 2, y: rect.maxY),
                            CGPoint(x: x + h / 2 + h, y: rect.minY), CGPoint(x: x + h, y: rect.minY)])
            bands.closeSubpath()
            x += h
        }
        return bands.intersection(Path(rect))
    }

    /// `r` less what `cuts` cover, left to right.
    static func minus(_ r: CGRect, _ cuts: [CGRect]) -> [CGRect] {
        var (x, out) = (r.minX, [CGRect]())
        for c in cuts.sorted(by: { $0.minX < $1.minX }) where c.maxX > x && c.minX < r.maxX {
            if c.minX > x { out.append(CGRect(x: x, y: r.minY, width: c.minX - x, height: r.height)) }
            x = max(x, c.maxX)
        }
        return x < r.maxX ? out + [CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)] : out
    }

    /// The parts with a 1 pt gap where two touch, cut from the wider of the two so that a part under
    /// 2 pt still shows; none between two parts under 3 pt.
    static func parted(_ parts: [CGRect]) -> [CGRect] {
        var out = parts
        let shown = parts.indices.filter { parts[$0].width > 0 }
        for (i, j) in zip(shown, shown.dropFirst()) where abs(parts[i].maxX - parts[j].minX) < 0.5 && max(parts[i].width, parts[j].width) >= 3 {
            if parts[i].width >= parts[j].width { out[i].size.width -= 1 } else { (out[j].origin.x, out[j].size.width) = (out[j].minX + 1, out[j].width - 1) }
        }
        return out
    }
}

/// A row's zone on the bar, as the bar draws it; the same room is kept for a row without one.
struct ZoneSwatch: View {
    let docker: Bool
    let zone: Int?

    var body: some View {
        Sketch { context, size in
            if let zone { Palette.draw(&context, CGRect(origin: .zero, size: size), .zone(docker: docker, index: zone)) }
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
    enum Item {
        case fill(Path, Color), stroke(Path, Color, StrokeStyle), text(Text, CGPoint)

        @ViewBuilder var view: some View {
            switch self {
            case .fill(let p, let c): p.fill(c)
            case .stroke(let p, let c, let style): p.stroke(c, style: style)
            case .text(let t, let at): t.position(at)
            }
        }
    }

    fileprivate(set) var items: [Item] = []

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
