import Foundation
import Observation

@MainActor
@Observable
final class TerminalModel {
    let symbol: String

    private(set) var quote: Stamped<FMPQuote>?
    private(set) var profile: Stamped<FMPProfile>?
    private(set) var earnings: Stamped<EarningsEvent?>?
    private(set) var dailyBars: Stamped<[Bar]>?
    private(set) var intradayBars: Stamped<[Bar]>?
    /// Full live snapshot (all blocks). Built on load and pull-to-refresh, never reused across loads.
    private(set) var snapshot: TickerSnapshot?
    private(set) var snapshotLoading = false

    /// Block name -> failure message. A failed block is reported, never papered over with old data.
    private(set) var blockErrors: [String: String] = [:]
    private(set) var isLoading = false
    private(set) var session: MarketSession = .unverified

    private let fmp: FMPClient
    private var pollTask: Task<Void, Never>?

    static let quoteInterval: Duration = .seconds(5)
    /// Intraday bars refresh every 12th quote tick (60s).
    static let intradayEveryNTicks = 12
    /// During an active session, a quote older than this is shown as stale.
    static let staleAfter: TimeInterval = 15

    init(symbol: String, fmp: FMPClient) {
        self.symbol = symbol
        self.fmp = fmp
    }

    var exchange: String? { profile?.value.exchange ?? quote?.value.exchange }

    var sortedErrors: [String] { blockErrors.keys.sorted().compactMap { blockErrors[$0] } }

    /// Today's volume over FMP's average volume.
    var relativeVolume: Double? {
        guard let volume = quote?.value.volume, let average = profile?.value.averageVolume, average > 0 else { return nil }
        return volume / average
    }

    func isQuoteStale(now: Date) -> Bool {
        guard let quote else { return false }
        guard session != .closed else { return false }
        return now.timeIntervalSince(quote.fetchedAt) > Self.staleAfter
    }

    // MARK: - Loading

    /// Fetches every block in parallel, live. Each block reports its own success or failure.
    func load() async {
        isLoading = true
        defer { isLoading = false }

        let fmp = self.fmp
        let symbol = self.symbol
        async let quoteResult = Self.capture { try await fmp.quote(symbol) }
        async let profileResult = Self.capture { try await fmp.profile(symbol) }
        async let earningsResult = Self.capture { try await fmp.nextEarnings(symbol) }
        async let dailyResult = Self.capture { try await fmp.dailyBars(symbol) }
        async let intradayResult = Self.capture { try await fmp.intradayBars(symbol) }

        apply(await quoteResult, block: "Quote") { self.quote = $0 }
        apply(await profileResult, block: "Profile") { self.profile = $0 }
        apply(await earningsResult, block: "Earnings") { self.earnings = $0 }
        apply(await dailyResult, block: "Daily OHLCV") { self.dailyBars = $0 }
        apply(await intradayResult, block: "Intraday 5m") { self.intradayBars = $0 }

        session = MarketCalendar.session(at: Date(), exchange: exchange)
    }

    /// Fetches every snapshot block live. Failure names the blocks; there is no fallback to old data.
    func loadSnapshot(zoya: ZoyaClient, algorithms: [AlgorithmSource], mode: TradeMode) async {
        snapshotLoading = true
        defer { snapshotLoading = false }
        do {
            let inputs = try await SnapshotLoader.load(symbol: symbol, fmp: fmp, zoya: zoya)
            snapshot = await SnapshotAssembler.assemble(inputs, algorithms: algorithms, mode: mode)
            blockErrors["Snapshot"] = nil
        } catch {
            snapshot = nil
            blockErrors["Snapshot"] = error.bannerMessage
        }
    }

    func refreshQuote() async {
        let fmp = self.fmp
        let symbol = self.symbol
        apply(await Self.capture { try await fmp.quote(symbol) }, block: "Quote") { self.quote = $0 }
    }

    func refreshIntraday() async {
        let fmp = self.fmp
        let symbol = self.symbol
        apply(await Self.capture { try await fmp.intradayBars(symbol) }, block: "Intraday 5m") { self.intradayBars = $0 }
    }

    func dismissErrors() {
        blockErrors = [:]
    }

    // MARK: - Live polling

    /// Quote every 5s and intraday bars every 60s while in a session window. Stops when the view
    /// disappears or the app leaves the foreground.
    func startPolling() {
        stopPolling()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.quoteInterval)
                guard !Task.isCancelled, let self else { return }
                self.session = MarketCalendar.session(at: Date(), exchange: self.exchange)
                guard self.session.isPollingWindow else { continue }
                await self.refreshQuote()
                tick += 1
                if tick % Self.intradayEveryNTicks == 0 {
                    await self.refreshIntraday()
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Helpers

    private nonisolated static func capture<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    private func apply<T>(_ result: Result<T, Error>, block: String, assign: (T) -> Void) {
        switch result {
        case .success(let value):
            assign(value)
            blockErrors[block] = nil
        case .failure(let error):
            blockErrors[block] = error.bannerMessage
        }
    }
}
