import Foundation
import Testing
@testable import Tribunal

private func analyst(_ stance: Stance, _ conviction: Int, agent: String = "bull") -> AnalystOutput {
    AnalystOutput(agent: agent, stance: stance, conviction: conviction, headline: "h", thesis: [Claim(text: "t", cites: ["px.last"])],
                  killShot: nil, catalysts: [], levels: nil, freshBuyAnswer: nil)
}

@Suite struct ScoringTests {
    @Test func allLongMaxesStanceBalance() {
        #expect(Scoring.stanceBalanceBase([analyst(.long, 8), analyst(.long, 5)]) == 100)
    }

    @Test func avoidIsNeutral() {
        #expect(Scoring.stanceBalanceBase([analyst(.avoid, 7)]) == 50)
    }

    @Test func conflictingStancesWeighByConviction() {
        // (+9 - 3) / 12 = 0.5 -> base 75
        #expect(Scoring.stanceBalanceBase([analyst(.long, 9), analyst(.short, 3)]) == 75)
    }

    @Test func unanimousFullPanelIsPenalised() {
        let outputs = (0..<5).map { analyst(.long, 6, agent: "a\($0)") }
        let score = Scoring.breakdown(outputs: outputs, panelSize: 5, validatorDrops: 0, judgeScore: nil)
        #expect(score.unanimous)
        #expect(score.computedScore == 90)
    }

    @Test func quickPanelIsNeverUnanimous() {
        let score = Scoring.breakdown(outputs: [analyst(.long, 6), analyst(.long, 6)], panelSize: 2, validatorDrops: 0, judgeScore: nil)
        #expect(!score.unanimous)
    }

    @Test func citationDropsCostThreePointsEach() {
        let score = Scoring.breakdown(outputs: [analyst(.long, 6)], panelSize: 5, validatorDrops: 2, judgeScore: nil)
        #expect(score.citationPenalty == 6)
        #expect(score.computedScore == 94)
    }

    @Test func judgeScoreIsClampedAndFlagged() {
        let score = Scoring.breakdown(outputs: [analyst(.avoid, 5)], panelSize: 5, validatorDrops: 0, judgeScore: 95)
        #expect(score.computedScore == 50)
        #expect(score.finalScore == 70)
        #expect(score.diverges)
    }
}

@Suite struct EnforcerTests {
    @Test func failingGateForcesNoGo() {
        let gates = [GateResult(.rewardRisk, .fail, "R:R 1.2")]
        let outcome = VerdictEnforcer.enforce(judge: .go, finalScore: 90, gates: gates)
        #expect(outcome.verdict == .noGo)
    }

    @Test func scoreBandLowersTheJudge() {
        let outcome = VerdictEnforcer.enforce(judge: .go, finalScore: 60, gates: [])
        #expect(outcome.verdict == .wait)
    }

    @Test func judgeCanBeMoreCautiousThanTheBand() {
        #expect(VerdictEnforcer.enforce(judge: .noGo, finalScore: 90, gates: []).verdict == .noGo)
    }

    @Test func capGateLimitsToHalf() {
        let gates = [GateResult(.circuitBreaker, .flag, "3 losers", capsAtHalf: true)]
        #expect(VerdictEnforcer.enforce(judge: .go, finalScore: 90, gates: gates).verdict == .goHalf)
    }

    @Test func flagsDoNotBlock() {
        let gates = [GateResult(.employerPolicy, .flag, "Check policy")]
        #expect(VerdictEnforcer.enforce(judge: .go, finalScore: 80, gates: gates).verdict == .go)
    }
}

@Suite struct ValidatorTests {
    private let checker = CiteChecker(factIDs: ["px.last", "val.pe_fwd"], urls: ["https://example.com/a"])

    private func json(thesis: String, extra: String = "") -> String {
        """
        ```json
        {"agent":"bear","stance":"SHORT","conviction":7,"headline":"Stretched and slowing",
         "thesis":\(thesis),
         "kill_shot":{"text":"Strong buyback","cites":["px.last"]},
         "catalysts":[],"levels":{"entry":null,"invalidation":null,"target":null}\(extra)}
        ```
        """
    }

