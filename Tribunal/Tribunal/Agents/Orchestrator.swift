import Foundation

struct RunConfig: Sendable {
    let runID: UUID
    let symbol: String
    let mode: TradeMode
    let quick: Bool
    let averagingDown: Bool
    let settings: SettingsData
    let restricted: RestrictedList
    /// Optional holding logged by the owner. When nil the run is exactly the normal flow.
    var holding: HoldingInput? = nil
    /// Rule on every scenario at once instead of one chosen mode.
    var survey = false
    var algorithms: [AlgorithmSource] = []
}

/// Progress events for the run screen.
enum RunEvent: Sendable {
    case phase(String)
    case snapshot(TickerSnapshot)
    case preGates([GateResult], Sizing?)
    case agentStarted(AgentID)
    case agentFinished(AgentRecord)
    case rebuttalStarted(AgentID)
    case rebuttalFinished(RebuttalRecord)
    case recheck(RecheckNote)
    case judgeStarted
    case judgeFinished(JudgeOutput)
    case cost(Double)
    case ledger(CostRecord)
    case warning(String)
}

/// Runs one Tribunal: live snapshot, parallel analysts, optional cross-examination, pre-verdict re-check, Judge, enforcement.
struct TribunalOrchestrator: Sendable {
    let fmp: FMPClient
    let claude: ClaudeClient
    let pricing: PricingTable
    let prompts: PromptLibrary
    let zoya: ZoyaClient

    static let analystMaxTokens = 4000
    static let rebuttalMaxTokens = 1200
    static let judgeMaxTokens = 3000
    static let searchesPerAnalyst = 3

    // MARK: - Run

