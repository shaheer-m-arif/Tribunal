import Foundation
import Testing
@testable import Tribunal

@Suite("Market calendar")
struct MarketCalendarTests {
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) throws -> Date {
        try #require(ExchangeTime.date(y, m, d, h, min))
    }

    @Test(arguments: [
        (8, 0, MarketSession.preMarket),
        (9, 29, .preMarket),
        (9, 30, .regular),
        (15, 59, .regular),
        (16, 0, .afterHours),
        (19, 59, .afterHours),
        (20, 0, .closed),
        (3, 59, .closed),
    ])
    func weekdaySessions(hour: Int, minute: Int, expected: MarketSession) throws {
        // Wednesday 2026-12-16.
        #expect(MarketCalendar.session(at: try at(2026, 12, 16, hour, minute), exchange: "NASDAQ") == expected)
    }

    @Test func weekendIsClosed() throws {
        #expect(MarketCalendar.session(at: try at(2026, 12, 19, 11, 0), exchange: "NYSE") == .closed)
        #expect(MarketCalendar.session(at: try at(2026, 12, 20, 11, 0), exchange: "NYSE") == .closed)
    }

    @Test func holidayIsClosed() throws {
        #expect(MarketCalendar.session(at: try at(2026, 12, 25, 11, 0), exchange: "NYSE") == .closed)
        #expect(MarketCalendar.session(at: try at(2026, 7, 3, 11, 0), exchange: "NYSE") == .closed)
    }

    @Test func earlyCloseShiftsSessions() throws {
        #expect(MarketCalendar.session(at: try at(2026, 11, 27, 12, 59), exchange: "NYSE") == .regular)
        #expect(MarketCalendar.session(at: try at(2026, 11, 27, 13, 0), exchange: "NYSE") == .afterHours)
        #expect(MarketCalendar.session(at: try at(2026, 11, 27, 17, 0), exchange: "NYSE") == .closed)
    }

    @Test func dstIsHandledByTimeZone() throws {
        // 2026-07-15 10:00 New York is EDT (UTC-4) = 14:00 UTC.
        let summer = try at(2026, 7, 15, 10, 0)
        #expect(summer.timeIntervalSince1970 == 1_784_124_000)
        #expect(MarketCalendar.session(at: summer, exchange: "NASDAQ") == .regular)
    }

    @Test func nonUSExchangeIsUnverified() throws {
        #expect(MarketCalendar.session(at: try at(2026, 12, 16, 11, 0), exchange: "TSX") == .unverified)
        #expect(MarketCalendar.session(at: try at(2026, 12, 16, 11, 0), exchange: nil) == .unverified)
    }

    @Test func yearOutsideTableIsUnverified() throws {
        #expect(MarketCalendar.session(at: try at(2028, 3, 15, 11, 0), exchange: "NYSE") == .unverified)
    }

    @Test func pollingWindow() {
        #expect(MarketSession.regular.isPollingWindow)
        #expect(MarketSession.unverified.isPollingWindow)
        #expect(!MarketSession.closed.isPollingWindow)
    }
}
