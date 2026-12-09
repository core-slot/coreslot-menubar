import CoreslotKit
import SwiftUI

extension EnvironmentValues {
    /// Shows every row's hover actions at once, for looking at the popover without a pointer.
    @Entry var revealsRowActions = false
    /// Opens the bar split by job, the first job's row as if under the pointer.
    @Entry var opensByJob = false
    /// Opens the outside block, as a click on its line would.
    @Entry var opensOutside = false
    /// The outside block's Other open, for `--present`.
    @Entry var opensOther = false
    /// For `--present`: the bar part the pointer is on, by its place, and the legend item held down.
    @Entry var pointsAtBar: Int?
    @Entry var pressesLegend: MemoryModel.Kind?
    /// Opens the Docker block, as a click on its line would.
    @Entry var opensDocker = false
}

extension NSScreen: ScreenFrames {}

/// The popover: header, memory, running, waiting, the last 30 minutes, footer. No taller than its
/// screen allows: past that the body between the header and the footer scrolls.
struct PopoverView: View {
    let store: Store
    let openTimeline: () -> Void
    /// The screen whose height caps the popover's; nil for the one its window is on.
    var screen: (any ScreenFrames)? = nil
    @State private var windowScreen: NSScreen?
    /// This Mac's outside and Docker blocks, closed with the popover.
    @State private var disclosures = Disclosures()
    /// A click on the bar's part that opens a block lights it for a moment, to point at it.
    @State private var lit: Disclosures.Block?
    @Environment(\.opensOutside) private var opensOutside
    @Environment(\.opensDocker) private var opensDocker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Another machine's detail while it is in Settings; this Mac's otherwise.
        let host = store.shownHost.flatMap { store.hostReader.machines[$0] == nil ? nil : $0 }
        let model = host.map(store.popover(host:)) ?? store.popover
        let here: PopoverModel.Live? = if host == nil, case .live(let l) = model.body { l } else { nil }
        PopoverStack(cap: PopoverModel.maxHeight(on: screen ?? windowScreen ?? NSScreen.main)) {
            HeaderView(model: model, openTimeline: openTimeline, host: host) { store.shownHost = nil }
            if let host { HostLine(store: store, host: host) }
            ScrollViewReader { proxy in
                ScrollView { VStack(alignment: .leading, spacing: 0) { content(model, host: host, here: here, proxy: proxy) } }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .layoutValue(key: PopoverStack.Scrolls.self, value: true)
            if let here {
                Divider()
                FooterView(totals: here.totals, openTimeline: openTimeline)
            }
        }
        .frame(width: 400)
        .background(ScreenProbe { windowScreen = $0 })
        .onAppear {
            if opensOutside { disclosures.lineClicked(.outside) }
            if opensDocker { disclosures.lineClicked(.docker) }
        }
        .onDisappear { disclosures.popoverClosed() }
    }

    /// Between the header and the footer: what scrolls.
    @ViewBuilder private func content(_ model: PopoverModel, host: String?, here: PopoverModel.Live?, proxy: ScrollViewProxy) -> some View {
        switch model.body {
        case .reading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
        case .unavailable(let state, let fix):
            Divider()
            UnavailableView(state: state, fix: fix)
        case .noticeOnly:
            EmptyView()
        case .live(let live):
            Divider()
            MemorySection(model: live.memory, disclosures: disclosures) { block in
                let animation = Disclosures.animation(reduceMotion: reduceMotion)
                guard withAnimation(animation, { disclosures.barClicked(block) }) else { return }
                // Below the fold on a short screen: the block's line is brought to the top.
                withAnimation(animation) { proxy.scrollTo(block, anchor: .top) }
                withAnimation { lit = block }
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    withAnimation { if lit == block { lit = nil } }
                }
            }
            if let reserve = live.reserve {
                HStack { Text("Reserved for you"); Spacer(); Text(reserve).fontWeight(.semibold).monospacedDigit() }
                    .font(.callout).padding(.horizontal, 14).padding(.top, 2)
            }
            WatchLineView(line: live.watch, store: store)
            Divider()
            ListsSection(store: store, live: live)
            if let here { local(here) }
            if let host, !live.memory.segments.isEmpty, store.hostReader.machines[host]?.outside != nil {
                Divider()
                OutsideSection(model: live.memory, store: store, disclosures: $disclosures, highlighted: lit == .outside, host: host)
                    .id(Disclosures.Block.outside)
            }
        }
        // Whatever this Mac's reading is, so the other machines stay within reach.
        if host == nil { MachinesSection(store: store) }
    }

    /// This Mac's alone: outside, Docker and the last 30 minutes.
    @ViewBuilder private func local(_ live: PopoverModel.Live) -> some View {
        Divider()
        // Its figure is the bar's outside part: none without a bar.
        if !live.memory.segments.isEmpty {
            OutsideSection(model: live.memory, store: store, disclosures: $disclosures, highlighted: lit == .outside)
                .id(Disclosures.Block.outside)
            Divider()
        }
        let dockerModel = DockerModel(store.dockerShown)
        if !dockerModel.isEmpty {
            DockerSection(model: dockerModel, vmMiB: live.memory.dockerMiB, disclosures: $disclosures, highlighted: lit == .docker)
                .id(Disclosures.Block.docker)
            Divider()
        }
        RecentStrip(model: live.strip)
    }
}

/// A column of its views at their ideal heights, the scrolling one cut to what the others leave of
/// the cap: the same height whatever it is offered. The menu bar extra's window takes the least
/// height its content allows, and a ScrollView alone allows none.
private struct PopoverStack: Layout {
    struct Scrolls: LayoutValueKey { static let defaultValue = false }
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: heights(width, subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (view, height) in zip(subviews, heights(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    private func heights(_ width: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let others = zip(subviews, ideal).filter { !$0.0[Scrolls.self] }.map(\.1).reduce(0, +)
        return zip(subviews, ideal).map { $0[Scrolls.self] ? min($1, max(0, cap - others)) : $1 }
    }
}

/// Another machine's line under the header: the action running there, or why its actions wait,
/// with a way to read it now.
private struct HostLine: View {
    let store: Store
    let host: String

    var body: some View {
        HStack(spacing: 6) {
            if let words = store.hostReader.machines[host]?.acting?.words {
                ProgressView().controlSize(.mini)
                Text(words)
            } else if let blocked = store.hostReader.blocked(host) {
                Text(blocked)
                Spacer()
                Button("Refresh") { store.hostReader.read(host) }.controlSize(.small)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.bottom, 6)
    }
}

/// Hands over the screen its window is on, and again whenever the window moves to another.
private struct ScreenProbe: NSViewRepresentable {
    let found: @MainActor (NSScreen?) -> Void

    func makeNSView(context: Context) -> Probe { Probe(found) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        let found: @MainActor (NSScreen?) -> Void
        private var observer: NSObjectProtocol?

        init(_ found: @escaping @MainActor (NSScreen?) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map(NotificationCenter.default.removeObserver)
            observer = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            report()
        }

        // After the update that moved it: the popover's state changes outside a view update.
        private func report() { Task { @MainActor in found(window?.screen) } }
    }
}

private struct UnavailableView: View {
    let state: String
    let fix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(state, systemImage: "exclamationmark.triangle").font(.headline)
            Text(fix).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}