    func run(
        config: RunConfig,
        spentToday: Double,
        onCost: @escaping @Sendable (CostRecord) -> Void,
        onEvent: @escaping @Sendable (RunEvent) -> Void
    ) async throws -> RunResult {
        let id = config.runID
        let started = Date()
        let tracker = BudgetTracker(settings: config.settings.budget, pricing: pricing, spentToday: spentToday) { record in
            onCost(record)
            onEvent(.cost(record.costUSD))
        }
        try await tracker.checkCanStart()

        onEvent(.phase("Fetching live data"))
        var inputs = try await SnapshotLoader.load(symbol: config.symbol, fmp: fmp, zoya: zoya)
        var snapshot = await SnapshotAssembler.assemble(inputs, algorithms: config.algorithms, mode: config.mode)
        onEvent(.snapshot(snapshot))

        var state = RunState(config: config, id: id, started: started, snapshot: snapshot)
        state.inputsHash = SnapshotPayload.hash(SnapshotPayload.json(snapshot))
        let preGates = GateEngine.evaluate(gateInput(snapshot, config, plan: snapshot.plan))
        state.gates = preGates
        state.finalPlan = snapshot.plan
        state.sizing = snapshot.plan.flatMap { Sizing.compute(account: config.settings.account, gates: config.settings.gates, plan: $0) }
        onEvent(.preGates(preGates, state.sizing))

        do {
            // 1. Analysts in parallel.
            let panel = config.quick ? AgentID.quickAnalysts : AgentID.analysts
            onEvent(.phase(config.quick ? "Quick panel: Quant and Bear" : "Analysts at work"))
            var context = AnalysisContext(snapshot: snapshot, config: config, prompts: prompts)
            state.analysts = try await runAnalysts(panel, context: context, tracker: tracker, onEvent: onEvent)
            guard state.analysts.contains(where: { $0.status == .ok }) else {
                throw RunAbort.reason("No analyst produced a valid answer. " + state.analysts.compactMap(\.failure).joined(separator: " | "))
            }

            // 2. Cross-examination.
            let survivors = state.analysts.filter { $0.status == .ok }
            if !config.quick, config.settings.roundTwoEnabled, survivors.count >= 2 {
                let estimate = try await roundTwoEstimate(survivors, context: context, tracker: tracker)
                if await tracker.fitsSoftBudget(additional: estimate) {
                    onEvent(.phase("Cross-examination"))
                    state.rebuttals = await runRebuttals(survivors, context: context, tracker: tracker, onEvent: onEvent)
                } else {
                    onEvent(.warning("Round 2 skipped: it would exceed the per-run budget."))
                }
            }

            // 3. Pre-verdict re-check: the Judge must never rule on prices that are no longer true.
            onEvent(.phase("Re-checking the live price"))
            let fresh: Stamped<FMPQuote>
            do {
                fresh = try await fmp.quote(config.symbol)
            } catch {
                throw RunAbort.reason("Could not re-check the live price before the verdict. " + error.bannerMessage)
            }
            let move = abs(fresh.value.price - snapshot.price)
            let threshold = min(snapshot.atr ?? .infinity, snapshot.price * 0.02)
            if move > threshold {
                inputs = inputs.replacingQuote(fresh, now: Date())
                let rebuilt = await SnapshotAssembler.assemble(inputs, algorithms: config.algorithms, mode: config.mode)
                var rerun = false
                if panel.contains(.quant) {
                    onEvent(.phase("Price moved: re-running the Quant"))
                    context = AnalysisContext(snapshot: rebuilt, config: config, prompts: prompts)
                    onEvent(.agentStarted(.quant))
                    let record = try await runAnalyst(.quant, context: context, tracker: tracker)
                    onEvent(.agentFinished(record))
                    if let index = state.analysts.firstIndex(where: { $0.agent == .quant }) { state.analysts[index] = record }
                    rerun = true
                } else {
                    context = AnalysisContext(snapshot: rebuilt, config: config, prompts: prompts)
                }
                state.recheck = RecheckNote(priceAtSnapshot: snapshot.price, priceBeforeJudge: fresh.value.price, rerunQuant: rerun)
                onEvent(.recheck(state.recheck!))
                snapshot = rebuilt
                state.snapshot = rebuilt
                state.inputsHash = SnapshotPayload.hash(SnapshotPayload.json(rebuilt))
            }

            // 4. Levels, gates and the stance balance the Judge sees.
            let quantRecord = state.analysts.first { $0.agent == .quant && $0.status == .ok }
            let quantPlan = LevelValidator.validate(
                entry: quantRecord?.output?.levels?.entry, stop: quantRecord?.output?.levels?.invalidation,
                target: quantRecord?.output?.levels?.target, snapshot: snapshot, source: "quant"
            )
            let plan = quantPlan ?? snapshot.plan
            state.finalPlan = plan
            let judgeGates = GateEngine.evaluate(gateInput(snapshot, config, plan: plan))
            state.gates = judgeGates
            onEvent(.preGates(judgeGates, plan.flatMap { Sizing.compute(account: config.settings.account, gates: config.settings.gates, plan: $0) }))

            // 5. The Judge.
            onEvent(.phase("The Judge deliberates"))
            onEvent(.judgeStarted)
            let drops = state.analysts.reduce(0) { $0 + $1.dropped } + state.rebuttals.reduce(0) { $0 + $1.dropped }
            let outputs = state.analysts.compactMap(\.output)
            let interim = Scoring.breakdown(outputs: outputs, panelSize: panel.count, validatorDrops: drops, judgeScore: nil)
            let judge = try await runJudge(state: state, plan: plan, gates: judgeGates, interim: interim, snapshot: snapshot, config: config, tracker: tracker)
            state.judgeCostUSD = judge.cost
            guard let judgeOutput = judge.output else {
                throw RunAbort.reason("The Judge did not return a valid verdict. " + (judge.failure ?? ""))
            }
            onEvent(.judgeFinished(judgeOutput))
            state.judge = judgeOutput

            // 6. Deterministic finish.
            let judgePlan = LevelValidator.validate(
                entry: judgeOutput.levels?.entry, stop: judgeOutput.levels?.stop, target: judgeOutput.levels?.target,
                snapshot: snapshot, source: "judge"
            )
            let finalPlan = judgePlan ?? plan
            state.finalPlan = finalPlan
            let judgeProposes = judgeOutput.verdict == .go || judgeOutput.verdict == .goHalf
            var finalGates = GateEngine.evaluate(gateInput(snapshot, config, plan: finalPlan, proposesTrade: judgeProposes))
            if config.averagingDown, !config.settings.gates.disabled.contains(GateID.freshBuy.rawValue),
               let index = finalGates.firstIndex(where: { $0.gate == .freshBuy }) {
                let bear = state.analysts.first { $0.agent == .bear }?.output?.freshBuyAnswer
                finalGates[index] = GateEngine.freshBuyFinal(bearAnswer: bear, judgeAnswer: judgeOutput.freshBuyAnswer)
            }
            state.gates = finalGates
            state.sizing = finalPlan.flatMap { Sizing.compute(account: config.settings.account, gates: config.settings.gates, plan: $0) }

            let totalDrops = drops + (judge.dropped)
            state.score = Scoring.breakdown(outputs: outputs, panelSize: panel.count, validatorDrops: totalDrops, judgeScore: judgeOutput.tribunalScore)
            state.validatorDrops = totalDrops
            let outcome = VerdictEnforcer.enforce(judge: judgeOutput.verdict, finalScore: state.score.finalScore, gates: finalGates)
            state.verdict = outcome.verdict
            state.notes = outcome.notes
            if config.survey {
                let bearAnswer = state.analysts.first { $0.agent == .bear }?.output?.freshBuyAnswer
                let results = scenarioResults(
                    snapshot: snapshot, config: config, judge: judgeOutput, quantPlan: quantPlan,
                    outputs: outputs, panelSize: panel.count, drops: totalDrops, bearFreshAnswer: bearAnswer
                )
                state.scenarios = results
                if let best = results.max(by: { ($0.verdict.rank, $0.score ?? 0) < ($1.verdict.rank, $1.score ?? 0) }) {
                    state.resultMode = best.mode
                    state.verdict = best.verdict
                    state.notes = best.notes
                    state.finalPlan = best.plan
                    state.sizing = best.plan.flatMap { Sizing.compute(account: config.settings.account, gates: config.settings.gates, plan: $0) }
                    state.score = Scoring.breakdown(outputs: outputs, panelSize: panel.count, validatorDrops: totalDrops, judgeScore: best.score ?? judgeOutput.tribunalScore)
                    state.gates = scenarioGates(snapshot: snapshot, config: config, mode: best.mode, plan: best.plan, proposes: best.judgeVerdict == .go || best.judgeVerdict == .goHalf, judge: judgeOutput, bearFreshAnswer: bearAnswer)
                }
            }
            if let holding = config.holding,
               let math = PositionMath.compute(holding, price: snapshot.price, accountValue: config.settings.account.accountValue) {
                let judgeAction = PositionAction.parse(judgeOutput.positionAction)
                let decided = PositionEnforcer.enforce(
                    judgeAction: judgeAction, verdict: state.verdict, math: math, maxPositionPercent: config.settings.gates.maxPositionPercent
                )
                state.positionReview = PositionReview(
                    holding: holding, math: math, judgeAction: judgeAction, action: decided.action,
                    reason: judgeOutput.positionReason ?? judgeOutput.decidingReason, notes: decided.notes
                )
            }
            state.status = .complete
        } catch let abort as RunAbort {
            state.abort(abort.message, hasAnalysts: state.analysts.contains { $0.status == .ok })
        } catch let error as BudgetError {
            state.abort(error.bannerMessage, hasAnalysts: state.analysts.contains { $0.status == .ok })
        } catch let error as ClaudeError {
            state.abort(error.bannerMessage, hasAnalysts: state.analysts.contains { $0.status == .ok })
        } catch is CancellationError {
            state.abort("Run cancelled.", hasAnalysts: state.analysts.contains { $0.status == .ok })
        }

        if state.status != .complete {
            let outputs = state.analysts.compactMap(\.output)
            let panelSize = config.quick ? AgentID.quickAnalysts.count : AgentID.analysts.count
            state.score = Scoring.breakdown(outputs: outputs, panelSize: panelSize, validatorDrops: state.analysts.reduce(0) { $0 + $1.dropped }, judgeScore: nil)
        }
        return await state.finish(tracker: tracker, config: config, pricing: pricing)
    }

