import Foundation

/// A company that does not exist, shaped like FMP's responses, so the whole app can be tried with no API keys.
/// Every number is generated here. Nothing is market data.
struct DemoMarket {
    static let symbol = "TOAST"
    static let companyName = "Moonshot Toaster Co. (fictional)"
    static let sector = "Consumer Cyclical"

    static let newsURLs = [
        "https://example.com/demo/orbital-contract",
        "https://example.com/demo/insider-sales",
        "https://example.com/demo/crumb-recall",
    ]

    let now: Date

    /// The JSON body FMP would send for `path`.
    func response(path: String, query: [String: String]) -> Any {
        let ticker = query["symbol"] ?? query["symbols"] ?? Self.symbol
        switch path {
        case "quote": return [quote()]
        case "profile": return [profile()]
        case "historical-price-eod/full": return dailyRows(ticker)
        case "historical-chart/5min": return intradayRows()
        case "search-symbol":
            return [["symbol": Self.symbol, "name": Self.companyName, "currency": "USD", "exchange": "NASDAQ", "exchangeFullName": "Demo exchange"]]
        case "earnings": return earnings()
        case "income-statement": return income(quarterly: query["period"] == "quarter")
        case "balance-sheet-statement": return balance(quarterly: query["period"] == "quarter")
        case "cash-flow-statement": return cashFlow(quarterly: query["period"] == "quarter")
        case "key-metrics-ttm":
            return [["symbol": Self.symbol, "enterpriseValueTTM": 10.1e9, "evToEBITDATTM": 29.4, "netDebtToEBITDATTM": -0.6,
                     "returnOnInvestedCapitalTTM": 0.19, "freeCashFlowYieldTTM": 0.021, "incomeQualityTTM": 1.2, "currentRatioTTM": 2.4]]
        case "ratios-ttm":
            return [["symbol": Self.symbol, "grossProfitMarginTTM": 0.62, "operatingProfitMarginTTM": 0.21, "netProfitMarginTTM": 0.17,
                     "priceToEarningsRatioTTM": 44.0, "priceToEarningsGrowthRatioTTM": 1.6, "priceToFreeCashFlowRatioTTM": 47.0,
                     "priceToSalesRatioTTM": 7.3, "priceToBookRatioTTM": 9.1, "interestCoverageRatioTTM": 22.0]]
        case "price-target-consensus":
            let price = lastClose
            return [["symbol": Self.symbol, "targetHigh": round2(price * 1.45), "targetLow": round2(price * 0.68),
                     "targetConsensus": round2(price * 1.11), "targetMedian": round2(price * 1.09)]]
        case "news/stock": return news()
        case "grades":
            return [["symbol": Self.symbol, "date": day(-6), "gradingCompany": "Crumb & Co", "previousGrade": "Hold", "newGrade": "Buy", "action": "upgrade"],
                    ["symbol": Self.symbol, "date": day(-19), "gradingCompany": "Butterworth", "previousGrade": "Buy", "newGrade": "Hold", "action": "downgrade"]]
        case "grades-historical":
            return [["symbol": Self.symbol, "date": day(-3), "analystRatingsStrongBuy": 4, "analystRatingsBuy": 9,
                     "analystRatingsHold": 7, "analystRatingsSell": 2, "analystRatingsStrongSell": 1]]
        case "analyst-estimates":
            return estimates()
        case "insider-trading/search": return insiders()
        case "sector-pe-snapshot":
            return [["date": query["date"] ?? day(0), "sector": Self.sector, "exchange": "NASDAQ", "pe": 27.5]]
        default: return [Any]()
        }
    }

    // MARK: - Prices

    /// An uptrend with regular swings and a recent pullback, so there is something to argue about.
    private func close(_ index: Int, of count: Int) -> Double {
        let t = Double(index)
        let fromEnd = Double(count - 1 - index)
        let trend = 44 + 0.085 * t
        let swings = 5.5 * sin(t / 14) + 2.2 * sin(t / 4.3) + 0.9 * sin(t * 1.7)
        let pullback = fromEnd < 12 ? -0.45 * (12 - fromEnd) : 0
        return max(5, trend + swings + pullback)
    }

    private static let sessions = 504

    private var lastClose: Double { round2(close(Self.sessions - 1, of: Self.sessions)) }

