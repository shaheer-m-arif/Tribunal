import Foundation

/// Live Financial Modeling Prep client.
///
/// No caching of any kind (DESIGN.md §2). The only sharing is in-flight de-duplication: identical requests
/// issued while one is already on the wire await the same network call. Once it lands, the next call hits the network again.
actor FMPClient {
    typealias KeyProvider = @Sendable () throws -> String?

    private let session: URLSession
    private let retry: RetryPolicy
    private let keyProvider: KeyProvider
    private var inFlight: [String: Task<Data, Error>] = [:]

    init(session: URLSession, retry: RetryPolicy = RetryPolicy(), keyProvider: @escaping KeyProvider) {
        self.session = session
        self.retry = retry
        self.keyProvider = keyProvider
    }

    /// A URLSession that cannot serve anything from cache.
    static func makeUncachedSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    // MARK: - Blocks

    func quote(_ symbol: String) async throws -> Stamped<FMPQuote> {
        let symbol = try validated(symbol)
        let endpoint = FMPEndpoint.quote(symbol)
        let rows = try FMPDecoding.decodeArray(FMPQuote.self, from: try await fetch(endpoint), block: endpoint.block)
        guard let first = rows.first else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: first, fetchedAt: Date())
    }

    func profile(_ symbol: String) async throws -> Stamped<FMPProfile> {
        let symbol = try validated(symbol)
        let endpoint = FMPEndpoint.profile(symbol)
        let rows = try FMPDecoding.decodeArray(FMPProfile.self, from: try await fetch(endpoint), block: endpoint.block)
        guard let first = rows.first else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: first, fetchedAt: Date())
    }

    /// Two years of daily bars by default, oldest first. The Rule Lab asks for more.
    func dailyBars(_ symbol: String, now: Date = Date(), days: Int = 731) async throws -> Stamped<[Bar]> {
        let symbol = try validated(symbol)
        let from = ExchangeTime.calendar.date(byAdding: .day, value: -days, to: now) ?? now
        let endpoint = FMPEndpoint.dailyBars(symbol, from: from, to: now)
        let dtos = try FMPDecoding.decodeArray(FMPBarDTO.self, from: try await fetch(endpoint), block: endpoint.block)
        let bars = FMPDecoding.bars(from: dtos)
        guard !bars.isEmpty else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: bars, fetchedAt: Date())
    }

    /// The last five sessions of 5-minute bars, oldest first.
    func intradayBars(_ symbol: String, now: Date = Date()) async throws -> Stamped<[Bar]> {
        let symbol = try validated(symbol)
        // 10 calendar days back always covers 5 sessions, including holiday weeks.
        let from = ExchangeTime.calendar.date(byAdding: .day, value: -10, to: now) ?? now
        let endpoint = FMPEndpoint.intraday5m(symbol, from: from, to: now)
        let dtos = try FMPDecoding.decodeArray(FMPBarDTO.self, from: try await fetch(endpoint), block: endpoint.block)
        let bars = FMPDecoding.lastSessions(FMPDecoding.bars(from: dtos), sessions: 5)
        guard !bars.isEmpty else { throw FMPError.empty(block: endpoint.block) }
        return Stamped(value: bars, fetchedAt: Date())
    }

    /// The next unreported earnings date, or nil if FMP has none scheduled.
    func nextEarnings(_ symbol: String, now: Date = Date()) async throws -> Stamped<EarningsEvent?> {
        let symbol = try validated(symbol)
        let endpoint = FMPEndpoint.earnings(symbol)
        let rows = try FMPDecoding.decodeArray(FMPEarningsRow.self, from: try await fetch(endpoint), block: endpoint.block)
        return Stamped(value: EarningsSelector.next(from: rows, now: now), fetchedAt: Date())
    }

    func search(_ query: String) async throws -> [FMPSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let endpoint = FMPEndpoint.search(trimmed)
        return try FMPDecoding.decodeArray(FMPSearchResult.self, from: try await fetch(endpoint), block: endpoint.block)
    }

    // MARK: - Transport

    func validated(_ symbol: String) throws -> String {
        guard let normalized = TickerSymbol.normalize(symbol) else { throw FMPError.invalidSymbol(symbol) }
        return normalized
    }

    func fetch(_ endpoint: FMPEndpoint) async throws -> Data {
        let key = endpoint.dedupKey
        if let existing = inFlight[key] {
            return try await existing.value
        }
        let session = self.session
        let retry = self.retry
        let keyProvider = self.keyProvider
        let task = Task<Data, Error> {
            try await Self.perform(endpoint, session: session, retry: retry, keyProvider: keyProvider)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private static func perform(
        _ endpoint: FMPEndpoint,
        session: URLSession,
        retry: RetryPolicy,
        keyProvider: KeyProvider
    ) async throws -> Data {
        let apiKey: String
        do {
            guard let stored = try keyProvider(), !stored.isEmpty else { throw FMPError.missingAPIKey }
            apiKey = stored
        } catch let error as FMPError {
            throw error
        } catch {
            throw FMPError.keychain(error.bannerMessage)
        }

        var request = URLRequest(url: try endpoint.url(apiKey: apiKey))
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var attempt = 0
        while true {
            try Task.checkCancellation()

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let urlError as URLError {
                if attempt + 1 < retry.maxAttempts, retry.shouldRetry(urlError: urlError) {
                    try await Task.sleep(for: retry.delay(forAttempt: attempt, retryAfter: nil))
                    attempt += 1
                    continue
                }
                // Code only: URLError's userInfo carries the failing URL, which contains the key.
                throw FMPError.transport(block: endpoint.block, detail: "URLError \(urlError.code.rawValue)")
            }

            guard let http = response as? HTTPURLResponse else {
                throw FMPError.transport(block: endpoint.block, detail: "non-HTTP response")
            }

            switch http.statusCode {
            case 200..<300:
                return data
            case 401, 403:
                throw FMPError.unauthorized(block: endpoint.block)
            case 402:
                throw FMPError.notOnPlan(block: endpoint.block)
            case let status where retry.shouldRetry(status: status) && attempt + 1 < retry.maxAttempts:
                try await Task.sleep(for: retry.delay(forAttempt: attempt, retryAfter: RetryPolicy.retryAfterSeconds(http)))
                attempt += 1
            default:
                throw FMPError.http(block: endpoint.block, status: http.statusCode)
            }
        }
    }
}