    // MARK: - Context

    struct AnalysisContext: Sendable {
        let snapshot: TickerSnapshot
        let config: RunConfig
        let sharedBlock: String
        let prompts: PromptLibrary

        init(snapshot: TickerSnapshot, config: RunConfig, prompts: PromptLibrary) {
            self.snapshot = snapshot
            self.config = config
            self.prompts = prompts
            var position = "No existing position."
            if config.averagingDown {
                position = "The owner ALREADY HOLDS this stock and is considering averaging down. Judge it as if buying fresh today."
            } else if let held = config.settings.account.positions.first(where: { $0.symbol.uppercased() == snapshot.symbol }) {
                position = "The owner already holds about \(Fmt.price(held.weightPercent))% of their account in this stock."
            }
            sharedBlock = PromptLibrary.fill(prompts.text("preamble"), [
                "TODAY": ExchangeTime.dayString(Date()),
                "SYMBOL": snapshot.symbol,
                "MODE": config.survey ? TradeMode.surveyBrief : config.mode.brief,
                "POSITION": position,
                "SEARCH_RULE": "You may use web search at most \(TribunalOrchestrator.searchesPerAnalyst) times, and only for news, analyst actions and catalysts from the last 14 days that SNAPSHOT does not already hold.",
                "SNAPSHOT": SnapshotPayload.json(snapshot),
            ])
        }

