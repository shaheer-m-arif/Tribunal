import Foundation

/// Deterministic indicators. Pure functions, no I/O. Every array result is index-aligned with its input;
/// positions without enough history are nil. The LLM never recomputes any of these (DESIGN.md §0.4).
enum Indicators {
    static func sma(_ values: [Double], _ period: Int) -> [Double?] {
        guard period > 0, values.count >= period else { return Array(repeating: nil, count: values.count) }
        var result = [Double?](repeating: nil, count: values.count)
        var sum = values[0..<period].reduce(0, +)
        result[period - 1] = sum / Double(period)
        for i in period..<values.count {
            sum += values[i] - values[i - period]
            result[i] = sum / Double(period)
        }
        return result
    }

    /// EMA seeded with the SMA of the first `period` values.
    static func ema(_ values: [Double], _ period: Int) -> [Double?] {
        ema(values.map { Optional($0) }, period)
    }

    /// EMA over a series that may start with nils (e.g. a MACD line). Seeds at the first full window of non-nil values.
    static func ema(_ values: [Double?], _ period: Int) -> [Double?] {
        var result = [Double?](repeating: nil, count: values.count)
        guard period > 0, let firstIndex = values.firstIndex(where: { $0 != nil }) else { return result }
        let seedEnd = firstIndex + period
        guard seedEnd <= values.count else { return result }
        let seed = values[firstIndex..<seedEnd].compactMap { $0 }
        guard seed.count == period else { return result }
        var previous = seed.reduce(0, +) / Double(period)
        result[seedEnd - 1] = previous
        let alpha = 2.0 / Double(period + 1)
        var i = seedEnd
        while i < values.count {
            guard let value = values[i] else { break }
            previous = alpha * value + (1 - alpha) * previous
            result[i] = previous
            i += 1
        }
        return result
    }

    /// Wilder RSI.
    static func rsi(_ closes: [Double], period: Int = 14) -> [Double?] {
        var result = [Double?](repeating: nil, count: closes.count)
        guard period > 0, closes.count > period else { return result }
        var gain = 0.0, loss = 0.0
        for i in 1...period {
            let change = closes[i] - closes[i - 1]
            if change >= 0 { gain += change } else { loss -= change }
        }
        var avgGain = gain / Double(period)
        var avgLoss = loss / Double(period)
        result[period] = rsiValue(avgGain, avgLoss)
        if closes.count > period + 1 {
            for i in (period + 1)..<closes.count {
                let change = closes[i] - closes[i - 1]
                let g = max(change, 0), l = max(-change, 0)
                avgGain = (avgGain * Double(period - 1) + g) / Double(period)
                avgLoss = (avgLoss * Double(period - 1) + l) / Double(period)
                result[i] = rsiValue(avgGain, avgLoss)
            }
        }
        return result
    }

    private static func rsiValue(_ avgGain: Double, _ avgLoss: Double) -> Double {
        if avgLoss == 0 { return avgGain == 0 ? 50 : 100 }
        return 100 - 100 / (1 + avgGain / avgLoss)
    }

    struct MACDResult: Sendable, Equatable {
        let macd: [Double?]
        let signal: [Double?]
        let histogram: [Double?]
    }

    static func macd(_ closes: [Double], fast: Int = 12, slow: Int = 26, signal: Int = 9) -> MACDResult {
        let fastEMA = ema(closes, fast)
        let slowEMA = ema(closes, slow)
        let line: [Double?] = zip(fastEMA, slowEMA).map { f, s in
            guard let f, let s else { return nil }
            return f - s
        }
        let signalLine = ema(line, signal)
        let histogram: [Double?] = zip(line, signalLine).map { m, s in
            guard let m, let s else { return nil }
            return m - s
        }
        return MACDResult(macd: line, signal: signalLine, histogram: histogram)
    }

    /// Wilder ATR.
    static func atr(_ bars: [Bar], period: Int = 14) -> [Double?] {
        var result = [Double?](repeating: nil, count: bars.count)
        guard period > 0, bars.count > period else { return result }
        var trs = [Double](repeating: 0, count: bars.count)
        for i in 1..<bars.count {
            let prevClose = bars[i - 1].close
            trs[i] = max(bars[i].high - bars[i].low, abs(bars[i].high - prevClose), abs(bars[i].low - prevClose))
        }
        var current = trs[1...period].reduce(0, +) / Double(period)
        result[period] = current
        if bars.count > period + 1 {
            for i in (period + 1)..<bars.count {
                current = (current * Double(period - 1) + trs[i]) / Double(period)
                result[i] = current
            }
        }
        return result
    }

    struct BollingerResult: Sendable, Equatable {
        let middle: [Double?]
        let upper: [Double?]
        let lower: [Double?]
    }

    /// Bollinger bands with population standard deviation.
    static func bollinger(_ closes: [Double], period: Int = 20, k: Double = 2) -> BollingerResult {
        let mid = sma(closes, period)
        var upper = [Double?](repeating: nil, count: closes.count)
        var lower = [Double?](repeating: nil, count: closes.count)
        guard period > 0, closes.count >= period else { return BollingerResult(middle: mid, upper: upper, lower: lower) }
        for i in (period - 1)..<closes.count {
            guard let m = mid[i] else { continue }
            let window = closes[(i - period + 1)...i]
            let variance = window.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(period)
            let sd = variance.squareRoot()
            upper[i] = m + k * sd
            lower[i] = m - k * sd
        }
        return BollingerResult(middle: mid, upper: upper, lower: lower)
    }

