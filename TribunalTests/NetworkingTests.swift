import Foundation
import Testing
@testable import Tribunal

@Suite("Networking primitives")
struct NetworkingTests {
    @Test func retriesOnlyThrottleAndServerErrors() {
        let policy = RetryPolicy()
        #expect(policy.shouldRetry(status: 429))
        #expect(policy.shouldRetry(status: 500))
        #expect(policy.shouldRetry(status: 503))
        #expect(!policy.shouldRetry(status: 400))
        #expect(!policy.shouldRetry(status: 401))
        #expect(!policy.shouldRetry(status: 404))
    }

    @Test func backoffGrowsAndCaps() {
        let policy = RetryPolicy(maxAttempts: 4, baseDelay: .milliseconds(400), maxDelay: .seconds(8))
        #expect(policy.delay(forAttempt: 0, retryAfter: nil, jitter: 1) == .milliseconds(400))
        #expect(policy.delay(forAttempt: 1, retryAfter: nil, jitter: 1) == .milliseconds(800))
        #expect(policy.delay(forAttempt: 2, retryAfter: nil, jitter: 1) == .milliseconds(1600))
        #expect(policy.delay(forAttempt: 9, retryAfter: nil, jitter: 1) == .seconds(8))
        #expect(policy.delay(forAttempt: 9, retryAfter: nil, jitter: 1.2) == .seconds(8))
    }

    @Test func retryAfterWinsButIsCapped() {
        let policy = RetryPolicy(maxDelay: .seconds(8))
        #expect(policy.delay(forAttempt: 0, retryAfter: 3, jitter: 1) == .seconds(3))
        #expect(policy.delay(forAttempt: 0, retryAfter: 120, jitter: 1) == .seconds(8))
    }

    @Test func endpointURLCarriesKeyButDedupKeyDoesNot() throws {
        let endpoint = FMPEndpoint.quote("AAPL")
        let url = try endpoint.url(apiKey: "SECRET123")
        #expect(url.absoluteString.contains("apikey=SECRET123"))
        #expect(url.absoluteString.hasPrefix("https://financialmodelingprep.com/stable/quote?"))
        #expect(!endpoint.dedupKey.contains("SECRET123"))
        #expect(endpoint.dedupKey == "quote?symbol=AAPL")
    }

    @Test func dedupKeyIsOrderIndependent() {
        let a = FMPEndpoint(block: "x", path: "p", query: ["b": "2", "a": "1"])
        let b = FMPEndpoint(block: "x", path: "p", query: ["a": "1", "b": "2"])
        #expect(a.dedupKey == b.dedupKey)
    }

    @Test func errorMessagesNeverContainTheKey() {
        let errors: [FMPError] = [
            .transport(block: "Quote", detail: "URLError -1001"),
            .http(block: "Quote", status: 500),
            .unauthorized(block: "Quote"),
        ]
        for error in errors {
            #expect(!(error.errorDescription ?? "").contains("apikey"))
        }
    }

    @Test(arguments: [
        (" aapl ", "AAPL"),
        ("brk.b", "BRK.B"),
        ("CVE.TO", "CVE.TO"),
        ("^GSPC", "^GSPC"),
    ])
    func symbolNormalization(raw: String, expected: String) {
        #expect(TickerSymbol.normalize(raw) == expected)
    }

    @Test(arguments: ["", "   ", "DROP TABLE", "AAPL;", "ÄPPLE", "ABCDEFGHIJKLMNOP"])
    func symbolRejection(raw: String) {
        #expect(TickerSymbol.normalize(raw) == nil)
    }

    @Test func clientRejectsInvalidSymbolWithoutNetwork() async {
        let client = FMPClient(session: FMPClient.makeUncachedSession()) { "unused" }
        await #expect(throws: FMPError.invalidSymbol("DROP TABLE")) {
            _ = try await client.quote("DROP TABLE")
        }
    }

    @Test func clientReportsMissingKey() async {
        let client = FMPClient(session: FMPClient.makeUncachedSession()) { nil }
        await #expect(throws: FMPError.missingAPIKey) {
            _ = try await client.quote("AAPL")
        }
    }
}
