import Foundation

/// A value plus the moment it arrived. Every displayed number carries its age (DESIGN.md §2).
struct Stamped<Value: Sendable>: Sendable {
    let value: Value
    let fetchedAt: Date
}

extension Stamped: Equatable where Value: Equatable {}

// MARK: - Raw FMP DTOs (field names as FMP returns them; everything non-essential is optional)

struct FMPQuote: Decodable, Sendable, Equatable {
    let symbol: String
    let name: String?
    let price: Double
    let change: Double?
    /// Already in percent units: 1.23 means +1.23%.
    let changePercentage: Double?
    let volume: Double?
    let dayLow: Double?
    let dayHigh: Double?
    let yearHigh: Double?
    let yearLow: Double?
    let marketCap: Double?
    let priceAvg50: Double?
    let priceAvg200: Double?
    let exchange: String?
    let open: Double?
    let previousClose: Double?
    /// Unix seconds of the last trade, when provided.
    let timestamp: Double?
}

struct FMPProfile: Decodable, Sendable, Equatable {
    let symbol: String
    let companyName: String?
    let currency: String?
    let exchange: String?
    let exchangeFullName: String?
    let industry: String?
    let sector: String?
    let country: String?
    let description: String?
    let website: String?
    let marketCap: Double?
    let averageVolume: Double?
    let beta: Double?
    let isEtf: Bool?
    let isActivelyTrading: Bool?
}

struct FMPSearchResult: Decodable, Sendable, Hashable, Identifiable {
    let symbol: String
    let name: String?
    let currency: String?
    let exchange: String?
    let exchangeFullName: String?

    var id: String { "\(symbol)|\(exchange ?? "")" }
}

struct FMPBarDTO: Decodable, Sendable {
    let date: String
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double?
}

struct FMPEarningsRow: Decodable, Sendable, Equatable {
    let symbol: String
    let date: String
    let epsActual: Double?
    let epsEstimated: Double?
    let revenueActual: Double?
    let revenueEstimated: Double?
}

// MARK: - App-side types

struct Bar: Sendable, Equatable {
    let time: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double
}

struct EarningsEvent: Sendable, Equatable {
    let date: Date
    let epsEstimated: Double?
    let revenueEstimated: Double?
}

enum EarningsSelector {
    /// The next unreported earnings date on or after today (New York calendar day).
    static func next(from rows: [FMPEarningsRow], now: Date) -> EarningsEvent? {
        let today = ExchangeTime.calendar.startOfDay(for: now)
        return rows
            .filter { $0.epsActual == nil }
            .compactMap { row -> EarningsEvent? in
                guard let date = ExchangeTime.parse(row.date), date >= today else { return nil }
                return EarningsEvent(date: date, epsEstimated: row.epsEstimated, revenueEstimated: row.revenueEstimated)
            }
            .min { $0.date < $1.date }
    }
}

enum TickerSymbol {
    private static let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-^=")

    /// Uppercases and validates user input. Returns nil for anything that is not ticker-shaped.
    static func normalize(_ raw: String) -> String? {
        let symbol = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (1...15).contains(symbol.count), symbol.allSatisfy({ allowed.contains($0) }) else { return nil }
        return symbol
    }
}
