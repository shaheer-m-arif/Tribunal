import Foundation
import Testing
@testable import Tribunal

private func bar(_ day: Int, high: Double, low: Double, close: Double) -> Bar {
    let time = ExchangeTime.date(2026, 12, day) ?? Date()
    return Bar(time: time, open: close, high: high, low: low, close: close, volume: 1)
}

@Suite struct OutcomeGraderTests {
    private let plan = LevelPlan(entry: 100, stop: 95, target: 110, source: "t")

    @Test func goIsAHitWhenPriceRisesPastTheBand() {
        let forward = [bar(2, high: 104, low: 99, close: 103)]
        let grade = OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 1)
        #expect(grade?.result == .hit)
    }

    @Test func smallMovesAreNeutral() {
        let forward = [bar(2, high: 102, low: 99, close: 101)]
        #expect(OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 1)?.result == .neutral)
    }

    @Test func noGoIsAHitWhenPriceFalls() {
        let forward = [bar(2, high: 100, low: 95, close: 96)]
        #expect(OutcomeGrader.grade(verdict: .noGo, runPrice: 100, plan: nil, forward: forward, horizon: 1)?.result == .hit)
    }

    @Test func noGoIsAMissWhenPriceRipsPastTheBand() {
        let forward = [bar(2, high: 106, low: 100, close: 105)]
        #expect(OutcomeGrader.grade(verdict: .noGo, runPrice: 100, plan: nil, forward: forward, horizon: 1)?.result == .miss)
    }

    @Test func waitMakesNoDirectionalClaim() {
        let forward = [bar(2, high: 106, low: 100, close: 105)]
        let grade = OutcomeGrader.grade(verdict: .wait, runPrice: 100, plan: nil, forward: forward, horizon: 1)
        #expect(grade?.result == nil)
        #expect(abs((grade?.returnPercent ?? 0) - 5) < 0.000001)
    }

    @Test func stopTouchedFirst() {
        let forward = [bar(2, high: 101, low: 94, close: 96), bar(3, high: 111, low: 96, close: 110)]
        #expect(OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 2)?.firstTouch == .stop)
    }

    @Test func targetTouchedFirst() {
        let forward = [bar(2, high: 111, low: 99, close: 108), bar(3, high: 108, low: 90, close: 92)]
        #expect(OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 2)?.firstTouch == .target)
    }

    @Test func barTouchingBothCountsAsStop() {
        let forward = [bar(2, high: 112, low: 94, close: 100)]
        #expect(OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 1)?.firstTouch == .ambiguousStop)
    }

    @Test func notEnoughForwardBarsGivesNoGrade() {
        let forward = [bar(2, high: 101, low: 99, close: 100)]
        #expect(OutcomeGrader.grade(verdict: .go, runPrice: 100, plan: plan, forward: forward, horizon: 5) == nil)
    }

    @Test func forwardBarsExcludeTheRunDay() throws {
        let runDay = try #require(ExchangeTime.date(2026, 12, 2, 14, 0))
        let bars = [bar(2, high: 1, low: 1, close: 1), bar(3, high: 1, low: 1, close: 1)]
        #expect(OutcomeGrader.forwardBars(bars, after: runDay).count == 1)
    }

    @Test func smallSamplesAreLabelled() {
        let one = OutcomeGrader.summarize([OutcomeGrader.Grade(horizon: 5, returnPercent: 3, result: .hit, firstTouch: nil)])
        #expect(one.reading == "too few runs to read")
        #expect(one.hitRate == 100)
    }
}
