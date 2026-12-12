import SwiftUI

@main
struct NudgeApp: App {
    @StateObject private var store = ReminderStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onOpenURL { url in
                    store.handleOpenURL(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.reloadFromDiskAndRefresh()
                    }
                }
        }
        // ⌘N (new reminder) and ⌘⇧S (custom snooze for the selected
        // reminder) are bound on the toolbar buttons in ReminderListView so
        // the same shortcuts work in the shared UI on both platforms.
    }
}
