import Foundation

enum Stance: String, Codable, CaseIterable, Sendable {
    case long = "LONG"
    case short = "SHORT"
    case avoid = "AVOID"

    /// LONG = +1, AVOID = 0, SHORT = -1 (DESIGN.md §4).
    var sign: Double {
        switch self {
        case .long: 1
        case .avoid: 0
        case .short: -1
        }
    }
}

/// A claim plus the sources behind it. `cites` hold fact IDs from the snapshot or URLs.
struct Claim: Codable, Sendable, Equatable {
    let text: String
    var cites: [String]
}

struct Catalyst: Codable, Sendable, Equatable {
    let event: String
    let date: String?
    let direction: String?

    private enum CodingKeys: String, CodingKey { case event, name, title, date, direction }

    /// Lenient: models sometimes label the field "name" or "title", or omit it. A missing label must not void the whole answer.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let label = (try? c.decode(String.self, forKey: .event)) ?? (try? c.decode(String.self, forKey: .name)) ?? (try? c.decode(String.self, forKey: .title)) ?? ""
        event = label
        date = try? c.decode(String.self, forKey: .date)
        direction = try? c.decode(String.self, forKey: .direction)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(event, forKey: .event)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(direction, forKey: .direction)
    }
}

struct ProposedLevels: Codable, Sendable, Equatable {
    var entry: Double?
    var invalidation: Double?
    var target: Double?
}

/// A validated analyst answer (DESIGN.md §3 schema; thesis bullets carry per-claim cites so rule 0.5 can be enforced).
struct AnalystOutput: Codable, Sendable, Equatable {
    let agent: String
    let stance: Stance
    let conviction: Int
    let headline: String
    var thesis: [Claim]
    var killShot: Claim?
    var catalysts: [Catalyst]
    var levels: ProposedLevels?
    /// "YES" or "NO", only when the run is an averaging-down fresh-buy test.
    let freshBuyAnswer: String?

    enum CodingKeys: String, CodingKey {
        case agent, stance, conviction, headline, thesis, catalysts, levels
        case killShot = "kill_shot"
        case freshBuyAnswer = "fresh_buy_answer"
    }
}

struct RebuttalOutput: Codable, Sendable, Equatable {
    let agent: String
    var rebuttal: [Claim]
    let changedMind: Bool?

    enum CodingKeys: String, CodingKey {
        case agent, rebuttal
        case changedMind = "changed_mind"
    }
}

struct JudgeLevels: Codable, Sendable, Equatable {
    var entry: Double?
    var stop: Double?
    var target: Double?
}

/// One scenario's ruling as the Judge wrote it, in an all-scenarios run.
struct ScenarioCall: Codable, Sendable, Equatable {
    let mode: TradeMode
    let verdict: Verdict
    let score: Int?
    let reason: String
    let levels: JudgeLevels?

    enum CodingKeys: String, CodingKey { case mode, verdict, score, reason, levels }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode(String.self, forKey: .mode)
        let key = raw.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "").lowercased()
        guard let mode = TradeMode.allCases.first(where: { $0.rawValue.lowercased() == key }) else {
            throw DecodingError.dataCorruptedError(forKey: .mode, in: c, debugDescription: "unknown scenario \(raw)")
        }
        self.mode = mode
        verdict = try c.decode(Verdict.self, forKey: .verdict)
        score = try? c.decodeIfPresent(Int.self, forKey: .score)
        reason = (try? c.decode(String.self, forKey: .reason)) ?? ""
        levels = try? c.decodeIfPresent(JudgeLevels.self, forKey: .levels)
    }
}

/// A scenario after the app's deterministic gates and score bands have been applied.
struct ScenarioResult: Codable, Sendable, Equatable, Identifiable {
    var id: String { mode.rawValue }
    let mode: TradeMode
    let judgeVerdict: Verdict
    let verdict: Verdict
    let score: Int?
    let reason: String
    let failedGates: [String]
    let plan: LevelPlan?
    let notes: [String]
    var viable: Bool { verdict == .go || verdict == .goHalf }
}

struct ArgumentRating: Codable, Sendable, Equatable {
    let agent: String
    let reason: String
}

struct Dissent: Codable, Sendable, Equatable {
    let agent: String
    let view: String
}

struct JudgeOutput: Codable, Sendable, Equatable {
    let verdict: Verdict
    let tribunalScore: Int
    let decidingReason: String
    var decidingReasonCites: [String]
    let bestArgued: ArgumentRating
    let worstArgued: ArgumentRating
    var levels: JudgeLevels?
    let whatChangesMyMind: [String]
    let dissent: Dissent
    let freshBuyAnswer: String?
    let positionAction: String?
    let positionReason: String?
    let scenarios: [ScenarioCall]?

