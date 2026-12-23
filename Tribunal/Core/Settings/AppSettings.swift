import Foundation
import Observation

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to `fallback` when the key is missing, so new settings never break old stored data.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

struct Position: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    var symbol: String
    /// Percent of account value.
    var weightPercent: Double
    /// Exposure cluster: "ai_semis", "gold", "energy", or empty.
    var cluster: String
}

/// Optional account context (CLAUDE.md §5.2). Inputs only; never pulled from a broker. Nil means "not provided".
struct AccountContext: Codable, Sendable, Equatable {
    var accountValue: Double?
    var cash: Double?
    var dailyPnLPercent: Double?
    var weeklyPnLPercent: Double?
    var consecutiveLosers: Int?
    var positions: [Position] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountValue = c.value(.accountValue, nil)
        cash = c.value(.cash, nil)
        dailyPnLPercent = c.value(.dailyPnLPercent, nil)
        weeklyPnLPercent = c.value(.weeklyPnLPercent, nil)
        consecutiveLosers = c.value(.consecutiveLosers, nil)
        positions = c.value(.positions, [])
    }
}

/// Gate thresholds (CLAUDE.md §5.3 defaults) and per-gate overrides. A disabled gate is skipped and the skip is logged on the run.
struct GateSettings: Codable, Sendable, Equatable {
    var dailyLossLimitPercent = 3.0
    var weeklyLossLimitPercent = 6.0
    var maxConsecutiveLosers = 3
    var minRewardToRisk = 2.0
    var riskPerTradePercent = 2.0
    var maxPositionPercent = 15.0
    var cashBufferPercent = 25.0
    var concentrationLimitPercent = 30.0
    var minAverageDollarVolume = 5_000_000.0
    var shariahIsHardGate = false
    /// Gate IDs the user has turned off.
    var disabled: Set<String> = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dailyLossLimitPercent = c.value(.dailyLossLimitPercent, 3.0)
        weeklyLossLimitPercent = c.value(.weeklyLossLimitPercent, 6.0)
        maxConsecutiveLosers = c.value(.maxConsecutiveLosers, 3)
        minRewardToRisk = c.value(.minRewardToRisk, 2.0)
        riskPerTradePercent = c.value(.riskPerTradePercent, 2.0)
        maxPositionPercent = c.value(.maxPositionPercent, 15.0)
        cashBufferPercent = c.value(.cashBufferPercent, 25.0)
        concentrationLimitPercent = c.value(.concentrationLimitPercent, 30.0)
        minAverageDollarVolume = c.value(.minAverageDollarVolume, 5_000_000.0)
        shariahIsHardGate = c.value(.shariahIsHardGate, false)
        disabled = c.value(.disabled, [])
    }
}

struct BudgetSettings: Codable, Sendable, Equatable {
    /// Soft budget per run: past this, optional stages are skipped.
    var perRunUSD = 0.75
    /// Hard abort per run.
    var hardAbortUSD = 1.50
    var dailyCapUSD = 10.0
    /// Emergency kill switch: no Claude calls at all while on.
    var killSwitch = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        perRunUSD = c.value(.perRunUSD, 0.75)
        hardAbortUSD = c.value(.hardAbortUSD, 1.50)
        dailyCapUSD = c.value(.dailyCapUSD, 10.0)
        killSwitch = c.value(.killSwitch, false)
    }
}

struct SettingsData: Codable, Sendable, Equatable {
    var defaultMode: TradeMode = .swing
    var roundTwoEnabled = true
    var quickMode = false
    var budget = BudgetSettings()
    var gates = GateSettings()
    var account = AccountContext()
    /// AgentID.rawValue -> model ID.
    var models: [String: String] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultMode = c.value(.defaultMode, .swing)
        roundTwoEnabled = c.value(.roundTwoEnabled, true)
        quickMode = c.value(.quickMode, false)
        budget = c.value(.budget, BudgetSettings())
        gates = c.value(.gates, GateSettings())
        account = c.value(.account, AccountContext())
        models = c.value(.models, [:])
    }

    func model(for agent: AgentID) -> String {
        let chosen = models[agent.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return chosen.isEmpty ? agent.defaultModel : chosen
    }
}

/// Non-secret settings, persisted as one JSON blob in UserDefaults. API keys never go here (CLAUDE.md §0.2).
@MainActor
@Observable
final class AppSettings {
    private static let key = "tribunal.settings.v1"
    private let defaults: UserDefaults

    var data: SettingsData {
        didSet { persist() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.data(forKey: Self.key), let decoded = try? JSONDecoder().decode(SettingsData.self, from: stored) {
            data = decoded
        } else {
            data = SettingsData()
        }
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(data) {
            defaults.set(encoded, forKey: Self.key)
        }
    }
}
