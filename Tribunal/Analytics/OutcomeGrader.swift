import Foundation

/// Grades a past run against what the stock actually did next. Method adapted from daily_stock_analysis's
/// backtest engine (MIT): forward windows of 1/3/5/10 trading days, a +/-2% neutral band, and first-touch of
/// stop versus target using daily highs and lows, where a bar that touches both counts the stop first.
enum OutcomeGrader {
    static let horizons = [1, 3, 5, 10]
    static let neutralBandPercent = 2.0
    /// Below this many graded runs a hit rate says nothing; below `trustSample` it is only a hint.
    static let minimumSample = 10
    static let trustSample = 30

    enum Result: String, Codable, Sendable { case hit, miss, neutral }

    enum FirstTouch: String, Codable, Sendable {
        case target, stop
        /// Stop and target both traded inside one daily bar. Counted as the stop, the conservative reading.
        case ambiguousStop
        case neither
    }

    struct Grade: Sendable, Equatable {
        let horizon: Int
        /// Percent change from the run price to the close `horizon` trading days later.
        let returnPercent: Double
        /// nil for WAIT, which makes no directional claim.
        let result: Result?
        let firstTouch: FirstTouch?
    }

    /// Bars strictly after the run's New York calendar day, oldest first. A run made mid-session never uses
    /// that same day's partial bar.
    static func forwardBars(_ bars: [Bar], after runDate: Date) -> [Bar] {
        let runDay = ExchangeTime.calendar.startOfDay(for: runDate)
        return bars.filter { ExchangeTime.calendar.startOfDay(for: $0.time) > runDay }.sorted { $0.time < $1.time }
    }

    static func grade(
        verdict: Verdict, runPrice: Double, plan: LevelPlan?, forward: [Bar], horizon: Int
    ) -> Grade? {
        guard runPrice > 0, forward.count >= horizon, horizon > 0 else { return nil }
        let window = Array(forward.prefix(horizon))
        guard let end = window.last?.close else { return nil }
        let change = (end / runPrice - 1) * 100

        let result: Result?
        switch verdict {
        case .go, .goHalf:
            result = change > neutralBandPercent ? .hit : change < -neutralBandPercent ? .miss : .neutral
        case .noGo:
            // Staying out was right if the stock fell, a miss if it rose past the band.
            result = change < -neutralBandPercent ? .hit : change > neutralBandPercent ? .miss : .neutral
        case .wait:
            result = nil
        }

        var touch: FirstTouch?
        if let plan, verdict == .go || verdict == .goHalf {
            touch = .neither
            for bar in window {
                let hitStop = bar.low <= plan.stop
                let hitTarget = bar.high >= plan.target
                if hitStop && hitTarget { touch = .ambiguousStop; break }
                if hitStop { touch = .stop; break }
                if hitTarget { touch = .target; break }
            }
        }
        return Grade(horizon: horizon, returnPercent: change, result: result, firstTouch: touch)
    }

    struct Summary: Sendable, Equatable {
        let graded: Int
        let hits: Int
        let misses: Int
        let neutrals: Int
        let averageReturn: Double?

        /// Hits over decided outcomes (hits + misses). nil when nothing was decided.
        var hitRate: Double? { hits + misses > 0 ? Double(hits) / Double(hits + misses) * 100 : nil }
        var reading: String {
            if graded < OutcomeGrader.minimumSample { return "too few runs to read" }
            if graded < OutcomeGrader.trustSample { return "early hint only" }
            return "enough runs to trust"
        }
    }

    static func summarize(_ grades: [Grade]) -> Summary {
        let directional = grades.filter { $0.result != nil }
        let returns = grades.map(\.returnPercent)
        return Summary(
            graded: directional.count,
            hits: directional.filter { $0.result == .hit }.count,
            misses: directional.filter { $0.result == .miss }.count,
            neutrals: directional.filter { $0.result == .neutral }.count,
            averageReturn: returns.isEmpty ? nil : returns.reduce(0, +) / Double(returns.count)
        )
    }
}
