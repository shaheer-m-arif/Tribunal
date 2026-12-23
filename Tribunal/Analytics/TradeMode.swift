import Foundation

/// Per-run trading mode (CLAUDE.md §5.1). Changes agent emphasis and which gates apply.
enum TradeMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case swing
    case preEarnings
    case momentum
    case oversoldBounce
    case longTerm

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .swing: "Swing"
        case .preEarnings: "Pre-earnings run-up"
        case .momentum: "Momentum continuation"
        case .oversoldBounce: "Oversold bounce"
        case .longTerm: "Long-term hold"
        }
    }

    static let surveyBrief = "All scenarios: the owner has not picked a strategy. Judge the stock as an opportunity in general, say which horizon your stance fits (days-to-weeks swing, pre-earnings run-up, momentum continuation, oversold bounce, long-term hold), and say where it does not fit."

    static let scenarioInstruction = """
    ALL-SCENARIOS RUN (mandatory): the owner has not picked a strategy, so rule on all five in "scenarios", exactly one entry each, using these mode names: swing, preEarnings, momentum, oversoldBounce, longTerm. Each entry is {"mode": "...", "verdict": "GO|GO_HALF|WAIT|NO_GO", "score": 0 to 100, "reason": "one line that cites snapshot facts", "levels": {"entry": ..., "stop": ..., "target": ...} or null}. Judge each on its own terms: swing = days to weeks; preEarnings = enter 10 to 14 days before the report and exit before it, so it only fits when the report is that far away; momentum = needs a gap of 5% or more on 2x relative volume or more; oversoldBounce = needs RSI under 30 and a drop of 8 to 15%; longTerm = valuation and business quality, technicals de-weighted. A scenario whose precondition is absent must be WAIT or NO_GO. A GO or GO_HALF must carry levels from the snapshot. The top-level verdict, tribunal_score, deciding_reason and levels must describe the single best scenario. If no scenario is viable, say so plainly in deciding_reason.
    """

    /// Plain description handed to every agent.
    var brief: String {
        switch self {
        case .swing:
            "Swing: spot equity, holding days to weeks. Technicals, levels and near-term catalysts matter most."
        case .preEarnings:
            "Pre-earnings run-up: enter 10 to 14 days before the report, exit BEFORE the report, never hold through it. Judge only the run-up, not the report outcome."
        case .momentum:
            "Momentum continuation: a gap of at least 5% on at least 2x relative volume. Judge whether the move continues, and whether volume confirms it."
        case .oversoldBounce:
            "Oversold bounce: a quality name down 8 to 15% with RSI below 30. Judge whether it is a dislocation or a broken thesis."
        case .longTerm:
            "Long-term hold: valuation and business quality are weighted most; technicals are de-weighted. Judge the multi-year case."
        }
    }

    /// Approximate holding window in calendar days, used by the earnings-in-window gate.
    var holdingDays: Int {
        switch self {
        case .swing: 21
        case .preEarnings: 14
        case .momentum: 10
        case .oversoldBounce: 10
        case .longTerm: 365
        }
    }
}

/// Analyst identity and plumbing shared by the orchestrator, validator and UI.
enum AgentID: String, Codable, CaseIterable, Sendable, Identifiable {
    case bull, bear, quant, auditor, macro, judge

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bull: "The Bull"
        case .bear: "The Bear"
        case .quant: "The Quant"
        case .auditor: "The Auditor"
        case .macro: "The Macro Hawk"
        case .judge: "The Judge"
        }
    }

    static var analysts: [AgentID] { [.bull, .bear, .quant, .auditor, .macro] }
    /// Quick mode: Quant + Bear + Judge only, no round 2 (CLAUDE.md §6).
    static var quickAnalysts: [AgentID] { [.quant, .bear] }

    /// Default model per CLAUDE.md §3.
    var defaultModel: String {
        switch self {
        case .bull, .bear, .auditor: "claude-sonnet-5-5"
        case .quant, .macro: "claude-haiku-5-5"
        case .judge: "claude-opus-5-5"
        }
    }
}
