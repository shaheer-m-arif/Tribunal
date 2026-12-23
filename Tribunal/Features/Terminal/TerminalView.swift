import SwiftData
import SwiftUI

struct RunRequest: Hashable, Identifiable {
    let id = UUID()
    let symbol: String
    let mode: TradeMode
    let quick: Bool
    let averagingDown: Bool
    var holding: HoldingInput? = nil
    var survey = false
}

struct TerminalView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \WatchItem.sortIndex) private var watchlist: [WatchItem]
    @Query private var holdings: [Holding]

    @State private var model: TerminalModel
    @State private var showDescription = false
    @State private var mode: TradeMode = .swing
    @State private var surveyAll = true
    @State private var quick = false
    @State private var averagingDown = false
    @State private var runRequest: RunRequest?
    @State private var modeSeeded = false

    init(symbol: String, fmp: FMPClient) {
        _model = State(initialValue: TerminalModel(symbol: symbol, fmp: fmp))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s24) {
                ErrorBanner(messages: model.sortedErrors) { model.dismissErrors() }
                TerminalHeaderView(model: model)
                runPanel
                HoldingPanel(symbol: model.symbol, price: model.snapshot?.price, accountValue: environment.settings.data.account.accountValue)
                ChartSection(
                    daily: model.dailyBars?.value ?? [], intraday: model.intradayBars?.value ?? [],
                    snapshot: model.snapshot, plan: model.snapshot?.plan,
                    earningsDates: earningsDates
                )
                if let snapshot = model.snapshot {
                    if let gates = gateOutput {
                        GatesSection(gates: gates.results, sizing: gates.sizing, plan: snapshot.plan)
                    }
                    StatsSection(snapshot: snapshot)
                    NewsSection(news: snapshot.news)
                } else if model.snapshotLoading {
                    HStack { ProgressView().controlSize(.small); Text("Loading fundamentals, analysts and news").font(Theme.small).foregroundStyle(Theme.inkFaint) }
                }
                profilePanel
            }
            .padding(.horizontal, Theme.Space.s16)
            .padding(.vertical, Theme.Space.s12)
        }
        .background(Theme.paper)
        .navigationTitle(model.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleWatch) { Image(systemName: isWatched ? "star.fill" : "star") }
                    .accessibilityLabel(isWatched ? "Remove from watchlist" : "Add to watchlist")
            }
        }
        .navigationDestination(item: $runRequest) { request in
            RunView(request: request)
        }
        .refreshable { await reload() }
        .task {
            if !modeSeeded { mode = environment.settings.data.defaultMode; quick = environment.settings.data.quickMode; modeSeeded = true }
            await reload()
            model.startPolling()
        }
        .onDisappear { model.stopPolling() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await reload(); model.startPolling() }
            default:
                model.stopPolling()
            }
        }
    }

    private func reload() async {
        async let header: Void = model.load()
        async let snapshot: Void = model.loadSnapshot(zoya: environment.zoya, algorithms: environment.algorithms.enabledSources(), mode: mode)
        _ = await (header, snapshot)
    }

    // MARK: - Run launcher

    private var runPanel: some View {
        Panel("Tribunal") {
            Toggle("All scenarios (recommended)", isOn: $surveyAll).font(Theme.small).tint(Theme.ink)
            if !surveyAll {
                HStack {
                    Text("Mode").font(Theme.small).foregroundStyle(Theme.inkSoft)
                    Spacer()
                    Picker("Mode", selection: $mode) {
                        ForEach(TradeMode.allCases) { Text($0.displayName).tag($0) }
                    }
                    .tint(Theme.ink)
                }
            }
            Toggle("Quick mode (Quant, Bear, Judge)", isOn: $quick).font(Theme.small).tint(Theme.ink)
            Toggle("Already holding, averaging down", isOn: $averagingDown).font(Theme.small).tint(Theme.ink)
            if !environment.hasClaudeKey {
                Text("Add your Claude API key in Settings to run the Tribunal.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
            Button("Run the Tribunal") {
                let held = currentHolding
                let underwater = held.map { h in (model.snapshot?.price).map { $0 < h.avgCost } ?? false } ?? false
                runRequest = RunRequest(symbol: model.symbol, mode: mode, quick: quick, averagingDown: averagingDown || underwater, holding: held, survey: surveyAll)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!environment.hasClaudeKey || !environment.hasFMPKey)
        }
    }

    private var currentHolding: HoldingInput? {
        holdings.first { $0.symbol == model.symbol.uppercased() }.map { HoldingInput(shares: $0.shares, avgCost: $0.avgCost) }
    }

    private var gateOutput: (results: [GateResult], sizing: Sizing?)? {
        guard let snapshot = model.snapshot else { return nil }
        let settings = environment.settings.data
        let input = GateInput(snapshot: snapshot, mode: mode, settings: settings, plan: snapshot.plan,
                              averagingDown: averagingDown, restricted: environment.restricted)
        let sizing = snapshot.plan.flatMap { Sizing.compute(account: settings.account, gates: settings.gates, plan: $0) }
        return (GateEngine.evaluate(input), sizing)
    }

    private var earningsDates: [Date] {
        (model.snapshot?.earnings ?? []).compactMap { ExchangeTime.parse($0.date) }
    }

    // MARK: - Profile

    @ViewBuilder
    private var profilePanel: some View {
        if let profile = model.profile?.value {
            Panel("Profile") {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    profileRow("SECTOR", profile.sector)
                    profileRow("INDUSTRY", profile.industry)
                    profileRow("EXCHANGE", profile.exchangeFullName ?? profile.exchange)
                    profileRow("COUNTRY", profile.country)
                    profileRow("CURRENCY", profile.currency)
                }
                if let description = profile.description, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(showDescription ? nil : 3)
                        .onTapGesture { showDescription.toggle() }
                }
            }
        }
    }

    private func profileRow(_ label: String, _ value: String?) -> some View {
        GridRow {
            Text(label).font(Theme.label).foregroundStyle(Theme.inkFaint)
            Text(value ?? Fmt.dash).font(Theme.small).foregroundStyle(Theme.ink)
        }
    }

    // MARK: - Watchlist

    private var isWatched: Bool { watchlist.contains { $0.symbol == model.symbol } }

    private func toggleWatch() {
        if let existing = watchlist.first(where: { $0.symbol == model.symbol }) {
            modelContext.delete(existing)
        } else {
            let nextIndex = (watchlist.map(\.sortIndex).max() ?? -1) + 1
            modelContext.insert(WatchItem(symbol: model.symbol, sortIndex: nextIndex))
        }
    }
}
