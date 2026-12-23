import Foundation

/// Earnings-derived statistics from reported rows and daily bars.
enum EarningsStats {
    struct Summary: Sendable, Equatable {
        /// Mean EPS surprise over reported quarters, percent.
        let averageSurprisePercent: Double?
        let lastSurprisePercent: Double?
        /// Number of reported quarters that beat the estimate (of `quartersCounted`).
        let beats: Int
        let quartersCounted: Int
        /// Mean absolute price move around reports, percent: the deterministic stand-in for an options-implied expected move.
        let expectedMovePercent: Double?
    }

    static func summarize(rows: [FMPEarningsRow], daily: [Bar], quarters: Int = 8) -> Summary {
        let reported = rows
            .filter { $0.epsActual != nil && $0.epsEstimated != nil }
            .sorted { $0.date > $1.date }
            .prefix(quarters)

        var surprises: [Double] = []
        var beats = 0
        for row in reported {
            guard let actual = row.epsActual, let estimate = row.epsEstimated, estimate != 0 else { continue }
            surprises.append((actual - estimate) / abs(estimate) * 100)
            if actual > estimate { beats += 1 }
        }

        var moves: [Double] = []
        for row in reported {
            guard let date = ExchangeTime.parse(row.date),
                  let index = daily.firstIndex(where: { $0.time >= date }), index > 0 else { continue }
            let sameDay = abs(daily[index].close / daily[index - 1].close - 1)
            // Report timing (before open vs after close) is not in the data, so take the larger of the two possible reaction days.
            let nextDay = index + 1 < daily.count ? abs(daily[index + 1].close / daily[index].close - 1) : 0
            moves.append(max(sameDay, nextDay) * 100)
        }

        return Summary(
            averageSurprisePercent: surprises.isEmpty ? nil : surprises.reduce(0, +) / Double(surprises.count),
            lastSurprisePercent: surprises.first,
            beats: beats,
            quartersCounted: surprises.count,
            expectedMovePercent: moves.isEmpty ? nil : moves.reduce(0, +) / Double(moves.count)
        )
    }
}
