import Foundation

/// A fact the agents can cite by ID. `asOf` is when its source block was fetched.
struct Fact: Codable, Sendable, Equatable {
    enum Value: Codable, Sendable, Equatable {
        case number(Double)
        case text(String)
        case flag(Bool)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let flag = try? container.decode(Bool.self) { self = .flag(flag); return }
            if let number = try? container.decode(Double.self) { self = .number(number); return }
            self = .text(try container.decode(String.self))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let value): try container.encode(value)
            case .text(let value): try container.encode(value)
            case .flag(let value): try container.encode(value)
            }
        }
    }

    let id: String
    let label: String
    let value: Value
    let unit: String?
    let asOf: Date

    var number: Double? {
        if case .number(let value) = value { return value }
        return nil
    }
}

/// Accumulates facts, dropping missing or non-finite numbers instead of inventing values.
struct FactBuilder {
    private(set) var facts: [Fact] = []

    mutating func append(_ fact: Fact) { facts.append(fact) }

    mutating func number(_ id: String, _ label: String, _ value: Double?, unit: String? = nil, asOf: Date) {
        guard let value, value.isFinite else { return }
        facts.append(Fact(id: id, label: label, value: .number(value), unit: unit, asOf: asOf))
    }

    mutating func text(_ id: String, _ label: String, _ value: String?, asOf: Date) {
        guard let value, !value.isEmpty else { return }
        facts.append(Fact(id: id, label: label, value: .text(value), unit: nil, asOf: asOf))
    }

    mutating func flag(_ id: String, _ label: String, _ value: Bool, asOf: Date) {
        facts.append(Fact(id: id, label: label, value: .flag(value), unit: nil, asOf: asOf))
    }
}

/// Valuation and quality facts from FMP statements and ratios. Pure: given the rows, returns numbers.
enum FundamentalsAnalytics {
    struct TTM: Sendable, Equatable {
        let revenue: Double?
        let priorRevenue: Double?
        let grossProfit: Double?
        let operatingIncome: Double?
        let netIncome: Double?
        let ebitda: Double?
        let interestExpense: Double?
        let interestIncome: Double?
        let epsDiluted: Double?
        let freeCashFlow: Double?
        let operatingCashFlow: Double?
    }

    /// Sums the latest four quarters (rows are newest first). A field is nil unless all four quarters reported it.
    static func ttm(incomeQuarterly: [FMPIncomeRow], cashQuarterly: [FMPCashFlowRow]) -> TTM {
        func sum<T>(_ rows: [T], _ key: KeyPath<T, Double?>, offset: Int = 0) -> Double? {
            guard rows.count >= offset + 4 else { return nil }
            let slice = rows[offset..<(offset + 4)].compactMap { $0[keyPath: key] }
            return slice.count == 4 ? slice.reduce(0, +) : nil
        }
        return TTM(
            revenue: sum(incomeQuarterly, \.revenue),
            priorRevenue: sum(incomeQuarterly, \.revenue, offset: 4),
            grossProfit: sum(incomeQuarterly, \.grossProfit),
            operatingIncome: sum(incomeQuarterly, \.operatingIncome),
            netIncome: sum(incomeQuarterly, \.netIncome),
            ebitda: sum(incomeQuarterly, \.ebitda),
            interestExpense: sum(incomeQuarterly, \.interestExpense),
            interestIncome: sum(incomeQuarterly, \.interestIncome),
            epsDiluted: sum(incomeQuarterly, \.epsDiluted),
            freeCashFlow: sum(cashQuarterly, \.freeCashFlow),
            operatingCashFlow: sum(cashQuarterly, \.operatingCashFlow)
        )
    }

    /// Change in a margin, in percentage points, from the oldest to the newest annual row (rows newest first).
    static func marginTrend(_ rows: [FMPIncomeRow], numerator: KeyPath<FMPIncomeRow, Double?>) -> Double? {
        let margins: [Double] = rows.compactMap { row in
            guard let n = row[keyPath: numerator], let revenue = row.revenue, revenue > 0 else { return nil }
            return n / revenue * 100
        }
        guard margins.count >= 3, let newest = margins.first, let oldest = margins.last else { return nil }
        return newest - oldest
    }

    static func cagr(newest: Double?, oldest: Double?, years: Int) -> Double? {
        guard let newest, let oldest, newest > 0, oldest > 0, years > 0 else { return nil }
        return (pow(newest / oldest, 1 / Double(years)) - 1) * 100
    }

    /// First estimate dated after `now` (the next unreported fiscal year).
    static func nextFiscalYearEstimate(_ estimates: [FMPEstimate], now: Date) -> FMPEstimate? {
        estimates
            .compactMap { estimate -> (Date, FMPEstimate)? in
                guard let date = ExchangeTime.parse(estimate.date), date > now else { return nil }
                return (date, estimate)
            }
            .min { $0.0 < $1.0 }?.1
    }
}