        func persona(_ agent: AgentID) -> String {
            PromptLibrary.fill(prompts.text(agent.rawValue), ["FRESH_BUY": freshBuyText(for: agent), "POSITION_ACTION": positionActionText(for: agent), "SCENARIOS": scenarioText(for: agent)])
        }

        func scenarioText(for agent: AgentID) -> String {
            guard agent == .judge, config.survey else { return "" }
            return TradeMode.scenarioInstruction
        }

        func positionActionText(for agent: AgentID) -> String {
            guard agent == .judge, config.holding != nil else { return "" }
            return "POSITION ACTION (mandatory): the owner already holds this stock; the POSITION block in the brief gives the deterministic numbers. Add \"position_action\" (exactly one of HOLD, SELL, BUY_MORE, DCA) and \"position_reason\" (one or two sentences that cite the position numbers, not new arithmetic). HOLD = keep as is. SELL = exit the position. BUY_MORE = add in one purchase now. DCA = add in staged purchases over time. Judge this as the owner's holder question: would a fresh buyer take this setup today, and does the owner's cost basis change anything? Cost basis is a sunk cost; do not let a loss or a gain argue for itself."
        }

        func freshBuyText(for agent: AgentID) -> String {
            guard config.averagingDown, agent == .bear || agent == .judge else { return "" }
            return "FRESH-BUY TEST (mandatory): the owner already holds this stock and wants to average down. Answer in \"fresh_buy_answer\": would you buy this stock today with zero position? Reply \"YES\" or \"NO\", honestly. A NO forces a NO-GO."
        }
    }

    /// Gates for one scenario, including the fresh-buy answers when the owner is averaging down.
    private func scenarioGates(snapshot: TickerSnapshot, config: RunConfig, mode: TradeMode, plan: LevelPlan?, proposes: Bool, judge: JudgeOutput, bearFreshAnswer: String?) -> [GateResult] {
        var gates = GateEngine.evaluate(GateInput(
            snapshot: snapshot, mode: mode, settings: config.settings, plan: plan, averagingDown: config.averagingDown,
            restricted: config.restricted, proposesTrade: proposes
        ))
        if config.averagingDown, !config.settings.gates.disabled.contains(GateID.freshBuy.rawValue),
           let index = gates.firstIndex(where: { $0.gate == .freshBuy }) {
            gates[index] = GateEngine.freshBuyFinal(bearAnswer: bearFreshAnswer, judgeAnswer: judge.freshBuyAnswer)
        }
        return gates
    }

    /// The Judge's ruling on each scenario, run through that scenario's own gates and the score bands.
    private func scenarioResults(
        snapshot: TickerSnapshot, config: RunConfig, judge: JudgeOutput, quantPlan: LevelPlan?,
        outputs: [AnalystOutput], panelSize: Int, drops: Int, bearFreshAnswer: String?
    ) -> [ScenarioResult] {
        TradeMode.allCases.map { mode in
            let call = judge.scenarios?.first { $0.mode == mode }
            let ruled = call?.verdict ?? .noGo
            let judgePlan = call.flatMap { LevelValidator.validate(entry: $0.levels?.entry, stop: $0.levels?.stop, target: $0.levels?.target, snapshot: snapshot, source: "judge") }
            let plan = judgePlan ?? quantPlan ?? snapshot.plan
            let gates = scenarioGates(
                snapshot: snapshot, config: config, mode: mode, plan: plan, proposes: ruled == .go || ruled == .goHalf,
                judge: judge, bearFreshAnswer: bearFreshAnswer
            )
            let score = Scoring.breakdown(outputs: outputs, panelSize: panelSize, validatorDrops: drops, judgeScore: call?.score ?? judge.tribunalScore)
            let outcome = VerdictEnforcer.enforce(judge: ruled, finalScore: score.finalScore, gates: gates)
            var notes = outcome.notes
            if call == nil { notes.insert("The Judge did not rule on this scenario, so it counts as NO-GO.", at: 0) }
            return ScenarioResult(
                mode: mode, judgeVerdict: ruled, verdict: outcome.verdict, score: score.finalScore,
                reason: call?.reason ?? "No ruling.", failedGates: gates.filter(\.isBlocking).map(\.title), plan: plan, notes: notes
            )
        }
    }

