import Foundation

/// Trend phase (Weinstein-style) and the price-only part of Minervini's Trend Template, adapted from the method as
/// automated in RyanJHamby/stock-screener (MIT). Our interpretation, not a copy: the thresholds are the published
/// ones, and the Rule Lab exists to test whether they help on our own data. Pure: no I/O, no LLM.
enum TrendStage {
    enum Phase: String, Codable, Sendable, CaseIterable {
        case baseBuilding = "Phase 1 (base building)"
        case uptrend = "Phase 2 (uptrend)"
        case distribution = "Phase 3 (distribution)"
        case downtrend = "Phase 4 (downtrend)"

        var isUptrend: Bool { self == .uptrend }
        /// Market health in the screener: buy signals only while the index is in Phase 1 or 2.
        var marketHealthy: Bool { self == .baseBuilding || self == .uptrend }
    }

    struct Reading: Codable, Sendable, Equatable {
        let phase: Phase
        /// Price-only template criteria passed, out of 7 (relative strength is a separate fact).
        let templatePassed: Int
        let criteria: [Bool]
    }

    static let templateCriteriaCount = 7
    static let minimumBars = 222

    /// Precomputed moving averages so a whole history can be classified cheaply (used by the backtester).
    struct Series: Sendable {
        let closes: [Double]
        let sma50: [Double?]
        let sma150: [Double?]
        let sma200: [Double?]

        init(_ bars: [Bar]) {
            closes = bars.map(\.close)
            sma50 = Indicators.sma(closes, 50)
            sma150 = Indicators.sma(closes, 150)
            sma200 = Indicators.sma(closes, 200)
        }

        func reading(at i: Int) -> Reading? {
            guard i >= 221, i < closes.count,
                  let s50 = sma50[i], let s150 = sma150[i], let s200 = sma200[i],
                  let s50Prev = sma50[i - 10], let s200Prev = sma200[i - 21] else { return nil }
            let price = closes[i]
            let window = closes[max(0, i - 251)...i]
            guard let high52 = window.max(), let low52 = window.min(), low52 > 0 else { return nil }

            let rising50 = s50 > s50Prev, rising200 = s200 > s200Prev
            let criteria = [
                price > s150 && price > s200,
                s150 > s200,
                rising200,
                s50 > s150 && s150 > s200,
                price > s50,
                price >= low52 * 1.30,
                price >= high52 * 0.75,
            ]
            let phase: Phase
            if price > s50 && s50 > s150 && s150 > s200 && rising200 && rising50 {
                phase = .uptrend
            } else if s50 < s200 && price < s200 && !rising200 && !rising50 {
                phase = .downtrend
            } else if s50 >= s200 && (price < s50 || !rising50) {
                phase = .distribution
            } else {
                phase = .baseBuilding
            }
            return Reading(phase: phase, templatePassed: criteria.filter { $0 }.count, criteria: criteria)
        }
    }

    static func reading(_ bars: [Bar]) -> Reading? {
        guard bars.count >= minimumBars else { return nil }
        return Series(bars).reading(at: bars.count - 1)
    }

    /// 63-trading-day return of the stock minus the benchmark's, in percentage points.
    static func relativeStrength63(asset: [Bar], market: [Bar]) -> Double? {
        guard let a = Indicators.returnOver(asset.map(\.close), bars: 63), let m = Indicators.returnOver(market.map(\.close), bars: 63) else { return nil }
        return a - m
    }
}
