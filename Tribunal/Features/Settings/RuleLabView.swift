import SwiftUI

@MainActor
@Observable
final class RuleLabModel {
    static let largeCaps = "AAPL MSFT NVDA AMZN GOOGL META AVGO TSLA JPM XOM UNH HD COST PG KO PEP LLY CAT GE WMT CVX INTC PFE NKE VZ DIS BA"
    static let strugglers = "INTC PFE BA DIS NKE VZ T MMM CVS KHC F GM PYPL SNAP WBA PARA UAA LUMN BBWI MRNA ZM DOCU PTON"
    var tickers = largeCaps
    private(set) var running = false
    private(set) var report: RuleLab.Report?
    private(set) var failures: [String] = []
    private(set) var asOf: Date?

    func run(fmp: FMPClient) async {
        guard !running else { return }
        running = true
        report = nil
        failures = []
        defer { running = false }
        let symbols = Array(Set(tickers.uppercased().split { !$0.isLetter && $0 != "." && $0 != "-" }.map(String.init))).sorted()
        guard !symbols.isEmpty else { failures = ["Enter at least one ticker."]; return }
        let days = 365 * 5 + 30
        var fetched: [String: [Bar]] = [:]
        var spy: [Bar] = []
        await withTaskGroup(of: (String, Result<[Bar], Error>).self) { group in
            for symbol in symbols + ["SPY"] {
                group.addTask { (symbol, await Result { try await fmp.dailyBars(symbol, days: days).value }) }
            }
            for await (symbol, result) in group {
                switch result {
                case .success(let bars): if symbol == "SPY" { spy = bars } else { fetched[symbol] = bars }
                case .failure(let error): failures.append("\(symbol): \(error.bannerMessage)")
                }
            }
        }
        guard !spy.isEmpty, !fetched.isEmpty else {
            if failures.isEmpty { failures = ["No data came back."] }
            return
        }
        let bars = fetched, benchmark = spy
        report = await Task.detached { RuleLab.run(bars: bars, spy: benchmark) }.value
        asOf = Date()
    }
}

/// Tests the deterministic rules on our own data: pooled trades over about five years, with fees, slippage and next-open fills.
struct RuleLabView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = RuleLabModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s24) {
                ErrorBanner(messages: model.failures)
                Panel("Tickers") {
                    TextField("Tickers", text: Bindable(model).tickers, axis: .vertical)
                        .font(Theme.ref).foregroundStyle(Theme.ink).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    HStack {
                        Button("Large caps") { model.tickers = RuleLabModel.largeCaps }.buttonStyle(.bordered).tint(Theme.inkSoft)
                        Button("Strugglers") { model.tickers = RuleLabModel.strugglers }.buttonStyle(.bordered).tint(Theme.inkSoft)
                        Button("Both") { model.tickers = RuleLabModel.largeCaps + " " + RuleLabModel.strugglers }.buttonStyle(.bordered).tint(Theme.inkSoft)
                    }
                    .font(Theme.small)
                    Button(model.running ? "Running" : "Run the lab") { Task { await model.run(fmp: environment.fmp) } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(model.running || !environment.hasFMPKey)
                    Text("Fetches about five years of daily bars live for each ticker and SPY. Nothing is stored.").font(Theme.small).foregroundStyle(Theme.inkFaint)
                }
                if let report = model.report { results(report) }
            }
            .padding(Theme.Space.s16)
        }
        .background(Theme.paper)
        .navigationTitle("Rule lab")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func results(_ report: RuleLab.Report) -> some View {
        ForEach(Backtester.entries, id: \.self) { entry in
            Panel(entry.rawValue) {
                ForEach(report.rows.filter { $0.entry == entry }) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.variant.name).font(Theme.body).foregroundStyle(Theme.ink)
                        if row.stats.trades == 0 {
                            Text("No trades.").font(Theme.small).foregroundStyle(Theme.inkSoft)
                        } else {
                            HStack {
                                Text("\(row.stats.trades) trades, \(String(format: "%.1f", row.stats.winRate))% won").font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
                                Spacer()
                                Text("\(String(format: "%+.2f", row.stats.expectancyR)) R per trade").font(Theme.small).monospacedDigit()
                                    .foregroundStyle(row.stats.expectancyR >= 0 ? Theme.gain : Theme.loss)
                            }
                            Text("First half \(String(format: "%+.2f", row.firstHalf.expectancyR)) R over \(row.firstHalf.trades) trades, second half \(String(format: "%+.2f", row.secondHalf.expectancyR)) R over \(row.secondHalf.trades).")
                                .font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
                            Text("Profit factor \(row.stats.profitFactor.map { String(format: "%.2f", $0) } ?? Fmt.dash), worst drawdown \(String(format: "%.1f", row.stats.maxDrawdownR)) R, held \(String(format: "%.0f", row.stats.averageHoldDays)) days\(row.stats.skippedWideStop > 0 ? ", \(row.stats.skippedWideStop) skipped for a wide stop" : ""). \(row.stats.reading.prefix(1).uppercased() + row.stats.reading.dropFirst()).")
                                .font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkFaint)
                        }
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
                }
            }
        }
        Panel("Read this first") {
            if let hold = report.buyAndHoldPercent {
                Text("Buying and holding the same \(report.tickers) tickers over the same \(Fmt.price(report.years)) years returned about \(Fmt.price(hold))% on average.").font(Theme.small).foregroundStyle(Theme.ink)
            }
            Text("R is one unit of risk, the distance from entry to stop; a 2R target pays twice what the stop loses. Costs: 0.02% fee and 0.05% slippage each way. A bar that touches both stop and target counts as the stop. Trades are pooled across tickers and overlap in time, so the numbers are optimistic about independence.")
                .font(Theme.small).foregroundStyle(Theme.inkSoft)
            Text("Today's large caps are the ones that survived and grew, which flatters any trend rule; add some names that struggled before trusting a result. Under 30 trades says nothing; under 100 is a hint.")
                .font(Theme.small).foregroundStyle(Theme.inkSoft)
        }
    }
}
