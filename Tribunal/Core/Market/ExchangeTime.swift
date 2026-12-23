import Foundation

/// US exchange-time helpers. FMP returns intraday timestamps as naive "yyyy-MM-dd HH:mm:ss" strings in
/// exchange (New York) time, and EOD dates as "yyyy-MM-dd". Parsing is done by hand so no shared,
/// non-Sendable DateFormatter is needed.
enum ExchangeTime {
    static let newYork: TimeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar
    }()

    /// Parses "yyyy-MM-dd" or "yyyy-MM-dd HH:mm[:ss]" as New York local time.
    static func parse(_ string: String) -> Date? {
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard let datePart = parts.first else { return nil }
        let ymd = datePart.split(separator: "-").compactMap { Int($0) }
        guard ymd.count == 3 else { return nil }

        var components = DateComponents(year: ymd[0], month: ymd[1], day: ymd[2], hour: 0, minute: 0, second: 0)
        if parts.count > 1 {
            let hms = parts[1].split(separator: ":").compactMap { Int($0) }
            guard hms.count >= 2 else { return nil }
            components.hour = hms[0]
            components.minute = hms[1]
            components.second = hms.count > 2 ? hms[2] : 0
        }
        return calendar.date(from: components)
    }

    /// "yyyy-MM-dd" in New York time, for FMP `from`/`to` query params.
    static func dayString(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let y = c.year ?? 1970, m = c.month ?? 1, d = c.day ?? 1
        return String(format: "%04ld-%02ld-%02ld", y, m, d)
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
    }

    /// Whole New York calendar days from `from` to `to` (negative if `to` is earlier).
    static func daysBetween(_ from: Date, _ to: Date) -> Int {
        let start = calendar.startOfDay(for: from)
        let end = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
