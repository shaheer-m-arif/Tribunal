import Foundation

enum SnapshotError: Error, LocalizedError, Equatable {
    /// Required blocks that failed, as "Block: reason". The run stops and says which (CLAUDE.md §2).
    case requiredBlocksFailed([String])

    var errorDescription: String? {
        switch self {
        case .requiredBlocksFailed(let failures):
            "Run stopped. Could not fetch: " + failures.joined(separator: " | ")
        }
    }
}

/// Fetches every block for a ticker live and in parallel. No cache, no fallback to old data.
enum SnapshotLoader {
    static func load(symbol rawSymbol: String, fmp: FMPClient, zoya: ZoyaClient? = nil, now: Date = Date()) async throws -> SnapshotInputs {
        guard let symbol = TickerSymbol.normalize(rawSymbol) else { throw FMPError.invalidSymbol(rawSymbol) }

        async let quoteR = capture { try await fmp.quote(symbol) }
        async let profileR = capture { try await fmp.profile(symbol) }
        async let dailyR = capture { try await fmp.dailyBars(symbol, now: now) }
        async let intradayR = capture { try await fmp.intradayBars(symbol, now: now) }
        async let earningsR = capture { try await fmp.earningsHistory(symbol) }
        async let incomeAR = capture { try await fmp.incomeStatements(symbol, period: "annual", limit: 5) }
        async let incomeQR = capture { try await fmp.incomeStatements(symbol, period: "quarter", limit: 8) }
        async let balanceQR = capture { try await fmp.balanceSheets(symbol, period: "quarter", limit: 4) }
        async let balanceAR = capture { try await fmp.balanceSheets(symbol, period: "annual", limit: 5) }
        async let cashAR = capture { try await fmp.cashFlows(symbol, period: "annual", limit: 5) }
        async let cashQR = capture { try await fmp.cashFlows(symbol, period: "quarter", limit: 4) }
        async let metricsR = capture { try await fmp.keyMetricsTTM(symbol) }
        async let ratiosR = capture { try await fmp.ratiosTTM(symbol) }
        async let targetR = capture { try await fmp.priceTarget(symbol) }
        async let newsR = capture { try await fmp.news(symbol, now: now) }
        async let gradesR = capture { try await fmp.grades(symbol) }
        async let gradeCountsR = capture { try await fmp.gradeCounts(symbol) }
        async let estimatesR = capture { try await fmp.estimates(symbol) }
        async let insidersR = capture { try await fmp.insiderTrades(symbol, now: now) }
        async let spyR = capture { try await fmp.dailyBars("SPY", now: now) }
        async let halalR = zoya?.lookup(symbol) ?? .notConfigured

        let quote = await quoteR, profile = await profileR, daily = await dailyR, intraday = await intradayR
        let earnings = await earningsR, incomeA = await incomeAR, incomeQ = await incomeQR, balanceQ = await balanceQR
        let cashA = await cashAR, cashQ = await cashQR, metrics = await metricsR, ratios = await ratiosR
        let target = await targetR, news = await newsR

        var failures: [String] = []
        func require<T>(_ result: Result<T, Error>, _ name: String) -> T? {
            switch result {
            case .success(let value): return value
            case .failure(let error):
                failures.append(error.bannerMessage.hasPrefix(name) ? error.bannerMessage : "\(name): \(error.bannerMessage)")
                return nil
            }
        }
        let q = require(quote, "Quote"), p = require(profile, "Profile"), d = require(daily, "Daily OHLCV")
        let i5 = require(intraday, "Intraday 5m"), e = require(earnings, "Earnings")
        let iA = require(incomeA, "Income statement (annual)"), iQ = require(incomeQ, "Income statement (quarterly)")
        let bQ = require(balanceQ, "Balance sheet"), cA = require(cashA, "Cash flow (annual)"), cQ = require(cashQ, "Cash flow (quarterly)")
        let km = require(metrics, "Key metrics"), rt = require(ratios, "Ratios"), pt = require(target, "Price targets"), nw = require(news, "News")

        guard failures.isEmpty, let q, let p, let d, let i5, let e, let iA, let iQ, let bQ, let cA, let cQ, let km, let rt, let pt, let nw else {
            throw SnapshotError.requiredBlocksFailed(failures)
        }

        var optionalFailures: [String: String] = [:]
        func optional<T>(_ result: Result<T, Error>, _ name: String) -> T? {
            switch result {
            case .success(let value): return value
            case .failure(let error):
                optionalFailures[name] = error.bannerMessage
                return nil
            }
        }
        let grades = optional(await gradesR, "Analyst actions")
        let gradeCounts = optional(await gradeCountsR, "Analyst consensus")
        let estimates = optional(await estimatesR, "Estimates")
        let insiders = optional(await insidersR, "Insider transactions")
        let spy = optional(await spyR, "SPY (for beta)")
        let balanceAnnual = optional(await balanceAR, "Balance sheet (annual, for the quality screen)")

        let halal = await halalR
        if case .failed(let message) = halal { optionalFailures["Halal screen"] = message }

        var sectorPE: Stamped<Double?>?
        if let sector = p.value.sector, let exchange = p.value.exchange ?? q.value.exchange {
            sectorPE = optional(await capture { try await fmp.sectorPE(sector: sector, exchange: exchange, now: now) }, "Sector P/E")
        }

        return SnapshotInputs(
            symbol: symbol, now: now, session: MarketCalendar.session(at: now, exchange: p.value.exchange ?? q.value.exchange),
            quote: q, profile: p, daily: d, intraday: i5, earnings: e,
            incomeAnnual: iA, incomeQuarterly: iQ, balanceQuarterly: bQ, balanceAnnual: balanceAnnual, cashAnnual: cA, cashQuarterly: cQ,
            keyMetrics: km, ratios: rt, priceTarget: pt, news: nw,
            grades: grades, gradeCounts: gradeCounts, estimates: estimates, insiders: insiders, sectorPE: sectorPE, spyDaily: spy,
            optionalFailures: optionalFailures, halal: halal
        )
    }

    private static func capture<T: Sendable>(_ operation: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await operation()) } catch { return .failure(error) }
    }
}
