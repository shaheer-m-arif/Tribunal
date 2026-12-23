import SwiftData
import SwiftUI

enum AppRoute: Hashable {
    case ticker(String)
    case history
    case run(UUID)
    case ruleLab
}

struct TickerRoute: Hashable {
    let symbol: String
}

struct RootView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var path = NavigationPath()
    @State private var showSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            CommandBarView(
                fmp: environment.fmp,
                open: { symbol in path.append(TickerRoute(symbol: symbol)) },
                openHistory: { path.append(AppRoute.history) },
                openRun: { id in path.append(AppRoute.run(id)) },
                openSettings: { showSettings = true }
            )
            .navigationDestination(for: TickerRoute.self) { route in
                TerminalView(symbol: route.symbol, fmp: environment.fmp)
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .history:
                    HistoryView(openRun: { id in path.append(AppRoute.run(id)) })
                case .run(let id):
                    StoredRunView(id: id)
                case .ruleLab:
                    RuleLabView()
                case .ticker(let symbol):
                    TerminalView(symbol: symbol, fmp: environment.fmp)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Wordmark()
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        path.append(AppRoute.history)
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("History")
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .background(Theme.paper)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }
}
