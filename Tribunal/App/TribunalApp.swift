import SwiftData
import SwiftUI

@main
struct TribunalApp: App {
    @State private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(environment)
                .tint(Theme.ink)
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: [WatchItem.self, Run.self, CostEntry.self, Holding.self])
    }
}
