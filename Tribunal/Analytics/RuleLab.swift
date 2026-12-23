import Foundation

/// The variants the Rule Lab compares, each run for both entry types over the same bars.
enum RuleLab {
    struct Variant: Sendable, Identifiable {
        let id: String
        let name: String
        let uptrend: Bool
        let market: Bool
        let stop: Backtester.Stop
    }

    static let variants: [Variant] = [
        Variant(id: "base", name: "No filters, 2x ATR stop", uptrend: false, market: false, stop: .atr(multiple: 2)),
        Variant(id: "market", name: "Market healthy only", uptrend: false, market: true, stop: .atr(multiple: 2)),
        Variant(id: "stage2", name: "Stage 2 only", uptrend: true, market: false, stop: .atr(multiple: 2)),
        Variant(id: "stage2market", name: "Stage 2 + market healthy", uptrend: true, market: true, stop: .atr(multiple: 2)),
        Variant(id: "structure", name: "Stage 2 + market, structure stop (10% cap)", uptrend: true, market: true, stop: .structure(maxPercent: 10)),
    ]

    struct Row: Sendable, Identifiable {
        var id: String { variant.id + entry.rawValue }
        let variant: Variant
        let entry: Backtester.Entry
        let stats: Backtester.Stats
        /// The same trades split by entry date at the middle of the test window, as a stability check.
        let firstHalf: Backtester.Stats
        let secondHalf: Backtester.Stats
    }

    struct Report: Sendable {
        let rows: [Row]
        /// Mean buy-and-hold return over the same window (first tradable bar to the last), across tickers.
        let buyAndHoldPercent: Double?
        let tickers: Int
        let years: Double
    }

    static func run(bars: [String: [Bar]], spy: [Bar]) -> Report {
        let health = Backtester.marketHealth(spy)
        let usable = spy.dropFirst(TrendStage.minimumBars).map(\.time)
        let cutoff = usable.isEmpty ? Date.distantFuture : usable[usable.count / 2]
        var rows: [Row] = []
        for entry in Backtester.entries {
            for variant in variants {
                var trades: [Backtester.Trade] = []
                var skipped = 0
                for (symbol, series) in bars.sorted(by: { $0.key < $1.key }) {
                    var rules = Backtester.Rules(entry: entry)
                    rules.requireUptrend = variant.uptrend
                    rules.requireMarketHealthy = variant.market
                    rules.stop = variant.stop
                    let output = Backtester.run(symbol: symbol, bars: series, marketHealthy: health, rules: rules)
                    trades += output.trades
                    skipped += output.skippedWideStop
                }
                rows.append(Row(
                    variant: variant, entry: entry, stats: Backtester.stats(trades, skippedWideStop: skipped),
                    firstHalf: Backtester.stats(trades.filter { $0.entryDate < cutoff }),
                    secondHalf: Backtester.stats(trades.filter { $0.entryDate >= cutoff })
                ))
            }
        }
        let holds = bars.values.compactMap { series -> Double? in
            guard series.count > TrendStage.minimumBars, let last = series.last else { return nil }
            let start = series[TrendStage.minimumBars].close
            return start > 0 ? (last.close / start - 1) * 100 : nil
        }
        let span = bars.values.first.map { Double($0.count - TrendStage.minimumBars) / 252 } ?? 0
        return Report(rows: rows, buyAndHoldPercent: holds.isEmpty ? nil : holds.reduce(0, +) / Double(holds.count), tickers: bars.count, years: span)
    }
}

extension Backtester {
    static let entries: [Entry] = Entry.allCases
}
