import Foundation
import Testing
@testable import Tribunal

private func bar(_ day: Int, o: Double, h: Double, l: Double, c: Double) -> Bar {
    Bar(time: Date(timeIntervalSince1970: 1_600_000_000 + Double(day) * 86_400), open: o, high: h, low: l, close: c, volume: 1_000_000)
}

/// A steady climb long enough for every moving average, then whatever `tail` supplies.
private func climb(_ count: Int, start: Double = 50, step: Double = 0.2) -> [Bar] {
    (0..<count).map { i in
        let c = start + Double(i) * step
        return bar(i, o: c - 0.05, h: c + 0.3, l: c - 0.3, c: c)
    }
}

@Suite struct TrendStageTests {
    @Test func steadyClimbIsPhaseTwoAndPassesTheTemplate() {
        let reading = TrendStage.reading(climb(300))
        #expect(reading?.phase == .uptrend)
        #expect(reading?.templatePassed == 7)
    }

    @Test func steadyDeclineIsPhaseFour() {
        let bars = (0..<300).map { i -> Bar in
            let c = 200 - Double(i) * 0.4
            return bar(i, o: c + 0.05, h: c + 0.3, l: c - 0.3, c: c)
        }
        #expect(TrendStage.reading(bars)?.phase == .downtrend)
        #expect((TrendStage.reading(bars)?.templatePassed ?? 7) <= 2)
    }

    @Test func tooLittleHistoryGivesNoReading() {
        #expect(TrendStage.reading(climb(100)) == nil)
    }

    @Test func relativeStrengthIsTheDifferenceOfReturns() {
        let strong = climb(100, start: 100, step: 1)
        let flat = (0..<100).map { bar($0, o: 100, h: 100.1, l: 99.9, c: 100) }
        let rs = TrendStage.relativeStrength63(asset: strong, market: flat)
        #expect((rs ?? 0) > 40)
    }
}

@Suite struct BacktesterTests {
    private let health: [String: Bool] = [:]

    private func rules(_ stop: Backtester.Stop = .atr(multiple: 2)) -> Backtester.Rules {
        var r = Backtester.Rules(entry: .breakout)
        r.stop = stop
        r.feeBps = 0
        r.slippageBps = 0
        return r
    }

    /// Climb, then force a breakout day followed by the supplied bars.
    private func scenario(_ after: [(Double, Double, Double, Double)]) -> [Bar] {
        var bars = climb(260)
        let base = bars[bars.count - 1].close
        let breakout = base + 3
        bars.append(bar(bars.count, o: base, h: breakout + 0.2, l: base - 0.1, c: breakout))
        for (o, h, l, c) in after { bars.append(bar(bars.count, o: o, h: h, l: l, c: c)) }
        return bars
    }

    @Test func targetHitGivesPlusTwoR() {
        let sig = scenario([]).last!.close
        // Fill at the next open, then a bar that reaches well above any 2R target.
        let bars = scenario([(sig, sig + 20, sig - 0.01, sig + 10)] + Array(repeating: (sig + 10, sig + 10.5, sig + 9.5, sig + 10), count: 25))
        let out = Backtester.run(symbol: "T", bars: bars, marketHealthy: health, rules: rules())
        let trade = out.trades.last { $0.reason == .target }
        #expect(trade != nil)
        #expect(abs((trade?.r ?? 0) - 2) < 0.2)
    }

    @Test func barTouchingBothStopAndTargetCountsAsStop() {
        let sig = scenario([]).last!.close
        let bars = scenario([(sig, sig + 30, sig - 30, sig)] + Array(repeating: (sig, sig + 0.2, sig - 0.2, sig), count: 25))
        let out = Backtester.run(symbol: "T", bars: bars, marketHealthy: health, rules: rules())
        let first = out.trades.first { $0.entryIndex == 261 }
        #expect(first?.reason == .stop)
        #expect((first?.r ?? 0) < 0)
    }

    @Test func costsReduceEveryTrade() {
        let sig = scenario([]).last!.close
        let tail = [(sig, sig + 20, sig - 0.01, sig + 10)] + Array(repeating: (sig + 10, sig + 10.5, sig + 9.5, sig + 10), count: 25)
        let bars = scenario(tail)
        var costly = rules(); costly.feeBps = 20; costly.slippageBps = 20
        let free = Backtester.run(symbol: "T", bars: bars, marketHealthy: health, rules: rules()).trades.first
        let paid = Backtester.run(symbol: "T", bars: bars, marketHealthy: health, rules: costly).trades.first
        #expect((paid?.r ?? 0) < (free?.r ?? 0))
    }

    @Test func marketFilterBlocksTradesWhenUnhealthy() {
        let sig = scenario([]).last!.close
        let bars = scenario([(sig, sig + 20, sig - 0.01, sig + 10)] + Array(repeating: (sig + 10, sig + 10.5, sig + 9.5, sig + 10), count: 25))
        var r = rules(); r.requireMarketHealthy = true
        #expect(Backtester.run(symbol: "T", bars: bars, marketHealthy: [:], rules: r).trades.isEmpty)
    }

    @Test func statsAreComputedCorrectly() {
        let d = Date()
        func t(_ r: Double, _ i: Int) -> Backtester.Trade {
            Backtester.Trade(symbol: "T", entryIndex: i, exitIndex: i + 1, entryDate: d.addingTimeInterval(Double(i)), r: r, reason: .time)
        }
        let s = Backtester.stats([t(2, 0), t(-1, 2), t(-1, 4), t(2, 6)])
        #expect(s.trades == 4)
        #expect(s.winRate == 50)
        #expect(abs(s.expectancyR - 0.5) < 1e-9)
        #expect(s.profitFactor == 2)
        #expect(s.maxDrawdownR == 2)
        #expect(s.reading == "too few trades to read")
    }
}
