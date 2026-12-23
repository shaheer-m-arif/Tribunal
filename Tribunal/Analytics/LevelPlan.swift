import Foundation

/// Entry, stop and target computed deterministically from the snapshot's support and resistance levels.
/// Used as the fallback when the Quant's proposed levels fail validation, so the R:R gate always has honest numbers.
struct LevelPlan: Codable, Sendable, Equatable {
    let entry: Double
    let stop: Double
    let target: Double
    /// "quant" when the Quant's levels validated; "deterministic" for this fallback.
    let source: String

    var risk: Double { entry - stop }
    var reward: Double { target - entry }
    var rewardToRisk: Double? { risk > 0 ? reward / risk : nil }
    var stopDistancePercent: Double? { entry > 0 ? risk / entry * 100 : nil }
}

enum LevelPlanner {
    /// Long-side plan. Entry is the current price. The stop goes half an ATR below the nearest support that is
    /// between 1 and 4 ATR away (else 2 ATR under price). The target is the nearest resistance, else the 52-week high,
    /// else 3 ATR above. Nothing is tuned to pass the reward:risk gate.
    static func plan(price: Double, atr: Double?, supports: [Level], resistances: [Level], high52: Double?) -> LevelPlan? {
        guard let atr, atr > 0, price > 0 else { return nil }
        var stop = price - 2 * atr
        for support in supports.sorted(by: { $0.price > $1.price }) {
            let candidate = support.price - 0.5 * atr
            let distance = price - candidate
            if distance >= atr && distance <= 4 * atr {
                stop = candidate
                break
            }
        }
        let target: Double
        if let resistance = resistances.min(by: { $0.price < $1.price }) {
            target = resistance.price
        } else if let high52, high52 > price * 1.001 {
            target = high52
        } else {
            target = price + 3 * atr
        }
        guard stop > 0, target > price else { return nil }
        return LevelPlan(entry: price, stop: stop, target: target, source: "deterministic")
    }
}
