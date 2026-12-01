import CoreslotKit
import SwiftUI

/// Whether the Docker block is open. Closed with each popover, like the outside list: its line
/// opens and closes it, the main bar's Docker part and its legend item only open it.
struct DockerDisclosure: Equatable {
    private(set) var isOpen = false

    mutating func open() { isOpen = true }
    mutating func toggle() { isOpen.toggle() }
    mutating func close() { isOpen = false }

    var chevron: String { isOpen ? "chevron.down" : "chevron.right" }
    /// Read out with the line.
    var state: String { isOpen ? "expanded" : "collapsed" }
}

/// Docker, a block of its own beside the memory bar, from `coreslot status --docker`: one line,
/// what its VM takes of the Mac; open, the VM's own bar and the running containers.
struct DockerSection: View {
    let model: DockerModel
    @Binding var disclosure: DockerDisclosure
    /// Lit for a moment when the main bar's Docker part is clicked.
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { disclosure.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Docker").font(.subheadline.weight(.semibold))
                    if let line = model.headline {
                        Text(line).font(.callout.weight(model.onMac == nil ? .regular : .semibold)).monospacedDigit()
                            .foregroundStyle(model.onMac == nil ? Color.secondary : Color.primary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    // A configuration mistake is shown nowhere else: marked on the closed line.
                    if !disclosure.isOpen && !model.warnings.isEmpty {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("with warnings")
                    }
                    Spacer(minLength: 8)
                    Image(systemName: disclosure.chevron).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(disclosure.state)
            .accessibilityHint(disclosure.isOpen ? "Hides the Docker block" : "Shows the Docker block")
            if disclosure.isOpen { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.docker.opacity(highlighted ? 0.15 : 0))
    }

    @ViewBuilder private var content: some View {
        if let grow = model.grow { Text(grow).font(.callout).foregroundStyle(.secondary).monospacedDigit() }
        if !model.bar.isEmpty {
            let total = Double(max(1, model.bar.reduce(0) { $0 + $1.mib }))
            Sketch { context, size in
                var x: CGFloat = 0
                for part in model.bar {
                    let rect = CGRect(x: x, y: 0, width: size.width * Double(part.mib) / total, height: size.height)
                    x += rect.width
                    context.fill(Path(rect), with: Self.color(part.kind))
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .accessibilityHidden(true)
            FlowLayout {
                ForEach(model.bar, id: \.text) { part in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(part.kind)).frame(width: 8, height: 8)
                        Text(part.text)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        if let free = model.freeInVM { Text(free).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        if let note = model.note, note != model.headline {
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(model.rows) { row in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(row.usage).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        if let more = model.more { Text(more).font(.caption).foregroundStyle(.secondary) }
        ForEach(model.warnings, id: \.self) { w in
            Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
    }

    private static func color(_ kind: DockerModel.Part.Kind) -> Color {
        switch kind {
        case .containers: Palette.docker
        case .notReserved: Color.primary.opacity(0.07)
        }
    }
}