    private func gateInput(_ snapshot: TickerSnapshot, _ config: RunConfig, plan: LevelPlan?, proposesTrade: Bool = false) -> GateInput {
        GateInput(snapshot: snapshot, mode: config.mode, settings: config.settings, plan: plan,
                  averagingDown: config.averagingDown, restricted: config.restricted, proposesTrade: proposesTrade)
    }

    // MARK: - Stages

    private func runAnalysts(_ panel: [AgentID], context: AnalysisContext, tracker: BudgetTracker, onEvent: @escaping @Sendable (RunEvent) -> Void) async throws -> [AgentRecord] {
        var records: [AgentRecord] = []
        try await withThrowingTaskGroup(of: AgentRecord.self) { group in
            for agent in panel {
                onEvent(.agentStarted(agent))
                group.addTask { try await runAnalyst(agent, context: context, tracker: tracker) }
            }
            for try await record in group {
                records.append(record)
                onEvent(.agentFinished(record))
            }
        }
        return panel.compactMap { agent in records.first { $0.agent == agent } }
    }

    func runAnalyst(_ agent: AgentID, context: AnalysisContext, tracker: BudgetTracker) async throws -> AgentRecord {
        let snapshot = context.snapshot
        let model = context.config.settings.model(for: agent)
        let system = [
            ClaudeRequest.SystemBlock(text: context.sharedBlock, cache: true),
            ClaudeRequest.SystemBlock(text: context.persona(agent), cache: false),
        ]
        let user = "Analyse \(snapshot.symbol) now under the mode and position context above. Reply with only your JSON object."
        let outcome = try await call(
            stage: agent.rawValue, model: model, system: system, user: user, maxTokens: Self.analystMaxTokens,
            searches: Self.searchesPerAnalyst, tracker: tracker
        ) { response in
            let checker = CiteChecker(factIDs: snapshot.factIDs, urls: snapshot.newsURLs.union(response.sources.map(\.url)))
            return try AgentValidator.analyst(response.text, agent: agent, checker: checker)
        }
        let output = outcome.value?.output
        return AgentRecord(
            agent: agent, model: model, status: output == nil ? .failed : .ok, output: output, failure: outcome.failure,
            dropped: outcome.value?.dropped ?? 0, retried: outcome.retried, usage: outcome.usage, costUSD: outcome.cost,
            latencySeconds: outcome.latency, sources: outcome.sources
        )
    }

    private func roundTwoEstimate(_ survivors: [AgentRecord], context: AnalysisContext, tracker: BudgetTracker) async throws -> Double {
        var total = 0.0
        for record in survivors {
            total += try await tracker.worstCase(
                model: record.model, promptCharacters: context.sharedBlock.count + 3000,
                maxOutputTokens: Self.rebuttalMaxTokens, maxSearches: 0
            )
        }
        return total
    }

    private func runRebuttals(_ survivors: [AgentRecord], context: AnalysisContext, tracker: BudgetTracker, onEvent: @escaping @Sendable (RunEvent) -> Void) async -> [RebuttalRecord] {
        var records: [RebuttalRecord] = []
        await withTaskGroup(of: RebuttalRecord?.self) { group in
            for record in survivors {
                onEvent(.rebuttalStarted(record.agent))
                group.addTask { try? await runRebuttal(record, others: survivors.filter { $0.agent != record.agent }, context: context, tracker: tracker) }
            }
            for await result in group {
                if let result {
                    records.append(result)
                    onEvent(.rebuttalFinished(result))
                }
            }
        }
        return survivors.compactMap { s in records.first { $0.agent == s.agent } }
    }