    private let good = #"[{"text":"a","cites":["px.last"]},{"text":"b","cites":["val.pe_fwd","https://example.com/a"]},{"text":"c","cites":["px.last"]}]"#

    @Test func validOutputPasses() throws {
        let result = try AgentValidator.analyst(json(thesis: good), agent: .bear, checker: checker)
        #expect(result.output.thesis.count == 3)
        #expect(result.dropped == 0)
    }

    @Test func uncitedClaimsAreDropped() throws {
        let thesis = #"[{"text":"a","cites":["px.last"]},{"text":"b","cites":["made.up"]},{"text":"c","cites":[]},{"text":"d","cites":["px.last"]}]"#
        let result = try AgentValidator.analyst(json(thesis: thesis), agent: .bear, checker: checker)
        #expect(result.output.thesis.count == 2)
        #expect(result.dropped == 2)
    }

    @Test func allUncitedFails() {
        let thesis = #"[{"text":"a","cites":["x"]},{"text":"b","cites":["y"]},{"text":"c","cites":["z"]}]"#
        #expect(throws: ValidationFailure.self) { try AgentValidator.analyst(json(thesis: thesis), agent: .bear, checker: checker) }
    }

    @Test func badConvictionFails() {
        let text = json(thesis: good).replacingOccurrences(of: "\"conviction\":7", with: "\"conviction\":11")
        #expect(throws: ValidationFailure.self) { try AgentValidator.analyst(text, agent: .bear, checker: checker) }
    }

    @Test func wrongAgentFails() {
        #expect(throws: ValidationFailure.self) { try AgentValidator.analyst(json(thesis: good), agent: .bull, checker: checker) }
    }

    @Test func nonQuantLevelsAreCleared() throws {
        let text = json(thesis: good).replacingOccurrences(of: "\"entry\":null", with: "\"entry\":100")
        let result = try AgentValidator.analyst(text, agent: .bear, checker: checker)
        #expect(result.output.levels == nil)
    }

    @Test func noJSONFails() {
        #expect(throws: ValidationFailure.self) { try AgentValidator.analyst("I think it is bad.", agent: .bear, checker: checker) }
    }

    @Test func extractsFirstBalancedObject() {
        let data = JSONExtract.object(from: #"noise {"a":"}{","b":{"c":1}} trailing {"x":1}"#)
        #expect(data.flatMap { String(data: $0, encoding: .utf8) } == #"{"a":"}{","b":{"c":1}}"#)
    }
}

@Suite struct SizingTests {
    @Test func positionCapLimitsShares() throws {
        var account = AccountContext()
        account.accountValue = 100_000
        let plan = LevelPlan(entry: 100, stop: 95, target: 115, source: "test")
        let sizing = try #require(Sizing.compute(account: account, gates: GateSettings(), plan: plan))
        // Risk would allow 400 shares; the 15% cap allows 150.
        #expect(sizing.shares == 150)
        #expect(sizing.limitedBy == "position cap")
        #expect(sizing.positionValue == 15_000)
    }

    @Test func riskLimitsSharesWhenStopIsWide() throws {
        var account = AccountContext()
        account.accountValue = 100_000
        let plan = LevelPlan(entry: 100, stop: 80, target: 150, source: "test")
        let sizing = try #require(Sizing.compute(account: account, gates: GateSettings(), plan: plan))
        #expect(sizing.shares == 100)
        #expect(sizing.limitedBy == "risk")
    }

    @Test func cashBufferLimitsShares() throws {
        var account = AccountContext()
        account.accountValue = 100_000
        account.cash = 30_000 // minus 25% buffer = 5,000 spendable
        let plan = LevelPlan(entry: 100, stop: 95, target: 115, source: "test")
        let sizing = try #require(Sizing.compute(account: account, gates: GateSettings(), plan: plan))
        #expect(sizing.shares == 50)
        #expect(sizing.limitedBy == "cash buffer")
    }

    @Test func noAccountMeansNoSizing() {
        let plan = LevelPlan(entry: 100, stop: 95, target: 115, source: "test")
        #expect(Sizing.compute(account: AccountContext(), gates: GateSettings(), plan: plan) == nil)
    }

