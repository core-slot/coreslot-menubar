import SwiftUI

struct MemorySection: View {
    let model: MemoryModel
    /// Which of this Mac's blocks are open, for what the bar's parts and legend items read out.
    var disclosures = Disclosures()
    /// A click on the bar's outside or Docker part, or its legend item: opens or closes that block.
    var barClicked: (Disclosures.Block) -> Void = { _ in }
    /// Coreslot's block split by job, with its list under the bar. Closed by a second click, by
    /// Escape, or with the popover, and not remembered.
    @State private var byJob = false
    /// The job whose row the pointer is on: its two parts are outlined on the bar.
    @State private var hovered: Int?
    /// The bar part under the pointer, by its place in the drawn segments: its text shows under the bar.
    @State private var pointed: Int?
    /// The legend item held down, for a part with no block to open: its part is lit until release.
    @State private var pressed: MemoryModel.Kind?
    @State private var labelWidth: CGFloat = 0
    @Environment(\.opensByJob) private var opensByJob
    @Environment(\.pointsAtBar) private var pointsAtBar
    @Environment(\.pressesLegend) private var pressesLegend
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The block a bar part or legend item of this kind opens; outside's on this Mac only.
    private func block(_ kind: MemoryModel.Kind?) -> Disclosures.Block? {
        switch kind {
        case .outside? where model.outsideList, .zone(docker: false, _)? where model.outsideList, .compressed? where model.outsideList: .outside
        case .docker?, .zone(docker: true, _)?: .docker
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let unread = model.unread {
                Text(unread).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let inUse = model.inUse {
                    Text(inUse).font(.title2.weight(.semibold)).monospacedDigit()
                }
                if let of = model.ofMachine { Text(of).font(.callout).foregroundStyle(.secondary) }
            }
            // A line of its own: with the memory it is taken from, it does not fit beside the figure.
            if let free = model.free { Text(free).font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
            if !model.segments.isEmpty {
                let segments = byJob ? model.byJob : model.segments
                // A block opened or closed sharpens or mutes its zones in a short fade, at once under Reduce Motion.
                MemoryBarView(segments: segments, hovered: byJob ? hovered : nil, sharp: disclosures.sharpens, pressed: pressed)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: disclosures)
                    .frame(height: 10)
                    .overlay {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    if case .active(let p) = phase { pointed = Self.index(at: p.x / max(1, g.size.width), segments) } else { pointed = nil }
                                }
                                .onTapGesture { p in
                                    let kind = Self.index(at: p.x / max(1, g.size.width), segments).map { segments[$0].kind }
                                    switch kind {
                                    case .used?, .reserved?, .hold?, .holdReserved?: toggleByJob()
                                    default: if let b = block(kind) { barClicked(b) }
                                    }
                                }
                        }
                    }
                    .overlay(alignment: .topLeading) { label(segments) }
                    // Over the legend, which the label covers while the pointer is on the bar.
                    .zIndex(1)
                FlowLayout {
                    ForEach(model.legend) { item in
                        let swatch = HStack(spacing: 4) {
                            Swatch(kind: item.kind).frame(width: 8, height: 8)
                            Text(item.text)
                        }
                        if item.kind == .room || item.kind == .reserve {
                            // Nothing to open: held down, its part is lit on the bar.
                            swatch.contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in pressed = item.kind }.onEnded { _ in pressed = nil })
                        } else if item.kind == .used {
                            Button { toggleByJob() } label: { swatch }
                                .buttonStyle(.plain)
                                .accessibilityHint(byJob ? "Hides each job's part" : "Shows each job's part")
                        } else if let b = block(item.kind) {
                            Button { barClicked(b) } label: { swatch }
                                .buttonStyle(.plain)
                                .accessibilityValue(disclosures[b].state)
                                .accessibilityHint(disclosures.hint(b))
                        } else {
                            swatch
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                // Apart from the RAM legend by a disk glyph: swap is not RAM.
                if let swap = model.swap { Label(swap, systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
            }
            if let shortfall = model.shortfall {
                Label(shortfall, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if byJob { JobList(jobs: model.jobs, hovered: $hovered).transition(.disclosure) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .clipped()
        .background {
            if byJob {
                Button("Close the list") { toggleByJob() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .onAppear {
            if opensByJob { (byJob, hovered) = (true, 0) }
            (pointed, pressed) = (pointsAtBar, pressesLegend)
        }
        .onDisappear { (byJob, hovered) = (false, nil) }
    }

    private func toggleByJob() { withAnimation(Disclosures.animation(reduceMotion: reduceMotion)) { byJob.toggle() } }

    /// The place of the part at this fraction of the bar's width.
    private static func index(at x: Double, _ segments: [MemoryModel.Segment]) -> Int? {
        var end = 0.0
        return segments.firstIndex { s in
            end += s.fraction
            return x < end
        }
    }

    /// The pointed part's text, under the bar at the part's middle, kept inside the bar's width;
    /// shown at once and for as long as the pointer stays on the part.
    @ViewBuilder private func label(_ segments: [MemoryModel.Segment]) -> some View {
        GeometryReader { g in
            if let i = pointed, i < segments.count, let text = segments[i].hover, !text.isEmpty {
                let middle = g.size.width * (segments[..<i].reduce(0) { $0 + $1.fraction } + segments[i].fraction / 2)
                Text(text)
                    .font(.caption).monospacedDigit().foregroundStyle(.primary)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    // Opaque, never a material: a material in the menu bar extra's window turned the
                    // whole window's glass see-through while the label showed (0.2.1).
                    .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.15)))
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = $0 }
                    .offset(x: min(max(0, middle - labelWidth / 2), max(0, g.size.width - labelWidth)), y: g.size.height + 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The list under the split bar: one row per running job.
private struct JobList: View {
    let jobs: [MemoryModel.JobRow]
    @Binding var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(jobs) { job in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(Palette.label(job.color)).frame(width: 8, height: 8)
                        Text(job.label).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(job.text).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let note = job.note { Text(note).font(.caption2).foregroundStyle(.secondary).padding(.leading, 14) }
                }
                .contentShape(Rectangle())
                .onHover { hovered = $0 ? job.index : (hovered == job.index ? nil : hovered) }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
    }
}

/// The whole machine left to right; what coreslot reserves beyond use and compressed memory are hatched, each its own way.
struct MemoryBarView: View {
    let segments: [MemoryModel.Segment]
    let hovered: Int?
    /// Whether a zone of this kind is drawn sharp: its block is open.
    var sharp: (MemoryModel.Kind) -> Bool = { _ in false }
    /// The kind whose legend item is held down: its parts are lit and outlined.
    var pressed: MemoryModel.Kind?

    var body: some View {
        Sketch { context, size in
            var x: CGFloat = 0
            var outlined: [CGRect] = []
            for s in segments {
                let rect = CGRect(x: x, y: 0, width: size.width * s.fraction, height: size.height)
                x += rect.width
                if case .zone(let docker, let i) = s.kind {
                    Palette.zone(&context, rect, docker: docker, index: i, sharp: sharp(s.kind))
                } else {
                    Palette.draw(&context, rect, s.kind)
                }
                if let hovered, s.hold == hovered, rect.width > 0 { outlined.append(rect) }
                if let pressed, s.kind == pressed, rect.width > 0 {
                    context.fill(Path(rect), with: Color.accentColor.opacity(0.55))
                    outlined.append(rect)
                }
            }
            for rect in outlined {
                context.stroke(Path(rect.insetBy(dx: 0.75, dy: 0.75)), with: .primary, lineWidth: 1.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}

private struct Swatch: View {
    let kind: MemoryModel.Kind

    var body: some View {
        Sketch { context, size in Palette.draw(&context, CGRect(origin: .zero, size: size), kind) }
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}
