import Foundation

enum PositionAction: String, Codable, Sendable, CaseIterable {
    case hold = "HOLD"
    case sell = "SELL"
    case buyMore = "BUY_MORE"
    case dca = "DCA"

    var label: String {
        switch self {
        case .hold: "HOLD"
        case .sell: "SELL"
        case .buyMore: "BUY MORE"
        case .dca: "DCA"
        }
    }

    var addsShares: Bool { self == .buyMore || self == .dca }

    static func parse(_ text: String?) -> PositionAction? {
        guard let text else { return nil }
        let key = text.uppercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_")
        return PositionAction(rawValue: key)
    }
}

struct HoldingInput: Codable, Sendable, Equatable, Hashable {
    let shares: Double
    let avgCost: Double
}

/// Deterministic position arithmetic. The model never computes any of this.
struct PositionMath: Codable, Sendable, Equatable {
    let shares: Double
    let avgCost: Double
    let price: Double
    let costBasis: Double
    let marketValue: Double
    let pnl: Double
    let pnlPercent: Double
    /// Share of the account in this stock, when an account value is set in Settings.
    let weightPercent: Double?
    /// Average cost if the same number of shares were bought again at the current price.
    let avgAfterDoubling: Double

    static func compute(_ holding: HoldingInput, price: Double, accountValue: Double?) -> PositionMath? {
        guard holding.shares > 0, holding.avgCost > 0, price > 0 else { return nil }
        let cost = holding.shares * holding.avgCost
        let value = holding.shares * price
        let weight = accountValue.flatMap { $0 > 0 ? value / $0 * 100 : nil }
        return PositionMath(
            shares: holding.shares, avgCost: holding.avgCost, price: price, costBasis: cost, marketValue: value,
            pnl: value - cost, pnlPercent: (price / holding.avgCost - 1) * 100, weightPercent: weight,
            avgAfterDoubling: (holding.avgCost + price) / 2
        )
    }
}

/// What the Tribunal says to do with a position already held.
struct PositionReview: Codable, Sendable, Equatable {
    let holding: HoldingInput
    let math: PositionMath
    let judgeAction: PositionAction?
    let action: PositionAction
    let reason: String
    let notes: [String]
}

enum PositionEnforcer {
    /// Adding shares is a new purchase, so it faces the same verdict and position cap as a fresh buy. Selling and holding never do.
    static func enforce(
        judgeAction: PositionAction?, verdict: Verdict?, math: PositionMath, maxPositionPercent: Double
    ) -> (action: PositionAction, notes: [String]) {
        guard let judgeAction else {
            return (.hold, ["The Judge gave no position action, so this defaults to HOLD."])
        }
        guard judgeAction.addsShares else { return (judgeAction, []) }
        if let verdict, verdict.rank < Verdict.goHalf.rank {
            return (.hold, ["The verdict is \(verdict.rawValue.replacingOccurrences(of: "_", with: "-")), so adding to the position is blocked. Held at HOLD."])
        }
        if verdict == nil {
            return (.hold, ["No verdict was reached, so adding to the position is blocked. Held at HOLD."])
        }
        if let weight = math.weightPercent, weight >= maxPositionPercent {
            return (.hold, ["The position is already \(Fmt.price(weight))% of the account, at or over the \(Fmt.price(maxPositionPercent))% cap. Held at HOLD."])
        }
        return (judgeAction, [])
    }
}
