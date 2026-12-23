import Foundation
import Testing
@testable import Tribunal

@Suite struct PositionReviewTests {
    private func math(price: Double = 80, accountValue: Double? = 10_000) -> PositionMath {
        PositionMath.compute(HoldingInput(shares: 10, avgCost: 100), price: price, accountValue: accountValue)!
    }

    @Test func mathIsExact() {
        let m = math()
        #expect(m.costBasis == 1000)
        #expect(m.marketValue == 800)
        #expect(m.pnl == -200)
        #expect(abs(m.pnlPercent + 20) < 1e-9)
        #expect(abs((m.weightPercent ?? 0) - 8) < 1e-9)
        #expect(m.avgAfterDoubling == 90)
    }

    @Test func invalidInputGivesNil() {
        #expect(PositionMath.compute(HoldingInput(shares: 0, avgCost: 10), price: 5, accountValue: nil) == nil)
        #expect(PositionMath.compute(HoldingInput(shares: 1, avgCost: 10), price: 0, accountValue: nil) == nil)
    }

    @Test func addingIsBlockedUnlessVerdictAllowsIt() {
        for verdict in [Verdict.noGo, .wait] {
            let r = PositionEnforcer.enforce(judgeAction: .buyMore, verdict: verdict, math: math(), maxPositionPercent: 15)
            #expect(r.action == .hold)
            #expect(!r.notes.isEmpty)
        }
        #expect(PositionEnforcer.enforce(judgeAction: .dca, verdict: .goHalf, math: math(), maxPositionPercent: 15).action == .dca)
        #expect(PositionEnforcer.enforce(judgeAction: .buyMore, verdict: nil, math: math(), maxPositionPercent: 15).action == .hold)
    }

    @Test func sellAndHoldAreNeverBlocked() {
        #expect(PositionEnforcer.enforce(judgeAction: .sell, verdict: .go, math: math(), maxPositionPercent: 15).action == .sell)
        #expect(PositionEnforcer.enforce(judgeAction: .sell, verdict: .noGo, math: math(), maxPositionPercent: 15).action == .sell)
        #expect(PositionEnforcer.enforce(judgeAction: .hold, verdict: .noGo, math: math(), maxPositionPercent: 15).action == .hold)
    }

    @Test func positionCapBlocksAdds() {
        let big = math(price: 80, accountValue: 4_000) // 800 of 4000 = 20%
        let r = PositionEnforcer.enforce(judgeAction: .buyMore, verdict: .go, math: big, maxPositionPercent: 15)
        #expect(r.action == .hold)
    }

    @Test func missingActionDefaultsToHold() {
        #expect(PositionEnforcer.enforce(judgeAction: nil, verdict: .go, math: math(), maxPositionPercent: 15).action == .hold)
        #expect(PositionAction.parse("buy more") == .buyMore)
        #expect(PositionAction.parse("nonsense") == nil)
    }
}
