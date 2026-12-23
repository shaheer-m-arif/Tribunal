import Foundation

struct Level: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable { case support, resistance }
    let price: Double
    let kind: Kind
    /// 0...100.
    let strength: Int
    /// Swing pivots that touched this level.
    let touches: Int
}

/// Support and resistance from swing pivots plus volume-cluster levels (DESIGN.md §2). Returns the top 3 of each side.
enum Levels {
    static func compute(daily: [Bar], atr: Double?, lookback: Int = 250, pivotWindow: Int = 5) -> (support: [Level], resistance: [Level]) {
        let bars = Array(daily.suffix(lookback))
        guard bars.count > pivotWindow * 2 + 1, let last = bars.last else { return ([], []) }
        let price = last.close
        let tolerance = max((atr ?? price * 0.02) * 0.5, price * 0.002)

        // 1. Swing pivots.
        var pivotPrices: [(price: Double, index: Int)] = []
        for i in pivotWindow..<(bars.count - pivotWindow) {
            let window = bars[(i - pivotWindow)...(i + pivotWindow)]
            if bars[i].high >= (window.map(\.high).max() ?? .infinity) { pivotPrices.append((bars[i].high, i)) }
            if bars[i].low <= (window.map(\.low).min() ?? -.infinity) { pivotPrices.append((bars[i].low, i)) }
        }

        // 2. Cluster pivots that sit within tolerance of each other.
        struct Cluster { var prices: [Double]; var lastIndex: Int }
        var clusters: [Cluster] = []
        for pivot in pivotPrices.sorted(by: { $0.price < $1.price }) {
            if var cluster = clusters.last, let mean = cluster.prices.last, abs(pivot.price - mean) <= tolerance {
                cluster.prices.append(pivot.price)
                cluster.lastIndex = max(cluster.lastIndex, pivot.index)
                clusters[clusters.count - 1] = cluster
            } else {
                clusters.append(Cluster(prices: [pivot.price], lastIndex: pivot.index))
            }
        }

        // 3. Volume profile: volume traded per price bin across the lookback.
        let binWidth = tolerance
        let low = bars.map(\.low).min() ?? price
        var volumeByBin: [Int: Double] = [:]
        for bar in bars {
            let typical = (bar.high + bar.low + bar.close) / 3
            volumeByBin[Int((typical - low) / binWidth), default: 0] += bar.volume
        }
        let maxVolume = volumeByBin.values.max() ?? 1
        func volumeNorm(at p: Double) -> Double {
            (volumeByBin[Int((p - low) / binWidth)] ?? 0) / max(maxVolume, 1)
        }

        // 4. Score candidates: swing clusters, plus local volume-profile peaks.
        var candidates: [(price: Double, touches: Int, score: Double)] = []
        for cluster in clusters {
            let mean = cluster.prices.reduce(0, +) / Double(cluster.prices.count)
            let recency = Double(cluster.lastIndex) / Double(bars.count)
            let score = 18 * Double(min(cluster.prices.count, 4)) + 30 * volumeNorm(at: mean) + 12 * recency
            candidates.append((mean, cluster.prices.count, score))
        }
        for (bin, volume) in volumeByBin {
            let neighbours = [volumeByBin[bin - 1] ?? 0, volumeByBin[bin + 1] ?? 0]
            guard volume >= (neighbours.max() ?? 0), volume / maxVolume > 0.5 else { continue }
            let p = low + (Double(bin) + 0.5) * binWidth
            candidates.append((p, 0, 20 + 40 * volume / maxVolume))
        }

        // 5. De-duplicate within tolerance, keeping the stronger candidate.
        var kept: [(price: Double, touches: Int, score: Double)] = []
        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            if !kept.contains(where: { abs($0.price - candidate.price) <= tolerance }) { kept.append(candidate) }
        }

        func level(_ c: (price: Double, touches: Int, score: Double), kind: Level.Kind) -> Level {
            Level(price: c.price, kind: kind, strength: Int(min(max(c.score, 1), 100).rounded()), touches: c.touches)
        }
        let supports = kept.filter { $0.price < price - tolerance * 0.5 }
            .sorted { $0.score > $1.score }.prefix(3).map { level($0, kind: .support) }
            .sorted { $0.price > $1.price }
        let resistances = kept.filter { $0.price > price + tolerance * 0.5 }
            .sorted { $0.score > $1.score }.prefix(3).map { level($0, kind: .resistance) }
            .sorted { $0.price < $1.price }
        return (Array(supports), Array(resistances))
    }
}