    private var previousClose: Double { round2(close(Self.sessions - 2, of: Self.sessions)) }

    /// The latest `count` weekdays up to today, oldest first.
    private func tradingDays(_ count: Int) -> [Date] {
        var days: [Date] = []
        var date = ExchangeTime.calendar.startOfDay(for: now)
        while days.count < count {
            if !ExchangeTime.calendar.isDateInWeekend(date) { days.append(date) }
            date = ExchangeTime.calendar.date(byAdding: .day, value: -1, to: date) ?? date.addingTimeInterval(-86_400)
        }
        return days.reversed()
    }

    private func dailyRows(_ ticker: String) -> [[String: Any]] {
        let days = tradingDays(Self.sessions)
        return days.enumerated().map { index, date in
            let t = Double(index)
            // SPY is a calmer series, so beta and relative strength have something to compare against.
            let value = ticker == "SPY" ? 480 + 0.28 * t + 6 * sin(t / 23) + 2 * sin(t / 4.3) : close(index, of: days.count)
            let prior = ticker == "SPY" ? value - 0.4 : close(max(0, index - 1), of: days.count)
            let spread = value * (0.012 + 0.006 * abs(sin(t * 0.9)))
            return ["symbol": ticker, "date": ExchangeTime.dayString(date), "open": round2(prior), "close": round2(value),
                    "high": round2(max(prior, value) + spread), "low": round2(min(prior, value) - spread),
                    "volume": (2_600_000 + 1_400_000 * abs(sin(t / 3.1))).rounded()]
        }
    }

    private func intradayRows() -> [[String: Any]] {
        let days = tradingDays(5)
        return days.enumerated().flatMap { dayIndex, date in
            let globalIndex = Self.sessions - days.count + dayIndex
            let start = close(globalIndex - 1, of: Self.sessions)
            let end = close(globalIndex, of: Self.sessions)
            return (0..<78).map { bar -> [String: Any] in
                let minutes = 9 * 60 + 30 + bar * 5
                let progress = Double(bar + 1) / 78
                let wiggle = 0.45 * sin(Double(bar) / 5) * sin(.pi * progress)
                let value = start + (end - start) * progress + wiggle
                let stamp = String(format: "%@ %02ld:%02ld:00", ExchangeTime.dayString(date), minutes / 60, minutes % 60)
                return ["date": stamp, "open": round2(value - 0.08), "close": round2(value), "high": round2(value + 0.28),
                        "low": round2(value - 0.31), "volume": (24_000 + 30_000 * abs(cos(Double(bar) / 12))).rounded()]
            }
        }
    }

    private func quote() -> [String: Any] {
        let price = lastClose, previous = previousClose
        return ["symbol": Self.symbol, "name": Self.companyName, "price": price, "change": round2(price - previous),
                "changePercentage": round2((price / previous - 1) * 100), "volume": 4_100_000, "dayLow": round2(price - 1.3),
                "dayHigh": round2(price + 1.1), "yearHigh": round2(price * 1.17), "yearLow": round2(price * 0.71),
                "marketCap": 10.6e9, "exchange": "NASDAQ", "open": round2(previous + 0.2), "previousClose": previous,
                "timestamp": now.timeIntervalSince1970]
    }

    private func profile() -> [String: Any] {
        ["symbol": Self.symbol, "companyName": Self.companyName, "currency": "USD", "exchange": "NASDAQ",
         "sector": Self.sector, "industry": "Furnishings, Fixtures & Appliances", "country": "US",
         "description": "A made-up maker of connected toasters, invented for the Tribunal demo.",
         "marketCap": 10.6e9, "averageVolume": 3_200_000, "beta": 1.4, "isEtf": false, "isActivelyTrading": true]
    }

    // MARK: - Fundamentals

    private func income(quarterly: Bool) -> [[String: Any]] {
        (0..<(quarterly ? 8 : 5)).map { index in
            let step = Double(index)
            let revenue = quarterly ? 390e6 * pow(0.945, step) : 1.45e9 * pow(0.80, step)
            return ["date": day(quarterly ? -45 - 91 * index : -200 - 365 * index), "period": quarterly ? "Q" : "FY", "revenue": revenue,
                    "grossProfit": revenue * (0.62 - 0.006 * step), "operatingIncome": revenue * (0.21 - 0.008 * step),
                    "netIncome": revenue * (0.17 - 0.008 * step), "ebitda": revenue * 0.25, "interestExpense": revenue * 0.008,
                    "epsDiluted": revenue * (0.17 - 0.008 * step) / 122e6, "weightedAverageShsOutDil": 122e6]
        }
    }