    private func runRebuttal(_ mine: AgentRecord, others: [AgentRecord], context: AnalysisContext, tracker: BudgetTracker) async throws -> RebuttalRecord {
        let snapshot = context.snapshot
        let persona = context.persona(mine.agent) + "\n\n" + PromptLibrary.fill(context.prompts.text("rebuttal"), ["AGENT": mine.agent.rawValue])
        let system = [
            ClaudeRequest.SystemBlock(text: context.sharedBlock, cache: true),
            ClaudeRequest.SystemBlock(text: persona, cache: false),
        ]
        var user = "THE OTHER ANALYSTS\n"
        var allowedURLs = snapshot.newsURLs
        for other in others {
            guard let o = other.output else { continue }
            user += "\n\(other.agent.displayName): \(o.stance.rawValue), conviction \(o.conviction). \(o.headline)\n"
            for claim in o.thesis {
                user += "- \(claim.text) [cites: \(claim.cites.joined(separator: ", "))]\n"
                claim.cites.filter { $0.hasPrefix("http") }.forEach { allowedURLs.insert($0) }
            }
            if let kill = o.killShot { user += "  Their own kill shot: \(kill.text)\n" }
        }
        if let m = mine.output { user += "\nYOUR OWN POSITION: \(m.stance.rawValue), conviction \(m.conviction). \(m.headline)\n" }
        user += "\nGive your one rebuttal now, as the JSON object."
        let urls = allowedURLs
        let outcome = try await call(
            stage: "\(mine.agent.rawValue) rebuttal", model: mine.model, system: system, user: user,
            maxTokens: Self.rebuttalMaxTokens, searches: Self.searchesPerAnalyst, tracker: tracker
        ) { response in
            let checker = CiteChecker(factIDs: snapshot.factIDs, urls: urls.union(response.sources.map(\.url)))
            return try AgentValidator.rebuttal(response.text, agent: mine.agent, checker: checker)
        }
        return RebuttalRecord(agent: mine.agent, output: outcome.value?.output, failure: outcome.failure, dropped: outcome.value?.dropped ?? 0, costUSD: outcome.cost)
    }

    private struct JudgeResult {
        let output: JudgeOutput?
        let failure: String?
        let cost: Double
        let dropped: Int
    }

    private func runJudge(
        state: RunState, plan: LevelPlan?, gates: [GateResult], interim: ScoreBreakdown,
        snapshot: TickerSnapshot, config: RunConfig, tracker: BudgetTracker
    ) async throws -> JudgeResult {
        let context = AnalysisContext(snapshot: snapshot, config: config, prompts: prompts)
        let model = config.settings.model(for: .judge)
        let system = [ClaudeRequest.SystemBlock(text: context.persona(.judge), cache: false)]
        let user = judgeBrief(state: state, plan: plan, gates: gates, interim: interim, snapshot: snapshot, config: config)

        var urls = snapshot.newsURLs
        for record in state.analysts {
            record.sources.forEach { urls.insert($0.url) }
            record.output?.thesis.forEach { $0.cites.filter { $0.hasPrefix("http") }.forEach { urls.insert($0) } }
        }
        let allowed = urls
        let outcome = try await call(
            stage: "judge", model: model, system: system, user: user, maxTokens: Self.judgeMaxTokens, searches: nil, tracker: tracker
        ) { response in
            try AgentValidator.judge(response.text, checker: CiteChecker(factIDs: snapshot.factIDs, urls: allowed))
        }
        return JudgeResult(output: outcome.value?.output, failure: outcome.failure, cost: outcome.cost, dropped: outcome.value?.dropped ?? 0)
    }

