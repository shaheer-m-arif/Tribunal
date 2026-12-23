import Foundation

/// Fundamentals, analyst, ownership and news blocks. Same rules as the base client: live every time, no caching.
extension FMPClient {
    private func rows<T: Decodable & Sendable>(_ type: T.Type, _ endpoint: FMPEndpoint) async throws -> [T] {
        try FMPDecoding.decodeArray(type, from: try await fetch(endpoint), block: endpoint.block)
    }

    /// Latest `limit` statements, newest first. `period` is "annual" or "quarter".
    func incomeStatements(_ symbol: String, period: String, limit: Int) async throws -> Stamped<[FMPIncomeRow]> {
        let endpoint = FMPEndpoint.incomeStatement(try validated(symbol), period: period, limit: limit)
        let data = try await rows(FMPIncomeRow.self, endpoint)
        guard !data.isEmpty else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: data, fetchedAt: Date())
    }

    func balanceSheets(_ symbol: String, period: String, limit: Int) async throws -> Stamped<[FMPBalanceRow]> {
        let endpoint = FMPEndpoint.balanceSheet(try validated(symbol), period: period, limit: limit)
        let data = try await rows(FMPBalanceRow.self, endpoint)
        guard !data.isEmpty else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: data, fetchedAt: Date())
    }

    func cashFlows(_ symbol: String, period: String, limit: Int) async throws -> Stamped<[FMPCashFlowRow]> {
        let endpoint = FMPEndpoint.cashFlow(try validated(symbol), period: period, limit: limit)
        let data = try await rows(FMPCashFlowRow.self, endpoint)
        guard !data.isEmpty else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: data, fetchedAt: Date())
    }

    func keyMetricsTTM(_ symbol: String) async throws -> Stamped<FMPKeyMetricsTTM> {
        let endpoint = FMPEndpoint.keyMetricsTTM(try validated(symbol))
        guard let first = try await rows(FMPKeyMetricsTTM.self, endpoint).first else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: first, fetchedAt: Date())
    }

    func ratiosTTM(_ symbol: String) async throws -> Stamped<FMPRatiosTTM> {
        let endpoint = FMPEndpoint.ratiosTTM(try validated(symbol))
        guard let first = try await rows(FMPRatiosTTM.self, endpoint).first else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: first, fetchedAt: Date())
    }

    func priceTarget(_ symbol: String) async throws -> Stamped<FMPPriceTarget> {
        let endpoint = FMPEndpoint.priceTarget(try validated(symbol))
        guard let first = try await rows(FMPPriceTarget.self, endpoint).first else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: first, fetchedAt: Date())
    }

    /// Recent analyst upgrades and downgrades, newest first.
    func grades(_ symbol: String) async throws -> Stamped<[FMPGrade]> {
        let endpoint = FMPEndpoint.grades(try validated(symbol))
        return Stamped(value: try await rows(FMPGrade.self, endpoint), fetchedAt: Date())
    }

    func gradeCounts(_ symbol: String) async throws -> Stamped<[FMPGradeCounts]> {
        let endpoint = FMPEndpoint.gradeCounts(try validated(symbol))
        return Stamped(value: try await rows(FMPGradeCounts.self, endpoint), fetchedAt: Date())
    }

    func estimates(_ symbol: String) async throws -> Stamped<[FMPEstimate]> {
        let endpoint = FMPEndpoint.estimates(try validated(symbol))
        return Stamped(value: try await rows(FMPEstimate.self, endpoint), fetchedAt: Date())
    }

    /// Insider transactions filed in the last 90 days.
    func insiderTrades(_ symbol: String, now: Date = Date()) async throws -> Stamped<[FMPInsiderTrade]> {
        let endpoint = FMPEndpoint.insiderTrades(try validated(symbol))
        let all = try await rows(FMPInsiderTrade.self, endpoint)
        let cutoff = ExchangeTime.calendar.date(byAdding: .day, value: -90, to: now) ?? now
        let recent = all.filter { trade in
            guard let text = trade.transactionDate ?? trade.filingDate, let date = ExchangeTime.parse(text) else { return false }
            return date >= cutoff
        }
        return Stamped(value: recent, fetchedAt: Date())
    }

    /// Ticker news and press releases for the last 14 days, newest first.
    func news(_ symbol: String, now: Date = Date()) async throws -> Stamped<[FMPNewsItem]> {
        let from = ExchangeTime.calendar.date(byAdding: .day, value: -14, to: now) ?? now
        let endpoint = FMPEndpoint.news(try validated(symbol), from: from, to: now)
        let items = try await rows(FMPNewsItem.self, endpoint)
        let sorted = items.sorted { $0.publishedDate > $1.publishedDate }
        return Stamped(value: sorted, fetchedAt: Date())
    }

    /// Full earnings history (reported and scheduled), newest first.
    func earningsHistory(_ symbol: String) async throws -> Stamped<[FMPEarningsRow]> {
        let endpoint = FMPEndpoint.earnings(try validated(symbol), limit: 16)
        return Stamped(value: try await rows(FMPEarningsRow.self, endpoint), fetchedAt: Date())
    }

    /// Sector median P/E on the most recent day FMP has data for (walks back up to 6 days over weekends and holidays).
    func sectorPE(sector: String, exchange: String, now: Date = Date()) async throws -> Stamped<Double?> {
        for offset in 0..<7 {
            let day = ExchangeTime.calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            let endpoint = FMPEndpoint.sectorPE(date: day, sector: sector, exchange: exchange)
            let result = try await rows(FMPSectorPE.self, endpoint)
            if let pe = result.first(where: { $0.pe != nil })?.pe {
                return Stamped(value: pe, fetchedAt: Date())
            }
        }
        return Stamped(value: nil, fetchedAt: Date())
    }
}
