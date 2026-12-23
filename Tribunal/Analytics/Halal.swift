import Foundation

/// One Zoya compliance report (AAOIFI). Screen fields are only present on the advanced plan.
struct HalalReport: Codable, Sendable, Equatable {
    enum Status: String, Codable, Sendable {
        case compliant = "COMPLIANT"
        case nonCompliant = "NON_COMPLIANT"
        case questionable = "QUESTIONABLE"
        case unrated = "UNRATED"

        var label: String {
            switch self {
            case .compliant: "Compliant"
            case .nonCompliant: "Not compliant"
            case .questionable: "Questionable"
            case .unrated: "Unrated"
            }
        }
    }

    var status: Status
    var name: String?
    var reportDate: String?
    var purificationRatio: Double?
    var businessScreen: Status?
    var financialScreen: Status?
    /// Revenue shares, 0 to 100.
    var nonCompliantRevenue: Double?
    var questionableRevenue: Double?
    /// Ratios of market cap, as fractions (0.04 is 4%).
    var debtToMarketCap: Double?
    var securitiesToMarketCap: Double?
}

/// What happened when the app asked Zoya about a ticker. "No answer" is never treated as "compliant".
enum HalalLookup: Codable, Sendable, Equatable {
    case notConfigured
    /// A sandbox key returns randomized data, which must not be shown as compliance information.
    case sandbox
    case notFound
    case failed(String)
    case report(HalalReport)

    var report: HalalReport? {
        if case .report(let report) = self { return report }
        return nil
    }

    static let attributionText = "Data provided by Zoya"
    static let attributionURL = "https://zoya.finance/api"

    /// Citable facts for the snapshot. Empty unless there is a real report.
    func facts(asOf: Date) -> [Fact] {
        guard let report else { return [] }
        var f = FactBuilder()
        f.text("halal.status", "Zoya Shariah status (AAOIFI)", report.status.label, asOf: asOf)
        f.text("halal.report_date", "Zoya report date", report.reportDate.map { String($0.prefix(10)) }, asOf: asOf)
        f.text("halal.business_screen", "Business screen", report.businessScreen?.label, asOf: asOf)
        f.text("halal.financial_screen", "Financial screen", report.financialScreen?.label, asOf: asOf)
        f.number("halal.noncompliant_rev_pct", "Non-compliant revenue", report.nonCompliantRevenue, unit: "%", asOf: asOf)
        f.number("halal.questionable_rev_pct", "Questionable revenue", report.questionableRevenue, unit: "%", asOf: asOf)
        f.number("halal.debt_to_mcap_pct", "Debt / market cap", report.debtToMarketCap.map { $0 * 100 }, unit: "%", asOf: asOf)
        f.number("halal.securities_to_mcap_pct", "Interest-bearing securities / market cap", report.securitiesToMarketCap.map { $0 * 100 }, unit: "%", asOf: asOf)
        return f.facts
    }
}
