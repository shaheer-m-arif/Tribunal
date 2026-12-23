import Foundation
import Observation

@MainActor
@Observable
final class CommandBarModel {
    var query: String = ""
    private(set) var results: [FMPSearchResult] = []
    private(set) var searchError: String?
    private(set) var isSearching = false

    private(set) var quotes: [String: Stamped<FMPQuote>] = [:]
    private(set) var quoteErrors: [String: String] = [:]

    /// Symbols the watchlist poll covers. Set by the view from SwiftData.
    var watchSymbols: [String] = []

    private let fmp: FMPClient
    private var searchTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    static let pollInterval: Duration = .seconds(5)

    init(fmp: FMPClient) {
        self.fmp = fmp
    }

    // MARK: - Search

    func queryChanged() {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            searchError = nil
            isSearching = false
            return
        }
        let fmp = self.fmp
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.isSearching = true
            do {
                let found = try await fmp.search(trimmed)
                guard !Task.isCancelled, let self else { return }
                self.results = found
                self.searchError = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.results = []
                self.searchError = error.bannerMessage
            }
            self?.isSearching = false
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        query = ""
        results = []
        searchError = nil
        isSearching = false
    }

    // MARK: - Watchlist quotes

    func refreshQuotes() async {
        let symbols = watchSymbols
        guard !symbols.isEmpty else { return }
        let fmp = self.fmp

        let outcomes = await withTaskGroup(of: (String, Result<Stamped<FMPQuote>, Error>).self) { group in
            for symbol in symbols {
                group.addTask {
                    do {
                        return (symbol, .success(try await fmp.quote(symbol)))
                    } catch {
                        return (symbol, .failure(error))
                    }
                }
            }
            var collected: [(String, Result<Stamped<FMPQuote>, Error>)] = []
            for await outcome in group {
                collected.append(outcome)
            }
            return collected
        }

        for (symbol, outcome) in outcomes {
            switch outcome {
            case .success(let quote):
                quotes[symbol] = quote
                quoteErrors[symbol] = nil
            case .failure(let error):
                quoteErrors[symbol] = error.bannerMessage
            }
        }
    }

    /// Polls every 5s while any watched name is in a session window; idles otherwise.
    func startPolling() {
        stopPolling()
        pollTask = Task { [weak self] in
            await self?.refreshQuotes()
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled, let self else { return }
                if self.anyInPollingWindow(now: Date()) {
                    await self.refreshQuotes()
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func anyInPollingWindow(now: Date) -> Bool {
        watchSymbols.contains { symbol in
            MarketCalendar.session(at: now, exchange: quotes[symbol]?.value.exchange).isPollingWindow
        }
    }
}