    private func judgeBrief(state: RunState, plan: LevelPlan?, gates: [GateResult], interim: ScoreBreakdown, snapshot: TickerSnapshot, config: RunConfig) -> String {
        var text = """
        TODAY: \(ExchangeTime.dayString(Date()))
        TICKER: \(snapshot.symbol)
        MODE: \(config.survey ? TradeMode.surveyBrief : config.mode.brief)
        POSITION CONTEXT: \(config.averagingDown ? "The owner already holds this stock and is considering averaging down." : "No fresh-buy test required.")
        """
        if let holding = config.holding, let math = PositionMath.compute(holding, price: snapshot.price, accountValue: config.settings.account.accountValue) {
            text += "\nPOSITION (deterministic, from the owner): \(Fmt.price(math.shares)) shares at an average cost of \(Fmt.price(math.avgCost)); price now \(Fmt.price(math.price)); market value \(Fmt.price(math.marketValue)); unrealised P&L \(Fmt.price(math.pnl)) (\(Fmt.percent(math.pnlPercent)))"
            if let weight = math.weightPercent { text += "; \(Fmt.price(weight))% of the account" }
            text += "; buying the same number of shares again now would bring the average cost to \(Fmt.price(math.avgAfterDoubling)).\n"
        }
        if let recheck = state.recheck {
            text += "\nPRICE NOTE: the price moved from \(Fmt.price(recheck.priceAtSnapshot)) (when the analysts ran) to \(Fmt.price(recheck.priceBeforeJudge)). Levels and gates were recomputed on the new price" + (recheck.rerunQuant ? " and the Quant was re-run." : ".")
        }
        text += "\n\nSNAPSHOT\n\(SnapshotPayload.json(snapshot))\n"
        text += "\nSTANCE BALANCE (computed by the app): base score \(interim.stanceBalanceBase.map(String.init) ?? "n/a")"
        text += interim.unanimous ? ", all analysts agree (a crowded-trade warning)" : ""
        text += ", \(interim.citationPenalty / 3) claims were dropped for missing citations.\n"
        text += "\nGATES (deterministic, already decided)\n"
        for gate in gates { text += "- [\(gate.outcome.rawValue.uppercased())] \(gate.title): \(gate.detail)\n" }
        if let plan {
            text += "\nLEVEL PLAN (source: \(plan.source)): entry \(Fmt.price(plan.entry)), stop \(Fmt.price(plan.stop)), target \(Fmt.price(plan.target)), reward:risk \(plan.rewardToRisk.map { Fmt.price($0) } ?? "n/a")\n"
        } else {
            text += "\nLEVEL PLAN: none could be validated.\n"
        }
        text += "\nANALYSTS\n"
        for record in state.analysts {
            guard let o = record.output else {
                text += "\n\(record.agent.displayName): FAILED. \(record.failure ?? "")\n"
                continue
            }
            text += "\n\(record.agent.displayName) (\(record.model)): \(o.stance.rawValue), conviction \(o.conviction). \(o.headline)\n"
            for claim in o.thesis { text += "- \(claim.text) [cites: \(claim.cites.joined(separator: ", "))]\n" }
            if let kill = o.killShot { text += "  Kill shot: \(kill.text)\n" }
            if !o.catalysts.isEmpty { text += "  Catalysts: " + o.catalysts.map { "\($0.event) \($0.date ?? "") (\($0.direction ?? ""))" }.joined(separator: "; ") + "\n" }
            if record.dropped > 0 { text += "  \(record.dropped) claim(s) were dropped for missing citations.\n" }
            if let levels = o.levels { text += "  Proposed levels: entry \(levels.entry.map { Fmt.price($0) } ?? "-"), invalidation \(levels.invalidation.map { Fmt.price($0) } ?? "-"), target \(levels.target.map { Fmt.price($0) } ?? "-")\n" }
        }
        if !state.rebuttals.isEmpty {
            text += "\nROUND 2 REBUTTALS\n"
            for rebuttal in state.rebuttals {
                guard let o = rebuttal.output else { continue }
                text += "\n\(rebuttal.agent.displayName)\(o.changedMind == true ? " (changed their mind)" : ""):\n"
                for claim in o.rebuttal { text += "- \(claim.text)\n" }
            }
        }
        text += "\nReturn your verdict as the JSON object."
        return text
    }

    // MARK: - One validated call with a single retry

    struct CallOutcome<T: Sendable>: Sendable {
        let value: T?
        let failure: String?
        let usage: ClaudeUsage
        let cost: Double
        let retried: Bool
        let sources: [WebSource]
        let latency: Double
    }