    /// Session VWAP over intraday bars, reset at each New York trading day, using the typical price.
    static func vwap(_ bars: [Bar]) -> [Double?] {
        var result = [Double?](repeating: nil, count: bars.count)
        var currentDay: Date?
        var cumulativePV = 0.0, cumulativeV = 0.0
        for (i, bar) in bars.enumerated() {
            let day = ExchangeTime.calendar.startOfDay(for: bar.time)
            if day != currentDay {
                currentDay = day
                cumulativePV = 0
                cumulativeV = 0
            }
            let typical = (bar.high + bar.low + bar.close) / 3
            cumulativePV += typical * bar.volume
            cumulativeV += bar.volume
            result[i] = cumulativeV > 0 ? cumulativePV / cumulativeV : nil
        }
        return result
    }

    /// Today's volume over the average volume.
    static func relativeVolume(volume: Double?, average: Double?) -> Double? {
        guard let volume, let average, average > 0 else { return nil }
        return volume / average
    }

    /// Gap versus the previous close, in percent.
    static func gapPercent(open: Double?, previousClose: Double?) -> Double? {
        guard let open, let previousClose, previousClose > 0 else { return nil }
        return (open / previousClose - 1) * 100
    }

    /// Annualised realised volatility (sample stdev of log returns over the last `window` returns), in percent.
    static func realizedVolatility(_ closes: [Double], window: Int) -> Double? {
        guard window > 1, closes.count > window else { return nil }
        let tail = Array(closes.suffix(window + 1))
        var returns: [Double] = []
        for i in 1..<tail.count {
            guard tail[i - 1] > 0, tail[i] > 0 else { return nil }
            returns.append(log(tail[i] / tail[i - 1]))
        }
        let mean = returns.reduce(0, +) / Double(returns.count)
        let variance = returns.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(returns.count - 1)
        return variance.squareRoot() * 252.0.squareRoot() * 100
    }

    /// Maximum peak-to-trough drawdown over the last `window` closes, as a negative percent (e.g. -23.4).
    static func maxDrawdown(_ closes: [Double], window: Int = 252) -> Double? {
        let tail = Array(closes.suffix(window))
        guard tail.count > 1 else { return nil }
        var peak = tail[0]
        var worst = 0.0
        for close in tail {
            peak = max(peak, close)
            if peak > 0 { worst = min(worst, close / peak - 1) }
        }
        return worst * 100
    }

    /// Beta of `asset` against `market` from daily returns over the last `window` common trading days.
    static func beta(asset: [Bar], market: [Bar], window: Int = 252) -> Double? {
        let cal = ExchangeTime.calendar
        var marketByDay: [Date: Double] = [:]
        for bar in market { marketByDay[cal.startOfDay(for: bar.time)] = bar.close }
        var pairs: [(Double, Double)] = []
        for bar in asset {
            let day = cal.startOfDay(for: bar.time)
            if let m = marketByDay[day] { pairs.append((bar.close, m)) }
        }
        pairs = Array(pairs.suffix(window + 1))
        guard pairs.count > 30 else { return nil }
        var assetReturns: [Double] = [], marketReturns: [Double] = []
        for i in 1..<pairs.count {
            guard pairs[i - 1].0 > 0, pairs[i - 1].1 > 0 else { continue }
            assetReturns.append(pairs[i].0 / pairs[i - 1].0 - 1)
            marketReturns.append(pairs[i].1 / pairs[i - 1].1 - 1)
        }
        let n = Double(assetReturns.count)
        guard n > 2 else { return nil }
        let meanA = assetReturns.reduce(0, +) / n
        let meanM = marketReturns.reduce(0, +) / n
        var covariance = 0.0, variance = 0.0
        for i in 0..<assetReturns.count {
            covariance += (assetReturns[i] - meanA) * (marketReturns[i] - meanM)
            variance += (marketReturns[i] - meanM) * (marketReturns[i] - meanM)
        }
        guard variance > 0 else { return nil }
        return covariance / variance
    }

    /// Percent change from `bars` ago to the last close.
    static func returnOver(_ closes: [Double], bars: Int) -> Double? {
        guard bars > 0, closes.count > bars, closes[closes.count - 1 - bars] > 0 else { return nil }
        return (closes[closes.count - 1] / closes[closes.count - 1 - bars] - 1) * 100
    }

    /// Weekly bars aggregated from daily bars (ISO weeks in New York time). Oldest first.
    static func weekly(_ daily: [Bar]) -> [Bar] {
        var cal = ExchangeTime.calendar
        cal.firstWeekday = 2
        var result: [Bar] = []
        var currentKey: DateComponents?
        for bar in daily {
            let key = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: bar.time)
            if key == currentKey, let last = result.last {
                result[result.count - 1] = Bar(
                    time: last.time, open: last.open, high: max(last.high, bar.high),
                    low: min(last.low, bar.low), close: bar.close, volume: last.volume + bar.volume
                )
            } else {
                currentKey = key
                result.append(bar)
            }
        }
        return result
    }
}
