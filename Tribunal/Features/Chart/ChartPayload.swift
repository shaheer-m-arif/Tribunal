import Foundation

enum ChartTimeframe: String, CaseIterable, Identifiable, Sendable {
    case fiveMinute = "5M"
    case daily = "1D"
    case weekly = "1W"
    var id: String { rawValue }
}

struct ChartOverlays: Equatable, Sendable {
    var sma50 = true
    var sma200 = true
    var ema9 = false
    var ema21 = false
    var vwap = false
    var levels = true
    var plan = true
    var earnings = true
}

struct ChartPalette: Sendable, Equatable {
    let sheet, rule, ink, inkSoft, seal, gain, loss: String
}

/// Builds the JSON the chart page renders. All indicator math happens in Swift (DESIGN.md §0.4).
enum ChartPayload {
    private struct Point: Encodable { let time: Time; let value: Double }
    private struct Candle: Encodable { let time: Time; let open, high, low, close: Double }
    private struct Vol: Encodable { let time: Time; let value: Double; let color: String }
    private struct Line: Encodable { let title: String; let color: String; let width: Int; let dashed: Bool; let data: [Point] }
    private struct Horizontal: Encodable { let price: Double; let title: String; let color: String; let width: Int; let dashed: Bool }
    private struct Marker: Encodable { let time: Time; let text: String }

    /// Intraday charts use exchange-local epoch seconds (so the axis reads New York time); others use "yyyy-MM-dd".
    private enum Time: Encodable {
        case seconds(Int)
        case day(String)
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .seconds(let s): try c.encode(s)
            case .day(let d): try c.encode(d)
            }
        }
    }

    private struct Payload: Encodable {
        let intraday: Bool
        let sheet, rule, inkSoft, seal, gain, loss: String
        let candles: [Candle]
        let volume: [Vol]
        let lines: [Line]
        let levels: [Horizontal]
        let markers: [Marker]
    }

    static func json(
        timeframe: ChartTimeframe, daily: [Bar], intraday: [Bar], overlays: ChartOverlays, snapshot: TickerSnapshot?,
        plan: LevelPlan?, earningsDates: [Date], palette: ChartPalette
    ) -> String? {
        let isIntraday = timeframe == .fiveMinute
        var bars: [Bar]
        switch timeframe {
        case .fiveMinute: bars = intraday
        case .daily: bars = daily
        case .weekly: bars = Indicators.weekly(daily)
        }
        guard !bars.isEmpty else { return nil }
        bars = bars.sorted { $0.time < $1.time }

        func time(_ date: Date) -> Time {
            if isIntraday {
                let offset = ExchangeTime.newYork.secondsFromGMT(for: date)
                return .seconds(Int(date.timeIntervalSince1970) + offset)
            }
            return .day(ExchangeTime.dayString(date))
        }

        let candles = bars.map { Candle(time: time($0.time), open: $0.open, high: $0.high, low: $0.low, close: $0.close) }
        let volumes = bars.map { Vol(time: time($0.time), value: $0.volume, color: $0.close >= $0.open ? palette.gain + "88" : palette.loss + "88") }
        let closes = bars.map(\.close)

        func series(_ title: String, _ values: [Double?], color: String, dashed: Bool = false) -> Line {
            var points: [Point] = []
            for (index, value) in values.enumerated() {
                if let value, index < bars.count { points.append(Point(time: time(bars[index].time), value: value)) }
            }
            return Line(title: title, color: color, width: 1, dashed: dashed, data: points)
        }

        var lines: [Line] = []
        if overlays.sma50 { lines.append(series("SMA 50", Indicators.sma(closes, 50), color: palette.ink)) }
        if overlays.sma200 { lines.append(series("SMA 200", Indicators.sma(closes, 200), color: palette.inkSoft, dashed: true)) }
        if overlays.ema9 { lines.append(series("EMA 9", Indicators.ema(closes, 9), color: palette.seal)) }
        if overlays.ema21 { lines.append(series("EMA 21", Indicators.ema(closes, 21), color: palette.seal, dashed: true)) }
        if overlays.vwap, isIntraday {
            // VWAP resets each New York session.
            var values: [Double?] = []
            var dayStart = 0
            for index in bars.indices {
                if index > 0, ExchangeTime.calendar.startOfDay(for: bars[index].time) != ExchangeTime.calendar.startOfDay(for: bars[index - 1].time) { dayStart = index }
                values.append(Indicators.vwap(Array(bars[dayStart...index])).last ?? nil)
            }
            lines.append(series("VWAP", values, color: palette.ink, dashed: true))
        }

        var levels: [Horizontal] = []
        if overlays.levels, let snapshot {
            for level in snapshot.supports { levels.append(Horizontal(price: level.price, title: "S", color: palette.gain + "99", width: 1, dashed: true)) }
            for level in snapshot.resistances { levels.append(Horizontal(price: level.price, title: "R", color: palette.loss + "99", width: 1, dashed: true)) }
        }
        if overlays.plan, let plan {
            levels.append(Horizontal(price: plan.entry, title: "Entry", color: palette.ink, width: 2, dashed: false))
            levels.append(Horizontal(price: plan.stop, title: "Stop", color: palette.loss, width: 2, dashed: false))
            levels.append(Horizontal(price: plan.target, title: "Target", color: palette.gain, width: 2, dashed: false))
        }

        var markers: [Marker] = []
        if overlays.earnings, !isIntraday {
            for date in earningsDates {
                // Snap to the bar that contains the report date.
                if let bar = bars.last(where: { $0.time <= date.addingTimeInterval(86_400) }), bar.time >= (bars.first?.time ?? bar.time) {
                    markers.append(Marker(time: time(bar.time), text: "E"))
                }
            }
        }

        let payload = Payload(
            intraday: isIntraday, sheet: palette.sheet, rule: palette.rule, inkSoft: palette.inkSoft, seal: palette.seal,
            gain: palette.gain, loss: palette.loss, candles: candles, volume: volumes, lines: lines, levels: levels,
            markers: markers.sorted { sortKey($0.time) < sortKey($1.time) }
        )
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func sortKey(_ time: Time) -> String {
        switch time {
        case .seconds(let s): String(format: "%020d", s)
        case .day(let d): d
        }
    }
}