    /// Sends a request, validates the reply, and on a validation failure retries once with the error appended (CLAUDE.md §3).
    /// Budget and key errors are thrown (they stop the run); other API errors become a failed outcome.
    func call<T: Sendable>(
        stage: String, model: String, system: [ClaudeRequest.SystemBlock], user: String, maxTokens: Int, searches: Int?,
        tracker: BudgetTracker, validate: @Sendable (ClaudeResponse) throws -> T
    ) async throws -> CallOutcome<T> {
        let started = Date()
        var usage = ClaudeUsage()
        var cost = 0.0
        var sources: [WebSource] = []
        var prompt = user
        var failure: String?
        var retried = false

        for attempt in 0..<2 {
            let characters = system.reduce(0) { $0 + $1.text.count } + prompt.count
            let worst = try await tracker.worstCase(model: model, promptCharacters: characters, maxOutputTokens: maxTokens, maxSearches: searches ?? 0)
            try await tracker.precheck(worstCase: worst)

            let response: ClaudeResponse
            do {
                response = try await claude.send(ClaudeRequest(model: model, system: system, user: prompt, maxTokens: maxTokens, webSearchMaxUses: searches))
            } catch let error as ClaudeError {
                switch error {
                case .unauthorized, .missingAPIKey, .keychain: throw error
                default:
                    return CallOutcome(value: nil, failure: error.bannerMessage, usage: usage, cost: cost, retried: retried,
                                       sources: sources, latency: Date().timeIntervalSince(started))
                }
            }
            usage.add(response.usage)
            sources.append(contentsOf: response.sources)
            cost += try await tracker.record(model: model, stage: attempt == 0 ? stage : "\(stage) retry", usage: response.usage)

            if response.stopReason == "max_tokens" {
                failure = "The reply was cut off at the \(maxTokens)-token limit."
            } else {
                do {
                    let value = try validate(response)
                    return CallOutcome(value: value, failure: nil, usage: usage, cost: cost, retried: retried,
                                       sources: Array(Set(sources)).sorted { $0.url < $1.url }, latency: Date().timeIntervalSince(started))
                } catch let invalid as ValidationFailure {
                    failure = invalid.messages.joined(separator: " ")
                }
            }
            retried = true
            prompt = user + "\n\nYour previous reply was rejected: \(failure ?? "invalid"). Be more concise and return the corrected JSON object only."
        }
        return CallOutcome(value: nil, failure: "Invalid after one retry: \(failure ?? "unknown")", usage: usage, cost: cost, retried: true,
                           sources: Array(Set(sources)).sorted { $0.url < $1.url }, latency: Date().timeIntervalSince(started))
    }
}

// MARK: - Run state

private enum RunAbort: Error {
    case reason(String)
    var message: String {
        switch self { case .reason(let text): text }
    }
}

private struct RunState {
    let config: RunConfig
    let id: UUID
    let started: Date
    var snapshot: TickerSnapshot
    var analysts: [AgentRecord] = []
    var rebuttals: [RebuttalRecord] = []
    var judge: JudgeOutput?
    var judgeCostUSD = 0.0
    var gates: [GateResult] = []
    var sizing: Sizing?
    var finalPlan: LevelPlan?
    var verdict: Verdict?
    var notes: [String] = []
    var score = ScoreBreakdown(judgeScore: nil, computedScore: nil, finalScore: nil, stanceBalanceBase: nil, agreementPenalty: 0, citationPenalty: 0, unanimous: false, diverges: false)
    var status: RunResult.Status = .aborted
    var abortReason: String?
    var validatorDrops = 0
    var recheck: RecheckNote?
    var inputsHash = ""
    var positionReview: PositionReview?
    var scenarios: [ScenarioResult]?
    var resultMode: TradeMode?

    init(config: RunConfig, id: UUID, started: Date, snapshot: TickerSnapshot) {
        self.config = config
        self.id = id
        self.started = started
        self.snapshot = snapshot
    }

    mutating func abort(_ message: String, hasAnalysts: Bool) {
        abortReason = message
        status = hasAnalysts ? .partial : .aborted
        verdict = nil
    }

    func finish(tracker: BudgetTracker, config: RunConfig, pricing: PricingTable) async -> RunResult {
        let usage = await tracker.totalUsage
        let cost = await tracker.runSpent
        var models: [String: String] = [:]
        for agent in AgentID.allCases { models[agent.rawValue] = config.settings.model(for: agent) }
        return RunResult(
            id: id, symbol: snapshot.symbol, mode: resultMode ?? config.mode, quick: config.quick, averagingDown: config.averagingDown,
            startedAt: started, finishedAt: Date(), snapshot: snapshot, analysts: analysts, rebuttals: rebuttals,
            judge: judge, judgeCostUSD: judgeCostUSD, gates: gates, sizing: sizing, finalPlan: finalPlan, verdict: verdict,
            enforcementNotes: notes, score: score, status: status, abortReason: abortReason, totalCostUSD: cost, usage: usage,
            validatorDrops: validatorDrops, overriddenGates: gates.filter(\.overridden).map(\.gate.rawValue),
            recheck: recheck, models: models, inputsHash: inputsHash, positionReview: positionReview, scenarios: scenarios
        )
    }
}
