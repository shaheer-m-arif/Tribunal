import Foundation
import Testing
@testable import Tribunal

@Suite("FMP decoding")
struct FMPDecodingTests {
    @Test func decodesQuote() throws {
        let quotes = try FMPDecoding.decodeArray(FMPQuote.self, from: Fixture.data("quote"), block: "Quote")
        let quote = try #require(quotes.first)
        #expect(quote.symbol == "AAPL")
        #expect(quote.price == 232.8)
        #expect(quote.changePercentage == 2.1008)
        #expect(quote.exchange == "NASDAQ")
        #expect(quote.yearLow == 164.08)
    }

    @Test func decodesProfile() throws {
        let profiles = try FMPDecoding.decodeArray(FMPProfile.self, from: Fixture.data("profile"), block: "Profile")
        let profile = try #require(profiles.first)
        #expect(profile.sector == "Technology")
        #expect(profile.averageVolume == 50_542_058)
        #expect(profile.currency == "USD")
    }

    @Test func decodesSearch() throws {
        let results = try FMPDecoding.decodeArray(FMPSearchResult.self, from: Fixture.data("search"), block: "Search")
        #expect(results.count == 2)
        #expect(results[0].id != results[1].id)
    }

    @Test func dailyBarsAreSortedOldestFirst() throws {
        let dtos = try FMPDecoding.decodeArray(FMPBarDTO.self, from: Fixture.data("eod"), block: "Daily OHLCV")
        let bars = FMPDecoding.bars(from: dtos)
        #expect(bars.count == 3)
        #expect(bars.map(\.close) == [236, 228.01, 232.8])
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.time < $1.time })
    }

    @Test func intradayParsesNewYorkTimeAndDropsBadRows() throws {
        let dtos = try FMPDecoding.decodeArray(FMPBarDTO.self, from: Fixture.data("intraday"), block: "Intraday 5m")
        let bars = FMPDecoding.bars(from: dtos)
        #expect(bars.count == 3)
        let open = try #require(ExchangeTime.date(2025, 2, 4, 9, 30))
        #expect(bars.contains { $0.time == open })
        // 09:30 New York on 2025-02-04 (EST, UTC-5) is 14:30 UTC.
        #expect(open.timeIntervalSince1970 == 1_738_679_400)
    }

    @Test func lastSessionsKeepsMostRecentDays() throws {
        let dtos = try FMPDecoding.decodeArray(FMPBarDTO.self, from: Fixture.data("intraday"), block: "Intraday 5m")
        let bars = FMPDecoding.bars(from: dtos)
        #expect(FMPDecoding.lastSessions(bars, sessions: 1).count == 2)
        #expect(FMPDecoding.lastSessions(bars, sessions: 5).count == 3)
        #expect(FMPDecoding.lastSessions([], sessions: 5).isEmpty)
    }

    @Test func apiErrorBodyBecomesTypedError() throws {
        #expect(throws: FMPError.self) {
            _ = try FMPDecoding.decodeArray(FMPQuote.self, from: Fixture.data("error"), block: "Quote")
        }
        do {
            _ = try FMPDecoding.decodeArray(FMPQuote.self, from: Fixture.data("error"), block: "Quote")
        } catch let error as FMPError {
            guard case .api(let block, _) = error else {
                Issue.record("expected .api, got \(error)")
                return
            }
            #expect(block == "Quote")
        }
    }

    @Test func garbageIsADecodingError() {
        do {
            _ = try FMPDecoding.decodeArray(FMPQuote.self, from: Data("<html>".utf8), block: "Quote")
            Issue.record("expected failure")
        } catch let error as FMPError {
            guard case .decoding = error else {
                Issue.record("expected .decoding, got \(error)")
                return
            }
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func nextEarningsPicksNearestUnreported() throws {
        let rows = try FMPDecoding.decodeArray(FMPEarningsRow.self, from: Fixture.data("earnings"), block: "Earnings")
        let now = try #require(ExchangeTime.date(2025, 2, 4, 12, 0))
        let next = try #require(EarningsSelector.next(from: rows, now: now))
        #expect(ExchangeTime.dayString(next.date) == "2025-05-01")
        #expect(next.epsEstimated == 1.62)
    }

    @Test func nextEarningsIsNilWhenAllReportedOrPast() throws {
        let rows = try FMPDecoding.decodeArray(FMPEarningsRow.self, from: Fixture.data("earnings"), block: "Earnings")
        let later = try #require(ExchangeTime.date(2025, 8, 1, 12, 0))
        #expect(EarningsSelector.next(from: rows, now: later) == nil)
    }

    @Test func earningsTodayStillCounts() throws {
        let rows = try FMPDecoding.decodeArray(FMPEarningsRow.self, from: Fixture.data("earnings"), block: "Earnings")
        let reportDayEvening = try #require(ExchangeTime.date(2025, 5, 1, 18, 0))
        let next = try #require(EarningsSelector.next(from: rows, now: reportDayEvening))
        #expect(ExchangeTime.dayString(next.date) == "2025-05-01")
    }
}
