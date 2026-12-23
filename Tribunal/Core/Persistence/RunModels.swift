import Foundation
import SwiftData

/// One Tribunal run. The full result is stored as JSON; the scalar columns exist so History can sort and filter cheaply.
@Model
final class Run {
    @Attribute(.unique) var id: UUID
    var symbol: String
    var startedAt: Date
    var mode: String
    var quick: Bool
    var status: String
    var verdict: String?
    var finalScore: Int?
    var judgeScore: Int?
    var computedScore: Int?
    var priceAtRun: Double
    var costUSD: Double
    var inputTokens: Int
    var outputTokens: Int
    var latencySeconds: Double
    var inputsHash: String
    var validatorDrops: Int
    var modelsJSON: String
    var overriddenGates: String
    var errorMessage: String?
    @Attribute(.externalStorage) var resultData: Data?

    init(result: RunResult, latencySeconds: Double) {
        id = result.id
        symbol = result.symbol
        startedAt = result.startedAt
        mode = result.mode.rawValue
        quick = result.quick
        status = result.status.rawValue
        verdict = result.verdict?.rawValue
        finalScore = result.score.finalScore
        judgeScore = result.score.judgeScore
        computedScore = result.score.computedScore
        priceAtRun = result.snapshot.price
        costUSD = result.totalCostUSD
        inputTokens = result.usage.inputTokens + result.usage.cacheReadTokens + result.usage.cacheWriteTokens
        outputTokens = result.usage.outputTokens
        self.latencySeconds = latencySeconds
        inputsHash = result.inputsHash
        validatorDrops = result.validatorDrops
        modelsJSON = (try? String(data: JSONEncoder().encode(result.models), encoding: .utf8)) ?? "{}"
        overriddenGates = result.overriddenGates.joined(separator: ",")
        errorMessage = result.abortReason
        resultData = try? JSONEncoder.iso.encode(result)
    }

    var result: RunResult? {
        guard let resultData else { return nil }
        return try? JSONDecoder.iso.decode(RunResult.self, from: resultData)
    }
}

/// One row of the Claude cost ledger.
@Model
final class CostEntry {
    var date: Date
    var runID: UUID?
    var model: String
    var stage: String
    var inputTokens: Int
    var outputTokens: Int
    var cacheWriteTokens: Int
    var cacheReadTokens: Int
    var webSearches: Int
    var costUSD: Double

    init(record: CostRecord, runID: UUID?) {
        date = record.date
        self.runID = runID
        model = record.model
        stage = record.stage
        inputTokens = record.usage.inputTokens
        outputTokens = record.usage.outputTokens
        cacheWriteTokens = record.usage.cacheWriteTokens
        cacheReadTokens = record.usage.cacheReadTokens
        webSearches = record.usage.webSearches
        costUSD = record.costUSD
    }
}

extension JSONEncoder {
    static var iso: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
