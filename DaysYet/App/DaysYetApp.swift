import SwiftUI

@main
struct DaysYetApp: App {
    @StateObject private var store = ProfileStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if store.needsRecovery {
                    ProfileRecoveryView(store: store)
                } else {
                    RootView().environmentObject(store)
                }
            }
            .tint(.accentColor)
        }
    }
}