    @Test func rewardToRisk() {
        #expect(LevelPlan(entry: 100, stop: 95, target: 110, source: "t").rewardToRisk == 2)
    }
}

@Suite struct PricingTests {
    @Test func opusCostIncludesCacheAndSearch() throws {
        let table = PricingTable(models: ["m": .init(input: 4, output: 20, cacheWrite5m: 5, cacheRead: 0.2)], webSearchPerThousand: 10)
        var usage = ClaudeUsage()
        usage.inputTokens = 1_000_000
        usage.outputTokens = 100_000
        usage.cacheReadTokens = 1_000_000
        usage.webSearches = 2
        // 4 + 2 + 0.2 + 0.02 search = 6.22
        #expect(abs(try table.cost(model: "m", usage: usage) - 6.22) < 0.0001)
    }

    @Test func unknownModelThrows() {
        let table = PricingTable(models: [:], webSearchPerThousand: 10)
        #expect(throws: PricingTable.PricingError.self) { try table.cost(model: "nope", usage: ClaudeUsage()) }
    }
}

@Suite struct RewardRiskGateTests {
    private func gate(_ plan: LevelPlan, proposes: Bool) -> GateResult {
        GateEngine.rewardRiskResult(plan: plan, rr: plan.rewardToRisk ?? 0, minimum: 2, proposesTrade: proposes)
    }

    @Test func mechanicalPlanThatNobodyProposedOnlyFlags() {
        #expect(gate(LevelPlan(entry: 100, stop: 95, target: 103, source: "deterministic"), proposes: false).outcome == .flag)
    }

    @Test func mechanicalPlanFailsOnceAGoIsProposed() {
        #expect(gate(LevelPlan(entry: 100, stop: 95, target: 103, source: "deterministic"), proposes: true).outcome == .fail)
    }

    @Test func panelBackedLevelsAlwaysFailBelowMinimum() {
        #expect(gate(LevelPlan(entry: 100, stop: 95, target: 103, source: "quant"), proposes: false).outcome == .fail)
    }

    @Test func goodRewardRiskPasses() {
        #expect(gate(LevelPlan(entry: 100, stop: 95, target: 112, source: "judge"), proposes: true).outcome == .pass)
    }
}

@Suite struct ScenarioDecodingTests {
    private func json(_ scenarios: String) -> Data {
        Data("""
        {"verdict":"WAIT","tribunal_score":55,"deciding_reason":"x","best_argued":{"agent":"bear","reason":"r"},
         "worst_argued":{"agent":"bull","reason":"r"},"what_changes_my_mind":["a","b"],
         "dissent":{"agent":"bull","view":"v"},"scenarios":\(scenarios)}
        """.utf8)
    }

    @Test func decodesFiveScenariosAndToleratesNameStyles() throws {
        let out = try JSONDecoder().decode(JudgeOutput.self, from: json("""
        [{"mode":"swing","verdict":"WAIT","score":50,"reason":"r"},
         {"mode":"pre_earnings","verdict":"NO_GO","score":20,"reason":"r"},
         {"mode":"Momentum","verdict":"NO_GO","reason":"r"},
         {"mode":"oversold bounce","verdict":"WAIT","score":45,"reason":"r","levels":{"entry":10,"stop":9,"target":13}},
         {"mode":"long-term","verdict":"GO_HALF","score":70,"reason":"r"}]
        """))
        #expect(out.scenarios?.count == 5)
        #expect(Set(out.scenarios?.map(\.mode) ?? []) == Set(TradeMode.allCases))
        #expect(out.scenarios?.first { $0.mode == .oversoldBounce }?.levels?.target == 13)
    }

    @Test func missingOrBrokenScenariosDoNotBreakTheJudgeOutput() throws {
        let out = try JSONDecoder().decode(JudgeOutput.self, from: json(#"[{"mode":"nonsense","verdict":"GO"}]"#))
        #expect(out.scenarios == nil)
        #expect(out.verdict == .wait)
    }
}
