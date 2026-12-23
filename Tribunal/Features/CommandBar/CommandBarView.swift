import SwiftData
import SwiftUI

struct CommandBarView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.startDemo) private var startDemo
    @Query(sort: \WatchItem.sortIndex) private var watchlist: [WatchItem]

    @State private var model: CommandBarModel
    @FocusState private var inputFocused: Bool
    /// False while a terminal is pushed on top, so foregrounding the app does not restart this poll underneath it.
    @State private var isVisible = false

    @Query(sort: \Run.startedAt, order: .reverse) private var runs: [Run]

    let open: (String) -> Void
    let openHistory: () -> Void
    let openRun: (UUID) -> Void
    let openSettings: () -> Void

    init(fmp: FMPClient, open: @escaping (String) -> Void, openHistory: @escaping () -> Void,
         openRun: @escaping (UUID) -> Void, openSettings: @escaping () -> Void) {
        _model = State(initialValue: CommandBarModel(fmp: fmp))
        self.open = open
        self.openHistory = openHistory
        self.openRun = openRun
        self.openSettings = openSettings
    }

    var body: some View {
        List {
            Section {
                inputRow
                if !environment.hasFMPKey {
                    missingKeyRow
                    Button(action: startDemo) {
                        Text("Try the demo. No keys needed.")
                            .font(Theme.small.weight(.bold))
                            .foregroundStyle(Theme.ink)
                    }
                }
                if let error = model.searchError {
                    ErrorBanner(messages: [error])
                        .listRowInsets(EdgeInsets())
                }
                ForEach(model.results) { result in
                    searchRow(result)
                }
            }
            .listRowBackground(Theme.sheet)

            Section {
                if watchlist.isEmpty {
                    Text("Empty. Search a ticker and tap + to add it.")
                        .font(Theme.small)
                        .foregroundStyle(Theme.inkFaint)
                } else {
                    ForEach(watchlist) { item in
                        watchRow(item)
                    }
                    .onDelete(perform: deleteWatchItems)
                }
            } header: {
                sectionHeader("Watchlist")
            }
            .listRowBackground(Theme.sheet)

            Section {
                if runs.isEmpty {
                    Text("No runs yet.")
                        .font(Theme.small)
                        .foregroundStyle(Theme.inkFaint)
                } else {
                    ForEach(runs.prefix(5)) { run in
                        Button { openRun(run.id) } label: {
                            HStack {
                                Text(run.symbol).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).font(Theme.small).foregroundStyle(Theme.inkFaint)
                                Spacer()
                                VerdictBadge(verdict: run.verdict)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                sectionHeader("Recent runs")
            }
            .listRowBackground(Theme.sheet)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshQuotes() }
        .onAppear {
            isVisible = true
            model.watchSymbols = watchlist.map(\.symbol)
            model.startPolling()
        }
        .onDisappear {
            isVisible = false
            model.stopPolling()
        }
        .onChange(of: watchlist.map(\.symbol)) { _, symbols in
            model.watchSymbols = symbols
            Task { await model.refreshQuotes() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isVisible { model.startPolling() } else { model.stopPolling() }
        }
    }

    // MARK: - Rows

    private var inputRow: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            Text(">")
                .font(Theme.body.weight(.bold))
                .foregroundStyle(Theme.inkSoft)
            TextField("TICKER OR COMPANY", text: $model.query)
                .font(Theme.body)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($inputFocused)
                .onChange(of: model.query) { _, _ in model.queryChanged() }
                .onSubmit(submit)
            if model.isSearching {
                ProgressView().controlSize(.small)
            } else if !model.query.isEmpty {
                Button {
                    model.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
    }

    private var missingKeyRow: some View {
        Button(action: openSettings) {
            HStack {
                Text("FMP key missing. Add it in Settings.")
                    .font(Theme.small)
                    .foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.inkFaint)
            }
        }
    }

    private func searchRow(_ result: FMPSearchResult) -> some View {
        HStack(spacing: 10) {
            Button {
                openSymbol(result.symbol)
            } label: {
                HStack(spacing: 10) {
                    Text(result.symbol)
                        .font(Theme.body.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(minWidth: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(result.name ?? "")
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(1)
                        Text([result.exchange, result.currency].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.small)
                            .foregroundStyle(Theme.inkFaint)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            let watched = watchlist.contains { $0.symbol == result.symbol }
            Button {
                addToWatchlist(result.symbol)
            } label: {
                Image(systemName: watched ? "checkmark" : "plus")
                    .foregroundStyle(watched ? Theme.inkFaint : Theme.ink)
            }
            .buttonStyle(.borderless)
            .disabled(watched)
            .accessibilityLabel(watched ? "On watchlist" : "Add to watchlist")
        }
    }

    private func watchRow(_ item: WatchItem) -> some View {
        let quote = model.quotes[item.symbol]
        let error = model.quoteErrors[item.symbol]
        return Button {
            open(item.symbol)
        } label: {
            HStack(spacing: 10) {
                Text(item.symbol)
                    .font(Theme.body.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(minWidth: 64, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    if let quote {
                        Text("as of \(Fmt.clock(quote.fetchedAt))")
                            .font(Theme.small)
                            .foregroundStyle(Theme.inkFaint)
                    }
                    if error != nil {
                        Text("quote failed")
                            .font(Theme.small)
                            .foregroundStyle(Theme.loss)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.price(quote?.value.price))
                        .font(Theme.body)
                        .foregroundStyle(Theme.ink)
                    Text(Fmt.percent(quote?.value.changePercentage))
                        .font(Theme.small)
                        .foregroundStyle(Theme.direction(quote?.value.changePercentage))
                }
                .monospacedDigit()
                VerdictBadge(verdict: item.lastVerdict)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(Theme.label)
            .foregroundStyle(Theme.inkFaint)
    }

    // MARK: - Actions

    private func submit() {
        if let normalized = TickerSymbol.normalize(model.query) {
            openSymbol(normalized)
        } else if let first = model.results.first {
            openSymbol(first.symbol)
        }
    }

    private func openSymbol(_ symbol: String) {
        inputFocused = false
        model.clearSearch()
        open(symbol)
    }

    private func addToWatchlist(_ symbol: String) {
        guard !watchlist.contains(where: { $0.symbol == symbol }) else { return }
        let nextIndex = (watchlist.map(\.sortIndex).max() ?? -1) + 1
        modelContext.insert(WatchItem(symbol: symbol, sortIndex: nextIndex))
    }

    private func deleteWatchItems(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(watchlist[index])
        }
    }
}

/// Last-verdict badge. Neutral dash until the Tribunal has run on the name.
struct VerdictBadge: View {
    let verdict: String?

    var body: some View {
        switch verdict ?? "" {
        case "GO": Chip(text: "GO", color: Theme.gain)
        case "GO_HALF": Chip(text: "GO½", color: Theme.gain)
        case "WAIT": Chip(text: "WAIT", color: Theme.ink)
        case "NO_GO": Chip(text: "NO-GO", color: Theme.loss)
        default: Chip(text: "—", color: Theme.inkFaint)
        }
    }
}
