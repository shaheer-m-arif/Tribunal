import Foundation

/// Display formatting. All FormatStyle-based, so nothing here is shared mutable state.
enum Fmt {
    static let dash = "—"

    static func price(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        let digits = abs(value) < 1 ? 4 : 2
        return value.formatted(.number.precision(.fractionLength(digits)).grouping(.automatic))
    }

    static func signed(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        let digits = abs(value) < 1 && value != 0 ? 4 : 2
        return value.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always(includingZero: false)))
    }

    /// Input is already in percent units (1.23 -> "+1.23%").
    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        return value.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))) + "%"
    }

    static func compact(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)))
    }

    static func multiple(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        return value.formatted(.number.precision(.fractionLength(2))) + "×"
    }

    /// 24-hour local clock, "23:18:04".
    static func clock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02ld:%02ld:%02ld", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "4s", "2m 10s", "1h 3m".
    static func age(from date: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
}
