import Foundation

/// A user's algorithm file.
struct AlgorithmSource: Sendable, Equatable, Identifiable {
    let fileName: String
    let code: String
    /// The owner allowed a "fail" from this file to force NO-GO. Algorithms can only tighten a verdict, never loosen it.
    let canBlock: Bool

    var id: String { fileName }
}

struct AlgorithmManifest: Sendable, Equatable {
    let id: String
    let name: String
    let version: String
    let description: String
}

struct AlgorithmResult: Codable, Sendable, Equatable {
    enum Outcome: String, Codable, Sendable { case pass, flag, fail }

    struct Metric: Codable, Sendable, Equatable {
        let key: String
        let value: Double
    }

    let id: String
    let name: String
    var outcome: Outcome = .pass
    var signal: String?
    var note: String?
    var metrics: [Metric] = []
    var error: String?
    var canBlock = false

    func facts(asOf: Date) -> [Fact] {
        var f = FactBuilder()
        guard error == nil else { return [] }
        f.text("algo.\(id).outcome", "\(name): outcome", outcome.rawValue, asOf: asOf)
        f.text("algo.\(id).signal", "\(name): signal", signal, asOf: asOf)
        f.text("algo.\(id).note", "\(name): note", note, asOf: asOf)
        for metric in metrics { f.number("algo.\(id).\(metric.key)", "\(name): \(metric.key)", metric.value, asOf: asOf) }
        return f.facts
    }
}

/// What `evaluate(input)` receives.
struct AlgorithmInput: Sendable {
    let symbol: String
    let mode: String
    let price: Double
    let atr: Double?
    let facts: [Fact]
    let supports: [Double]
    let resistances: [Double]
    let bars: [Bar]

    init(symbol: String, mode: String, price: Double, atr: Double? = nil, facts: [Fact] = [], supports: [Double] = [],
         resistances: [Double] = [], bars: [Bar] = []) {
        self.symbol = symbol
        self.mode = mode
        self.price = price
        self.atr = atr
        self.facts = facts
        self.supports = supports
        self.resistances = resistances
        self.bars = bars
    }

    init(snapshot: TickerSnapshot, bars: [Bar], mode: TradeMode) {
        symbol = snapshot.symbol
        self.mode = mode.rawValue
        price = snapshot.price
        atr = snapshot.atr
        // Algorithms never see each other's output, so load order cannot change a result.
        facts = snapshot.facts.filter { !$0.id.hasPrefix("algo.") }
        supports = snapshot.supports.map(\.price)
        resistances = snapshot.resistances.map(\.price)
        self.bars = bars
    }

    var json: String {
        var values: [String: Any] = [:]
        for fact in facts {
            switch fact.value {
            case .number(let v): values[fact.id] = v
            case .text(let s): values[fact.id] = s
            case .flag(let b): values[fact.id] = b
            }
        }
        let root: [String: Any] = [
            "symbol": symbol, "mode": mode, "price": price, "atr": atr as Any? ?? NSNull(), "facts": values,
            "supports": supports, "resistances": resistances,
            "bars": bars.map { ["t": $0.time.timeIntervalSince1970, "o": $0.open, "h": $0.high, "l": $0.low, "c": $0.close, "v": $0.volume] },
        ]
        let data = (try? JSONSerialization.data(withJSONObject: root)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
