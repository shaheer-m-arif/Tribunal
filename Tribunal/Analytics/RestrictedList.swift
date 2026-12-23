import Foundation

/// The owner's personal trading restrictions, for the employer-policy banner. Read from
/// `Resources/employer_policy.json`, which is gitignored. See `Config/employer_policy.example.json`.
struct RestrictedList: Codable, Sendable, Equatable {
    var message: String = ""
    var tickers: [String] = []
    var sectors: [String] = []
    var industryKeywords: [String] = []

    var isEmpty: Bool { tickers.isEmpty && sectors.isEmpty && industryKeywords.isEmpty }

    func matches(symbol: String, sector: String?, industry: String?) -> Bool {
        if tickers.contains(where: { $0.caseInsensitiveCompare(symbol) == .orderedSame }) { return true }
        if let sector, sectors.contains(where: { $0.caseInsensitiveCompare(sector) == .orderedSame }) { return true }
        let industry = industry?.lowercased() ?? ""
        return industryKeywords.contains { !$0.isEmpty && industry.contains($0.lowercased()) }
    }

    static func loadFromBundle() -> RestrictedList {
        guard let url = Bundle.main.url(forResource: "employer_policy", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(RestrictedList.self, from: data) else { return RestrictedList() }
        return list
    }
}