    private func balance(quarterly: Bool) -> [[String: Any]] {
        (0..<(quarterly ? 4 : 5)).map { index in
            let scale = pow(quarterly ? 0.97 : 0.86, Double(index))
            return ["date": day(quarterly ? -45 - 91 * index : -200 - 365 * index), "cashAndCashEquivalents": 520e6 * scale,
                    "cashAndShortTermInvestments": 640e6 * scale, "totalCurrentAssets": 1.1e9 * scale, "totalCurrentLiabilities": 460e6 * scale,
                    "totalAssets": 2.2e9 * scale, "totalDebt": 420e6, "netDebt": 420e6 - 640e6 * scale, "totalStockholdersEquity": 1.3e9 * scale]
        }
    }

    private func cashFlow(quarterly: Bool) -> [[String: Any]] {
        (0..<(quarterly ? 4 : 5)).map { index in
            let scale = pow(quarterly ? 0.95 : 0.80, Double(index))
            let operating = (quarterly ? 74e6 : 270e6) * scale
            return ["date": day(quarterly ? -45 - 91 * index : -200 - 365 * index), "netIncome": operating * 0.85, "operatingCashFlow": operating,
                    "capitalExpenditure": -operating * 0.18, "freeCashFlow": operating * 0.82, "stockBasedCompensation": operating * 0.2]
        }
    }

    private func estimates() -> [[String: Any]] {
        [1, 2].map { year -> [String: Any] in
            let step = Double(year)
            let eps: Double = 1.9 + 0.6 * step
            let row: [String: Any] = ["symbol": Self.symbol, "date": day(365 * year - 40), "epsAvg": eps, "epsHigh": eps * 1.2,
                                      "epsLow": eps * 0.8, "revenueAvg": 1.4e9 * (1 + 0.24 * step),
                                      "numAnalystsEps": 18, "numAnalystsRevenue": 20]
            return row
        }
    }

    private func earnings() -> [[String: Any]] {
        var rows: [[String: Any]] = [["symbol": Self.symbol, "date": day(38), "epsEstimated": 0.61, "revenueEstimated": 412e6]]
        for quarter in 0..<8 {
            let estimate = 0.55 - 0.035 * Double(quarter)
            rows.append(["symbol": Self.symbol, "date": day(-53 - 91 * quarter), "epsEstimated": estimate,
                         "epsActual": estimate + (quarter == 2 ? -0.04 : 0.05), "revenueActual": 390e6 * pow(0.945, Double(quarter))])
        }
        return rows
    }

    private func insiders() -> [[String: Any]] {
        [("Chief Executive Officer", -9, 40_000.0), ("Chief Financial Officer", -23, 12_500.0), ("Director", -51, 6_000.0)].map { role, offset, shares in
            ["symbol": Self.symbol, "filingDate": day(offset), "transactionDate": day(offset), "transactionType": "S-Sale",
             "securitiesTransacted": shares, "price": lastClose, "reportingName": "Demo \(role)", "typeOfOwner": role,
             "acquisitionOrDisposition": "D"]
        }
    }

    private func news() -> [[String: Any]] {
        let items = [
            (-2, "Moonshot Toaster wins contract to brown bread in low orbit", Self.newsURLs[0]),
            (-8, "Chief executive sells shares, says it is for a second toaster museum", Self.newsURLs[1]),
            (-11, "Crumb tray recall covers 40,000 units", Self.newsURLs[2]),
        ]
        return items.map { offset, title, url in
            ["symbol": Self.symbol, "publishedDate": day(offset) + " 09:15:00", "publisher": "Demo Wire", "title": title,
             "site": "example.com", "text": "Fictional headline written for the Tribunal demo.", "url": url]
        }
    }

    // MARK: - Helpers

    private func day(_ offset: Int) -> String {
        ExchangeTime.dayString(ExchangeTime.calendar.date(byAdding: .day, value: offset, to: now) ?? now)
    }

    private func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}
