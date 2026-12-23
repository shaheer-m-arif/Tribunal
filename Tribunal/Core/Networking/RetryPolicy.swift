import Foundation

/// Exponential backoff with jitter for 429 / 5xx and transient transport failures.
struct RetryPolicy: Sendable {
    var maxAttempts: Int = 4
    var baseDelay: Duration = .milliseconds(400)
    var maxDelay: Duration = .seconds(8)

    func shouldRetry(status: Int) -> Bool {
        status == 429 || (500...599).contains(status)
    }

    func shouldRetry(urlError: URLError) -> Bool {
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost,
             .notConnectedToInternet, .dnsLookupFailed, .cannotFindHost:
            return true
        default:
            return false
        }
    }

    /// `attempt` is zero-based: the delay before the second try is `delay(forAttempt: 0, ...)`.
    /// A server-provided Retry-After wins, capped at `maxDelay`.
    func delay(forAttempt attempt: Int, retryAfter: TimeInterval?, jitter: Double = Double.random(in: 0.8...1.2)) -> Duration {
        if let retryAfter, retryAfter > 0 {
            return min(.seconds(retryAfter), maxDelay)
        }
        let exponent = min(max(attempt, 0), 10)
        let raw = baseDelay * (1 << exponent)
        let capped = min(raw, maxDelay)
        return min(capped * jitter, maxDelay)
    }

    static func retryAfterSeconds(_ response: HTTPURLResponse) -> TimeInterval? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
    }
}
