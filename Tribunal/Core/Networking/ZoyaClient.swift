import Foundation

enum ZoyaError: Error, LocalizedError, Equatable {
    case missingKey
    case badKeyPrefix
    case unauthorized
    case rateLimited
    case http(Int)
    case transport(Int)
    case api(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingKey: "Zoya: no API key. Add one in Settings."
        case .badKeyPrefix: "Zoya: a key starts with \"live-\" or \"sandbox-\"."
        case .unauthorized: "Zoya: the key was rejected or the plan does not include this report."
        case .rateLimited: "Zoya: rate limited. Try again shortly."
        case .http(let status): "Zoya: HTTP \(status)."
        case .transport(let code): "Zoya: network error \(code)."
        case .api(let message): "Zoya: \(message)"
        case .badResponse: "Zoya: the reply could not be read."
        }
    }
}

/// Live client for Zoya's Shariah screening GraphQL API (https://developer.zoya.finance/docs). No caching.
struct ZoyaClient: Sendable {
    typealias KeyProvider = @Sendable () throws -> String?

    let session: URLSession
    let keyProvider: KeyProvider

    static let liveURL = "https://api.zoya.finance/graphql"
    static let sandboxURL = "https://sandbox-api.zoya.finance/graphql"

    static let basicQuery = """
    query Report($symbol: String!) { basicCompliance { report(symbol: $symbol) { \
    name status reportDate purificationRatio } } }
    """
    static let advancedQuery = """
    query Report($input: AdvancedReportInput!) { advancedCompliance { report(input: $input) { \
    name status reportDate purificationRatio businessScreen financialScreen nonCompliantRevenue questionableRevenue \
    ... on AAOIFIReport { debtToMarketCapRatio securitiesToMarketCapRatio } } } }
    """

    /// The lookup the snapshot uses. Never throws: a failure is a result the gate has to deal with.
    func lookup(_ symbol: String) async -> HalalLookup {
        do {
            guard let key = try keyProvider(), !key.isEmpty else { return .notConfigured }
            if key.hasPrefix("sandbox-") { return .sandbox }
            guard let report = try await report(symbol, key: key) else { return .notFound }
            return .report(report)
        } catch {
            return .failed(error.bannerMessage)
        }
    }

    /// Tries the advanced report (screen breakdown, some non-US listings), then the basic one for plans without it.
    func report(_ symbol: String, key: String) async throws -> HalalReport? {
        do {
            let input: [String: Any] = ["symbol": Self.zoyaSymbol(symbol), "methodology": "AAOIFI"]
            return try await send(Self.advancedQuery, variables: ["input": input], root: "advancedCompliance", key: key)
        } catch ZoyaError.unauthorized {
            // The basic report covers US listings only.
            guard !symbol.contains(".") else { return nil }
            return try await send(Self.basicQuery, variables: ["symbol": symbol], root: "basicCompliance", key: key)
        }
    }

    /// Zoya uses Bloomberg suffixes outside the US.
    static func zoyaSymbol(_ symbol: String) -> String {
        if symbol.hasSuffix(".TO") { return symbol.dropLast(3) + "-CN" }
        if symbol.hasSuffix(".L") { return symbol.dropLast(2) + "-LN" }
        return symbol
    }

    private func send(_ query: String, variables: [String: Any], root: String, key: String) async throws -> HalalReport? {
        let endpoint: String
        if key.hasPrefix("live-") { endpoint = Self.liveURL }
        else if key.hasPrefix("sandbox-") { endpoint = Self.sandboxURL }
        else { throw ZoyaError.badKeyPrefix }
        guard let url = URL(string: endpoint) else { throw ZoyaError.badResponse }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])

        var attempt = 0
        while true {
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError {
                throw ZoyaError.transport(error.code.rawValue)
            }
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ZoyaError.badResponse }
            switch status {
            case 200: return try Self.decode(data, root: root)
            case 401, 403: throw ZoyaError.unauthorized
            case 429 where attempt < 2:
                attempt += 1
                try await Task.sleep(for: .seconds(attempt))
            case 429: throw ZoyaError.rateLimited
            default: throw ZoyaError.http(status)
            }
        }
    }

    /// GraphQL answers 200 even on failure, so `errors` is checked before `data`.
    static func decode(_ data: Data, root: String) throws -> HalalReport? {
        struct Body: Decodable {
            struct Failure: Decodable { let message: String; let errorType: String? }
            struct Query: Decodable { let report: Raw? }
            let data: [String: Query?]?
            let errors: [Failure]?
        }
        struct Raw: Decodable {
            let name: String?
            let status: String
            let reportDate: String?
            let purificationRatio: Double?
            let businessScreen: String?
            let financialScreen: String?
            let nonCompliantRevenue: Double?
            let questionableRevenue: Double?
            let debtToMarketCapRatio: Double?
            let securitiesToMarketCapRatio: Double?
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw ZoyaError.badResponse }
        if let failure = body.errors?.first {
            if failure.errorType == "Unauthorized" || failure.errorType == "UnauthorizedException" { throw ZoyaError.unauthorized }
            throw ZoyaError.api(String(failure.message.prefix(160)))
        }
        guard let query = body.data?[root] ?? nil else { throw ZoyaError.badResponse }
        guard let raw = query.report else { return nil }
        // Zoya may add statuses; anything unrecognised counts as unrated, never as compliant.
        func status(_ value: String?) -> HalalReport.Status? { value.map { HalalReport.Status(rawValue: $0) ?? .unrated } }
        return HalalReport(
            status: HalalReport.Status(rawValue: raw.status) ?? .unrated, name: raw.name, reportDate: raw.reportDate,
            purificationRatio: raw.purificationRatio, businessScreen: status(raw.businessScreen),
            financialScreen: status(raw.financialScreen), nonCompliantRevenue: raw.nonCompliantRevenue,
            questionableRevenue: raw.questionableRevenue, debtToMarketCap: raw.debtToMarketCapRatio,
            securitiesToMarketCap: raw.securitiesToMarketCapRatio
        )
    }
}
