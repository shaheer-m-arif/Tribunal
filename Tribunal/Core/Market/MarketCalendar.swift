import Foundation

enum MarketSession: String, Sendable, Equatable {
    case preMarket
    case regular
    case afterHours
    case closed
    /// Non-US listing (e.g. TSX) or unknown exchange: we do not have a verified calendar, so we say so.
    case unverified

    var label: String {
        switch self {
        case .preMarket: "PRE-MARKET"
        case .regular: "REGULAR"
        case .afterHours: "AFTER-HOURS"
        case .closed: "CLOSED"
        case .unverified: "SESSION UNVERIFIED"
        }
    }

    /// Whether live polling should run.
    var isPollingWindow: Bool {
        switch self {
        case .preMarket, .regular, .afterHours, .unverified: true
        case .closed: false
        }
    }
}

/// Deterministic US equity session detection (NYSE/Nasdaq hours, New York time).
///
/// Holiday and early-close tables are hardcoded for 2026–2027 and MUST be checked against nyse.com
/// once a year. Outside the table's years the calendar reports `.unverified` instead of guessing.
enum MarketCalendar {
    static let usExchanges: Set<String> = [
        "NASDAQ", "NYSE", "AMEX", "NYSEARCA", "NYSE ARCA", "NYSE AMERICAN", "NYSEAMERICAN", "BATS", "CBOE", "NMS", "NGM", "NCM",
    ]

    static let coveredYears: ClosedRange<Int> = 2026...2027

    /// Full-day closures.
    static let holidays: Set<String> = [
        // 2026
        "2026-01-01", "2026-01-19", "2026-02-16", "2026-04-03", "2026-05-25",
        "2026-06-19", "2026-07-03", "2026-09-07", "2026-11-26", "2026-12-25",
        // 2027
        "2027-01-01", "2027-01-18", "2027-02-15", "2027-03-26", "2027-05-31",
        "2027-06-18", "2027-07-05", "2027-09-06", "2027-11-25", "2027-12-24",
    ]

    /// 13:00 ET close days.
    static let earlyCloses: Set<String> = [
        "2026-11-27", "2026-12-24",
        "2027-11-26",
    ]

    private static let preOpen = 4 * 60          // 04:00
    private static let regularOpen = 9 * 60 + 30 // 09:30
    private static let regularClose = 16 * 60    // 16:00
    private static let earlyClose = 13 * 60      // 13:00
    private static let afterClose = 20 * 60      // 20:00
    private static let earlyAfterClose = 17 * 60 // 17:00

    static func isUSExchange(_ exchange: String?) -> Bool {
        guard let exchange else { return false }
        return usExchanges.contains(exchange.uppercased())
    }

    static func session(at date: Date, exchange: String?) -> MarketSession {
        guard isUSExchange(exchange) else { return .unverified }

        let cal = ExchangeTime.calendar
        let c = cal.dateComponents([.year, .weekday, .hour, .minute], from: date)
        guard let year = c.year, let weekday = c.weekday, let hour = c.hour, let minute = c.minute else {
            return .unverified
        }
        guard coveredYears.contains(year) else { return .unverified }

        // Calendar weekday: 1 = Sunday, 7 = Saturday.
        if weekday == 1 || weekday == 7 { return .closed }

        let day = ExchangeTime.dayString(date)
        if holidays.contains(day) { return .closed }

        let isEarly = earlyCloses.contains(day)
        let close = isEarly ? earlyClose : regularClose
        let afterEnd = isEarly ? earlyAfterClose : afterClose
        let minutes = hour * 60 + minute

        switch minutes {
        case preOpen..<regularOpen: return .preMarket
        case regularOpen..<close: return .regular
        case close..<afterEnd: return .afterHours
        default: return .closed
        }
    }
}
