import Foundation

/// Validates proposed levels against the snapshot's computed levels and ATR (CLAUDE.md §3: "the Judge validates each level").
enum LevelValidator {
    /// Prices a level may legitimately match: computed S/R, the current price, moving averages, Bollinger bands, VWAP, 52-week and session extremes.
    static func references(_ snapshot: TickerSnapshot) -> [Double] {
        var prices = snapshot.supports.map(\.price) + snapshot.resistances.map(\.price) + [snapshot.price]
        let ids = ["tech.sma20", "tech.sma50", "tech.sma200", "tech.ema9", "tech.ema21", "tech.bb_upper", "tech.bb_mid", "tech.bb_lower",
                   "tech.vwap", "px.high_52w", "px.low_52w", "px.prev_close", "px.day_high", "px.day_low"]
        prices += ids.compactMap { snapshot.fact($0) }
        return prices
    }

    /// Tolerance for "matches a snapshot level": a quarter of an ATR.
    static func tolerance(_ snapshot: TickerSnapshot) -> Double? {
        snapshot.atr.map { $0 * 0.25 }
    }

    static func matchesReference(_ level: Double, snapshot: TickerSnapshot) -> Bool {
        guard let tolerance = tolerance(snapshot) else { return false }
        return references(snapshot).contains { abs($0 - level) <= tolerance }
    }

    /// Returns a plan when entry, stop and target all pass; nil otherwise.
    static func validate(entry: Double?, stop: Double?, target: Double?, snapshot: TickerSnapshot, source: String) -> LevelPlan? {
        guard let entry, let stop, let target, let atr = snapshot.atr, atr > 0 else { return nil }
        guard stop < entry, entry < target else { return nil }
        guard [entry, stop, target].allSatisfy({ matchesReference($0, snapshot: snapshot) }) else { return nil }
        // Entry within a sane distance of the live price: a pullback entry up to 2 ATR below, or up to half an ATR above.
        guard entry >= snapshot.price - 2 * atr, entry <= snapshot.price + 0.5 * atr else { return nil }
        // Stop between half an ATR and five ATR below entry.
        let risk = entry - stop
        guard risk >= 0.5 * atr, risk <= 5 * atr else { return nil }
        return LevelPlan(entry: entry, stop: stop, target: target, source: source)
    }
}
