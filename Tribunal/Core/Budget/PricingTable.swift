import Foundation

/// Local rate table read from `pricing.json`, which the owner updates by hand (DESIGN.md §6).
struct PricingTable: Sendable, Equatable {
    struct Rate: Decodable, Sendable, Equatable {
        let input: Double
        let output: Double
        let cacheWrite5m: Double
        let cacheRead: Double

        enum CodingKeys: String, CodingKey {
            case input, output
            case cacheWrite5m = "cache_write_5m"
            case cacheRead = "cache_read"
        }
    }

    let models: [String: Rate]
    let webSearchPerThousand: Double
    let updated: String

    private struct File: Decodable {
        let updated: String
        let models: [String: Rate]
        let webSearchPerThousand: Double
        enum CodingKeys: String, CodingKey {
            case updated, models
            case webSearchPerThousand = "web_search_per_1000"
        }
    }

    enum PricingError: Error, LocalizedError, Equatable {
        case missingFile
        case unreadable
        case unknownModel(String)

        var errorDescription: String? {
            switch self {
            case .missingFile: "pricing.json is missing from the app bundle."
            case .unreadable: "pricing.json could not be read."
            case .unknownModel(let model): "No price for \(model) in pricing.json. Add it before running, so the budget can be enforced."
            }
        }
    }

    init(models: [String: Rate], webSearchPerThousand: Double, updated: String = "") {
        self.models = models
        self.webSearchPerThousand = webSearchPerThousand
        self.updated = updated
    }

    static func decode(_ data: Data) throws -> PricingTable {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { throw PricingError.unreadable }
        return PricingTable(models: file.models, webSearchPerThousand: file.webSearchPerThousand, updated: file.updated)
    }

    static func loadFromBundle(_ bundle: Bundle = .main) throws -> PricingTable {
        guard let url = bundle.url(forResource: "pricing", withExtension: "json"), let data = try? Data(contentsOf: url) else {
            throw PricingError.missingFile
        }
        return try decode(data)
    }

    func rate(for model: String) throws -> Rate {
        guard let rate = models[model] else { throw PricingError.unknownModel(model) }
        return rate
    }

    /// Dollar cost of one response's usage.
    func cost(model: String, usage: ClaudeUsage) throws -> Double {
        let rate = try rate(for: model)
        let perToken = 1.0 / 1_000_000
        return Double(usage.inputTokens) * rate.input * perToken
            + Double(usage.outputTokens) * rate.output * perToken
            + Double(usage.cacheWriteTokens) * rate.cacheWrite5m * perToken
            + Double(usage.cacheReadTokens) * rate.cacheRead * perToken
            + Double(usage.webSearches) * webSearchPerThousand / 1000
    }
}
