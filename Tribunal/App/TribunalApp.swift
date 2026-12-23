import SwiftData
import SwiftUI

@main
struct TribunalApp: App {
    /// Launch with `-demo` to start on the fictional company.
    @State private var environment = ProcessInfo.processInfo.arguments.contains("-demo") ? AppEnvironment.demo() : AppEnvironment()

    var body: some Scene {
        WindowGroup {
            Group {
                if environment.isDemo {
                    // In memory, so demo runs never appear in the real history or cost ledger.
                    RootView()
                        .safeAreaInset(edge: .bottom, spacing: 0) { DemoBanner { environment = AppEnvironment() } }
                        .modelContainer(for: Self.models, inMemory: true, onSetup: Self.seedDemo)
                } else {
                    RootView()
                        .modelContainer(for: Self.models)
                }
            }
            .id(ObjectIdentifier(environment))
            .environment(environment)
            .environment(\.startDemo) { environment = AppEnvironment.demo() }
            .tint(Theme.ink)
            .preferredColorScheme(.dark)
        }
    }

    private static let models: [any PersistentModel.Type] = [WatchItem.self, Run.self, CostEntry.self, Holding.self]

    private static func seedDemo(_ result: Result<ModelContainer, Error>) {
        guard case .success(let container) = result else { return }
        container.mainContext.insert(WatchItem(symbol: DemoMarket.symbol, sortIndex: 0))
    }
}

/// Always on screen in the demo, so nothing in it can be mistaken for a real company or a real AI run.
private struct DemoBanner: View {
    let exit: () -> Void

    var body: some View {
        HStack {
            Text("DEMO · made-up company · scripted analysts")
                .font(Theme.small)
                .foregroundStyle(Theme.paper)
            Spacer()
            Button("Exit", action: exit)
                .font(Theme.small.weight(.bold))
                .foregroundStyle(Theme.paper)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.ink)
    }
}

extension EnvironmentValues {
    @Entry var startDemo: @MainActor () -> Void = {}
}
