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
    }
}
