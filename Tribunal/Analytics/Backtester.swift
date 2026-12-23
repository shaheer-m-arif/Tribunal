import Foundation

/// Replays deterministic entry and exit rules over daily bars, so a rule is kept or dropped on evidence, not on a repo's say-so.
/// Fills follow the conservative conventions seen in the repos we studied: the signal is read at a close, the entry fills at the
/// next open with slippage and fees, stops and targets are checked on daily highs and lows, and a bar that touches both counts
/// as the stop first (daily_stock_analysis). Fees 0.02% and slippage 5 bps per side (tick-stock-panel). Pure: no I/O.
enum Backtester {
    enum Entry: String, Codable, Sendable, CaseIterable {
        /// Close above the prior 20-day high.
        case breakout = "Breakout (20-day high)"
        /// RSI(14) under 40 while the close is above the 200-day average.
        case pullback = "Pullback (RSI under 40, above 200-day)"
    }

    enum Stop: Codable, Sendable, Equatable {
        case atr(multiple: Double)
        /// Higher of the 10-day low and the 50-day average; the trade is skipped when that stop is wider than `maxPercent`.
        case structure(maxPercent: Double)
    }

    struct Rules: Codable, Sendable, Equatable {
        var entry: Entry
        var requireUptrend = false
        var requireMarketHealthy = false
        var stop: Stop = .atr(multiple: 2)
        var targetR = 2.0
        var maxHoldDays = 20
        var feeBps = 2.0
        var slippageBps = 5.0
    }

    enum ExitReason: String, Codable, Sendable { case stop, target, time }

    struct Trade: Codable, Sendable, Equatable {
        let symbol: String
        let entryIndex: Int
        let exitIndex: Int
        let entryDate: Date
        /// Net R multiple after fees and slippage.
        let r: Double
        let reason: ExitReason
    }

    struct Stats: Codable, Sendable, Equatable {
        let trades: Int
        let winRate: Double
        let expectancyR: Double
        let profitFactor: Double?
        let maxDrawdownR: Double
        let averageHoldDays: Double
        let skippedWideStop: Int

        var reading: String {
            if trades < 30 { return "too few trades to read" }
            if trades < 100 { return "early hint only" }
            return "enough trades to weigh"
        }
    }

    static func stats(_ trades: [Trade], skippedWideStop: Int = 0) -> Stats {
        guard !trades.isEmpty else {
            return Stats(trades: 0, winRate: 0, expectancyR: 0, profitFactor: nil, maxDrawdownR: 0, averageHoldDays: 0, skippedWideStop: skippedWideStop)
        }
        let ordered = trades.sorted { $0.entryDate < $1.entryDate }
        let wins = ordered.filter { $0.r > 0 }
        let grossWin = wins.reduce(0) { $0 + $1.r }
        let grossLoss = ordered.filter { $0.r <= 0 }.reduce(0) { $0 + abs($1.r) }
        var equity = 0.0, peak = 0.0, drawdown = 0.0
        for trade in ordered {
            equity += trade.r
            peak = max(peak, equity)
            drawdown = max(drawdown, peak - equity)
        }
        return Stats(
            trades: ordered.count, winRate: Double(wins.count) / Double(ordered.count) * 100,
            expectancyR: ordered.reduce(0) { $0 + $1.r } / Double(ordered.count),
            profitFactor: grossLoss > 0 ? grossWin / grossLoss : nil,
            maxDrawdownR: drawdown,
            averageHoldDays: Double(ordered.reduce(0) { $0 + ($1.exitIndex - $1.entryIndex + 1) }) / Double(ordered.count),
            skippedWideStop: skippedWideStop
        )
    }

    struct Output: Sendable {
        let trades: [Trade]
        let skippedWideStop: Int
    }

    /// `marketHealthy[d]` is keyed by the New York day string; a missing day counts as unhealthy when the rule is on.
    static func run(symbol: String, bars: [Bar], marketHealthy: [String: Bool], rules: Rules) -> Output {
        let n = bars.count
        guard n > TrendStage.minimumBars + rules.maxHoldDays + 2 else { return Output(trades: [], skippedWideStop: 0) }
        let series = TrendStage.Series(bars)
        let rsi = Indicators.rsi(series.closes)
        let atr = Indicators.atr(bars)
        let slip = rules.slippageBps / 10_000, fee = rules.feeBps / 10_000

        var trades: [Trade] = []
        var skipped = 0
        var i = TrendStage.minimumBars
        while i < n - 2 {
            guard let reading = series.reading(at: i) else { i += 1; continue }
            if rules.requireUptrend && !reading.phase.isUptrend { i += 1; continue }
            if rules.requireMarketHealthy && marketHealthy[ExchangeTime.dayString(bars[i].time)] != true { i += 1; continue }
            guard signal(rules.entry, at: i, bars: bars, rsi: rsi, sma200: series.sma200) else { i += 1; continue }

            // Entry: next open, plus slippage and fee.
            let rawEntry = bars[i + 1].open
            let entry = rawEntry * (1 + slip + fee)
            let stopLevel: Double?
            switch rules.stop {
            case .atr(let multiple):
                stopLevel = atr[i].map { bars[i].close - multiple * $0 }
            case .structure(let maxPercent):
                let lowest = bars[(i - 9)...i].map(\.low).min() ?? 0
                let level = max(lowest, series.sma50[i] ?? 0) * 0.995
                stopLevel = (rawEntry - level) / rawEntry * 100 > maxPercent ? nil : level
                if stopLevel == nil, level < rawEntry { skipped += 1 }
            }
            guard let stop = stopLevel, stop < rawEntry, entry > stop else { i += 1; continue }
            let risk = entry - stop
            let target = rawEntry + rules.targetR * (rawEntry - stop)

            var exitIndex = min(n - 1, i + rules.maxHoldDays)
            var exitPrice = bars[exitIndex].close
            var reason = ExitReason.time
            var j = i + 1
            while j <= min(n - 1, i + rules.maxHoldDays) {
                let bar = bars[j]
                if bar.low <= stop {                       // stop first when a bar touches both
                    exitIndex = j; exitPrice = min(bar.open, stop); reason = .stop; break
                }
                if bar.high >= target {
                    exitIndex = j; exitPrice = max(bar.open, target); reason = .target; break
                }
                j += 1
            }
            let net = exitPrice * (1 - slip - fee)
            trades.append(Trade(symbol: symbol, entryIndex: i + 1, exitIndex: exitIndex, entryDate: bars[i + 1].time, r: (net - entry) / risk, reason: reason))
            i = max(exitIndex, i + 1)
        }
        return Output(trades: trades, skippedWideStop: skipped)
    }

    private static func signal(_ entry: Entry, at i: Int, bars: [Bar], rsi: [Double?], sma200: [Double?]) -> Bool {
        switch entry {
        case .breakout:
            guard i >= 20 else { return false }
            let priorHigh = bars[(i - 20)..<i].map(\.high).max() ?? .infinity
            return bars[i].close > priorHigh
        case .pullback:
            guard let r = rsi[i], let s200 = sma200[i] else { return false }
            return r < 40 && bars[i].close > s200
        }
    }

    /// For each day, whether the market index is in Phase 1 or 2 (the repo's health test; breadth is not available to us).
    static func marketHealth(_ market: [Bar]) -> [String: Bool] {
        let series = TrendStage.Series(market)
        var result: [String: Bool] = [:]
        for i in 0..<market.count {
            if let reading = series.reading(at: i) { result[ExchangeTime.dayString(market[i].time)] = reading.phase.marketHealthy }
        }
        return result
    }
}
