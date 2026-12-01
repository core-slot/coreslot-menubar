import CoreslotKit
import SwiftUI

extension EnvironmentValues {
    /// Shows every row's hover actions at once, for looking at the popover without a pointer.
    @Entry var revealsRowActions = false
    /// Opens the bar split by job, the first job's row as if under the pointer.
    @Entry var opensByJob = false
    /// Opens the outside list.
    @Entry var opensOutside = false
    /// Opens the Docker block.
    @Entry var opensDocker = false
}

/// The popover: header, memory, running, waiting, the last 30 minutes, footer.
struct PopoverView: View {
    let store: Store
    let openTimeline: () -> Void
    /// A click on the bar's Docker part opens the block and lights it for a moment: the popover
    /// does not scroll, so this points at it.
    @State private var dockerLit = false
    @State private var docker = DockerDisclosure()
    @Environment(\.opensDocker) private var opensDocker

    var body: some View {
        // Another machine's detail while it is in Settings; this Mac's otherwise.
        let host = store.shownHost.flatMap { store.hostReader.machines[$0] == nil ? nil : $0 }
        let model = host.map(store.popover(host:)) ?? store.popover
        let here: PopoverModel.Live? = if host == nil, case .live(let l) = model.body { l } else { nil }
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(model: model, openTimeline: openTimeline, host: host) { store.shownHost = nil }
            if let host { HostLine(store: store, host: host) }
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
                MemorySection(model: live.memory, store: store) {
                    docker.open()
                    withAnimation { dockerLit = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        withAnimation { dockerLit = false }
                    }
                }
                WatchLineView(line: live.watch, store: store)
                Divider()
                ListsSection(store: store, live: live)
                if let here { local(here) }
            }
            // Whatever this Mac's reading is, so the other machines stay within reach.
            if host == nil { MachinesSection(store: store) }
            if let here {
                Divider()
                FooterView(totals: here.totals, openTimeline: openTimeline)
            }
        }
        .frame(width: 400)
    }

    /// This Mac's alone: Docker and the last 30 minutes.
    @ViewBuilder private func local(_ live: PopoverModel.Live) -> some View {
        Divider()
        let dockerModel = DockerModel(store.dockerShown)
        if !dockerModel.isEmpty {
            // Closed with the popover, as the outside list is.
            DockerSection(model: dockerModel, disclosure: $docker, highlighted: dockerLit)
                .onAppear { if opensDocker { docker.open() } }
                .onDisappear { docker.close() }
            Divider()
        }
        RecentStrip(model: live.strip)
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
