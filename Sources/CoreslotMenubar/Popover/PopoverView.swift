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
        let model = store.popover
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(model: model, openTimeline: openTimeline)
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
                Divider()
                FooterView(totals: live.totals, openTimeline: openTimeline)
            }
        }
        .frame(width: 400)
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
