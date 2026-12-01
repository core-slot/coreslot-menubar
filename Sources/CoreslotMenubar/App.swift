import CoreslotKit
import SwiftUI

@main
enum Main {
    static func main() {
        #if DEBUG
        if Present.runIfAsked(CommandLine.arguments) { return }
        #endif
        CoreslotApp.main()
    }
}

struct CoreslotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: delegate.store, openTimeline: delegate.showTimeline)
                .background(WindowVisibility { delegate.store.setVisible(.popover, $0) })
        } label: {
            MenuBarLabel(store: delegate.store, delegate: delegate)
        }
        .menuBarExtraStyle(.window)

        Window("Timeline", id: "timeline") {
            TimelineView(store: delegate.store)
                .background(WindowVisibility { delegate.store.setVisible(.timeline, $0) })
                .onAppear { delegate.timelineOpen(true) }
                .onDisappear { delegate.timelineOpen(false) }
        }
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(store: delegate.store, loginItem: delegate.loginItem)
        }
    }
}

private struct MenuBarLabel: View {
    let store: Store
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: store.icon, count: store.waitingCount))
            .accessibilityLabel(MenuBarIcon.words(store.icon, count: store.waitingCount))
            .onAppear { delegate.openTimeline = { openWindow(id: "timeline") } }
    }
}