    enum CodingKeys: String, CodingKey {
        case verdict, levels, dissent, scenarios
        case tribunalScore = "tribunal_score"
        case decidingReason = "deciding_reason"
        case decidingReasonCites = "deciding_reason_cites"
        case bestArgued = "best_argued"
        case worstArgued = "worst_argued"
        case whatChangesMyMind = "what_changes_my_mind"
        case freshBuyAnswer = "fresh_buy_answer"
        case positionAction = "position_action"
        case positionReason = "position_reason"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        verdict = try c.decode(Verdict.self, forKey: .verdict)
        tribunalScore = try c.decode(Int.self, forKey: .tribunalScore)
        decidingReason = try c.decode(String.self, forKey: .decidingReason)
        decidingReasonCites = c.value(.decidingReasonCites, [])
        bestArgued = try c.decode(ArgumentRating.self, forKey: .bestArgued)
        worstArgued = try c.decode(ArgumentRating.self, forKey: .worstArgued)
        levels = try c.decodeIfPresent(JudgeLevels.self, forKey: .levels)
        whatChangesMyMind = try c.decode([String].self, forKey: .whatChangesMyMind)
        dissent = try c.decode(Dissent.self, forKey: .dissent)
        freshBuyAnswer = try c.decodeIfPresent(String.self, forKey: .freshBuyAnswer)
        positionAction = try? c.decodeIfPresent(String.self, forKey: .positionAction)
        positionReason = try? c.decodeIfPresent(String.self, forKey: .positionReason)
        struct Lossy: Decodable { let call: ScenarioCall?; init(from d: Decoder) throws { call = try? ScenarioCall(from: d) } }
        let parsed = ((try? c.decodeIfPresent([Lossy].self, forKey: .scenarios)) ?? nil)?.compactMap(\.call) ?? []
        scenarios = parsed.isEmpty ? nil : parsed
    }
}

// MARK: - Run records (persisted)

struct AgentRecord: Codable, Sendable, Equatable, Identifiable {
    enum Status: String, Codable, Sendable { case ok, failed }

    var id: String { agent.rawValue }
    let agent: AgentID
    let model: String
    let status: Status
    let output: AnalystOutput?
    let failure: String?
    /// Uncited or unverifiable claims removed by the validator.
    let dropped: Int
    let retried: Bool
    let usage: ClaudeUsage
    let costUSD: Double
    let latencySeconds: Double
    let sources: [WebSource]
}

struct RebuttalRecord: Codable, Sendable, Equatable, Identifiable {
    var id: String { agent.rawValue }
    let agent: AgentID
    let output: RebuttalOutput?
    let failure: String?
    let dropped: Int
    let costUSD: Double
}

struct ScoreBreakdown: Codable, Sendable, Equatable {
    let judgeScore: Int?
    /// Stance balance, less agreement and citation penalties.
    let computedScore: Int?
    let finalScore: Int?
    let stanceBalanceBase: Int?
    let agreementPenalty: Int
    let citationPenalty: Int
    let unanimous: Bool
    /// Judge and computed score differ by more than 20 points.
    let diverges: Bool
}

struct RecheckNote: Codable, Sendable, Equatable {
    let priceAtSnapshot: Double
    let priceBeforeJudge: Double
    let rerunQuant: Bool
}

struct RunResult: Codable, Sendable, Equatable, Identifiable {
    enum Status: String, Codable, Sendable { case complete, partial, aborted }

    let id: UUID
    let symbol: String
    let mode: TradeMode
    let quick: Bool
    let averagingDown: Bool
    let startedAt: Date
    var finishedAt: Date?
    var snapshot: TickerSnapshot
    var analysts: [AgentRecord]
    var rebuttals: [RebuttalRecord]
    var judge: JudgeOutput?
    var judgeCostUSD: Double
    var gates: [GateResult]
    var sizing: Sizing?
    var finalPlan: LevelPlan?
    var verdict: Verdict?
    var enforcementNotes: [String]
    var score: ScoreBreakdown
    var status: Status
    var abortReason: String?
    var totalCostUSD: Double
    var usage: ClaudeUsage
    var validatorDrops: Int
    var overriddenGates: [String]
    var recheck: RecheckNote?
    var models: [String: String]
    var inputsHash: String
    /// Present only when the owner logged a holding for this ticker. Nil on every other run and on older stored runs.
    var positionReview: PositionReview? = nil
    /// Present on all-scenarios runs: a ruling for each of the five modes. Nil on older runs.
    var scenarios: [ScenarioResult]? = nil
}
