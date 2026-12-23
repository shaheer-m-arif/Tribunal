import Foundation

extension FMPEndpoint {
    static func incomeStatement(_ symbol: String, period: String, limit: Int) -> FMPEndpoint {
        FMPEndpoint(block: "Income statement", path: "income-statement",
                    query: ["symbol": symbol, "period": period, "limit": String(limit)])
    }

    static func balanceSheet(_ symbol: String, period: String, limit: Int) -> FMPEndpoint {
        FMPEndpoint(block: "Balance sheet", path: "balance-sheet-statement",
                    query: ["symbol": symbol, "period": period, "limit": String(limit)])
    }

    static func cashFlow(_ symbol: String, period: String, limit: Int) -> FMPEndpoint {
        FMPEndpoint(block: "Cash flow", path: "cash-flow-statement",
                    query: ["symbol": symbol, "period": period, "limit": String(limit)])
    }

    static func keyMetricsTTM(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Key metrics", path: "key-metrics-ttm", query: ["symbol": symbol])
    }

    static func ratiosTTM(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Ratios", path: "ratios-ttm", query: ["symbol": symbol])
    }

    static func priceTarget(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Price targets", path: "price-target-consensus", query: ["symbol": symbol])
    }

    static func grades(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Analyst actions", path: "grades", query: ["symbol": symbol])
    }

    static func gradeCounts(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Analyst consensus", path: "grades-historical", query: ["symbol": symbol, "limit": "3"])
    }

    static func estimates(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Estimates", path: "analyst-estimates",
                    query: ["symbol": symbol, "period": "annual", "page": "0", "limit": "6"])
    }

    static func insiderTrades(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Insider transactions", path: "insider-trading/search",
                    query: ["symbol": symbol, "page": "0", "limit": "100"])
    }

    static func news(_ symbol: String, from: Date, to: Date) -> FMPEndpoint {
        FMPEndpoint(block: "News", path: "news/stock",
                    query: ["symbols": symbol, "from": ExchangeTime.dayString(from), "to": ExchangeTime.dayString(to), "limit": "60"])
    }

    static func sectorPE(date: Date, sector: String, exchange: String) -> FMPEndpoint {
        FMPEndpoint(block: "Sector P/E", path: "sector-pe-snapshot",
                    query: ["date": ExchangeTime.dayString(date), "sector": sector, "exchange": exchange])
    }
}
