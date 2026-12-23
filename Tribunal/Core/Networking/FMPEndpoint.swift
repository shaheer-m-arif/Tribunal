import Foundation

/// Every FMP path the app uses lives in this one file.
///
/// VERIFY BEFORE TRUSTING (CLAUDE.md §2): these paths and params are for FMP's "stable" API
/// as of the time this was written. They were not checked against the live docs from the build machine.
/// Check each against https://site.financialmodelingprep.com/developer/docs/stable and correct them here only.
struct FMPEndpoint: Sendable, Hashable {
    static let baseURL = "https://financialmodelingprep.com/stable/"

    /// Human block name used in error messages ("Quote", "Profile", ...).
    let block: String
    let path: String
    let query: [String: String]

    /// Identity for in-flight de-duplication. Excludes the API key.
    var dedupKey: String {
        let params = query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return "\(path)?\(params)"
    }

    func url(apiKey: String) throws -> URL {
        guard var components = URLComponents(string: Self.baseURL + path) else {
            throw FMPError.badURL(block: block)
        }
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "apikey", value: apiKey)]
        guard let url = components.url else { throw FMPError.badURL(block: block) }
        return url
    }

    // MARK: - Endpoints

    static func quote(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Quote", path: "quote", query: ["symbol": symbol])
    }

    static func profile(_ symbol: String) -> FMPEndpoint {
        FMPEndpoint(block: "Profile", path: "profile", query: ["symbol": symbol])
    }

    static func dailyBars(_ symbol: String, from: Date, to: Date) -> FMPEndpoint {
        FMPEndpoint(
            block: "Daily OHLCV",
            path: "historical-price-eod/full",
            query: ["symbol": symbol, "from": ExchangeTime.dayString(from), "to": ExchangeTime.dayString(to)]
        )
    }

    static func intraday5m(_ symbol: String, from: Date, to: Date) -> FMPEndpoint {
        FMPEndpoint(
            block: "Intraday 5m",
            path: "historical-chart/5min",
            query: ["symbol": symbol, "from": ExchangeTime.dayString(from), "to": ExchangeTime.dayString(to)]
        )
    }

    static func search(_ query: String, limit: Int = 12) -> FMPEndpoint {
        FMPEndpoint(block: "Search", path: "search-symbol", query: ["query": query, "limit": String(limit)])
    }

    static func earnings(_ symbol: String, limit: Int = 12) -> FMPEndpoint {
        FMPEndpoint(block: "Earnings", path: "earnings", query: ["symbol": symbol, "limit": String(limit)])
    }
}
