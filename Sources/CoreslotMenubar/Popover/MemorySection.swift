import SwiftUI

struct MemorySection: View {
    let model: MemoryModel
    let store: Store
    /// Points at the Docker block, for a click on the bar's Docker part or its legend item.
    var showDocker: () -> Void = {}
    /// The list open under the bar, one at a time: coreslot's block split by job, or what outside
    /// is made of. Closed by a second click, by Escape, or with the popover, and not remembered.
    private enum Open { case byJob, outside }
    @State private var open: Open?
    /// The job whose row the pointer is on: its two parts are outlined on the bar.
    @State private var hovered: Int?
    @Environment(\.opensByJob) private var opensByJob
    @Environment(\.opensOutside) private var opensOutside
    @Environment(\.dismiss) private var dismiss

    private var byJob: Bool { open == .byJob }

    private func toggle(_ list: Open) { open = open == list ? nil : list }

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
                MemoryBarView(segments: segments, hovered: byJob ? hovered : nil)
                    .frame(height: 10)
                    .overlay {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle()).onTapGesture { p in
                                switch Self.kind(at: p.x / max(1, g.size.width), segments) {
                                case .used?, .reserved?, .hold?, .holdReserved?: toggle(.byJob)
                                case .outside? where model.outsideList: toggle(.outside)
                                case .docker?: showDocker()
                                default: break
                                }
                            }
                        }
                    }
                FlowLayout {
                    ForEach(model.legend) { item in
                        let swatch = HStack(spacing: 4) {
                            Swatch(kind: item.kind).frame(width: 8, height: 8)
                            Text(item.text)
                        }
                        if item.kind == .used {
                            Button { toggle(.byJob) } label: { swatch }
                                .buttonStyle(.plain)
                                .accessibilityHint(byJob ? "Hides each job's part" : "Shows each job's part")
                        } else if item.kind == .outside, model.outsideList {
                            Button { toggle(.outside) } label: { swatch }
                                .buttonStyle(.plain)
                                .accessibilityHint(open == .outside ? "Hides what it is made of" : "Shows what it is made of")
                        } else if item.kind == .docker {
                            Button(action: showDocker) { swatch }.buttonStyle(.plain).accessibilityHint("Points at the Docker block")
                        } else {
                            swatch
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            if let shortfall = model.shortfall {
                Label(shortfall, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if byJob { JobList(jobs: model.jobs, hovered: $hovered) }
            if open == .outside { OutsideListView(store: store, outsideMiB: model.outsideMiB, next: model.next, dismiss: { dismiss() }) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            if open != nil {
                Button("Close the list") { open = nil }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .onAppear {
            if opensByJob { (open, hovered) = (.byJob, 0) }
            if opensOutside { open = .outside }
        }
        .onDisappear { (open, hovered) = (nil, nil) }
    }

    /// The part at this fraction of the bar's width.
    private static func kind(at x: Double, _ segments: [MemoryModel.Segment]) -> MemoryModel.Kind? {
        var end = 0.0
        return segments.first { s in
            end += s.fraction
            return x < end
        }?.kind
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

/// The whole machine left to right; what coreslot reserves beyond use is hatched.
struct MemoryBarView: View {
    let segments: [MemoryModel.Segment]
    let hovered: Int?

    var body: some View {
        Sketch { context, size in
            var x: CGFloat = 0
            var outlined: [CGRect] = []
            for s in segments {
                let rect = CGRect(x: x, y: 0, width: size.width * s.fraction, height: size.height)
                x += rect.width
                if Palette.hatched(s.kind) {
                    Palette.hatch(&context, rect, Palette.fill(s.kind))
                } else {
                    context.fill(Path(rect), with: Palette.fill(s.kind))
                }
                if let hovered, s.hold == hovered, rect.width > 0 { outlined.append(rect) }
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
        Sketch { context, size in
            let rect = CGRect(origin: .zero, size: size)
            if Palette.hatched(kind) {
                Palette.hatch(&context, rect, Palette.fill(kind))
            } else {
                context.fill(Path(rect), with: Palette.fill(kind))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}
