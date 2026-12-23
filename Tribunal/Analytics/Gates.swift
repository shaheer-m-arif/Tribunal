import Foundation

enum Verdict: String, Codable, CaseIterable, Sendable {
    case go = "GO"
    case goHalf = "GO_HALF"
    case wait = "WAIT"
    case noGo = "NO_GO"

    /// Higher is more permissive.
    var rank: Int {
        switch self {
        case .go: 3
        case .goHalf: 2
        case .wait: 1
        case .noGo: 0
        }
    }

    var label: String {
        switch self {
        case .go: "GO"
        case .goHalf: "GO, HALF SIZE"
        case .wait: "WAIT"
        case .noGo: "NO-GO"
        }
    }

    static func lower(_ a: Verdict, _ b: Verdict) -> Verdict { a.rank <= b.rank ? a : b }

    /// Score bands (CLAUDE.md §4): 75+ GO, 50-74 WAIT, below 50 NO-GO.
    static func band(forScore score: Int) -> Verdict {
        if score >= 75 { return .go }
        if score >= 50 { return .wait }
        return .noGo
    }
}

enum GateID: String, Codable, CaseIterable, Sendable, Identifiable {
    case circuitBreaker, rewardRisk, earningsWindow, concentration, liquidity, freshBuy, employerPolicy, shariah, modeSetup, algorithms

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circuitBreaker: "Circuit breaker"
        case .rewardRisk: "Reward:risk"
        case .earningsWindow: "Earnings in holding window"
        case .concentration: "Concentration"
        case .liquidity: "Liquidity"
        case .freshBuy: "Fresh-buy test"
        case .employerPolicy: "Employer policy"
        case .shariah: "Halal screen (Zoya)"
        case .modeSetup: "Mode setup"
        case .algorithms: "Your algorithms"
        }
    }
}

struct GateResult: Codable, Sendable, Equatable, Identifiable {
    enum Outcome: String, Codable, Sendable { case pass, flag, fail, skipped }

    let gate: GateID
    let outcome: Outcome
    let detail: String
    /// Turned off in Settings. Logged on the run.
    let overridden: Bool
    /// When true, the verdict can be at most GO_HALF.
    let capsAtHalf: Bool

    var id: String { gate.rawValue }
    var title: String { gate.title }
    var isBlocking: Bool { outcome == .fail }

    init(_ gate: GateID, _ outcome: Outcome, _ detail: String, overridden: Bool = false, capsAtHalf: Bool = false) {
        self.gate = gate
        self.outcome = outcome
        self.detail = detail
        self.overridden = overridden
        self.capsAtHalf = capsAtHalf
    }
}

/// Position sizing math (CLAUDE.md §5.3.3). Deterministic.
struct Sizing: Codable, Sendable, Equatable {
    let accountValue: Double
    let riskDollars: Double
    let entry: Double
    let stop: Double
    let distancePercent: Double
    let shares: Int
    let positionValue: Double
    let percentOfAccount: Double
    /// Which limit set the share count: "risk", "position cap" or "cash buffer".
    let limitedBy: String

    /// Risk per trade, capped at the position limit and at cash minus a buffer (a share of account value kept uninvested).
    static func compute(account: AccountContext, gates: GateSettings, plan: LevelPlan) -> Sizing? {
        guard let accountValue = account.accountValue, accountValue > 0, plan.entry > 0, plan.risk > 0 else { return nil }
        let riskDollars = accountValue * gates.riskPerTradePercent / 100
        let byRisk = floor(riskDollars / plan.risk)
        let byCap = floor(accountValue * gates.maxPositionPercent / 100 / plan.entry)
        var best = byRisk
        var limit = "risk"
        if byCap < best { best = byCap; limit = "position cap" }
        if let cash = account.cash {
            let spendable = max(0, cash - accountValue * gates.cashBufferPercent / 100)
            let byCash = floor(spendable / plan.entry)
            if byCash < best { best = byCash; limit = "cash buffer" }
        }
        let shares = Int(max(0, best))
        let value = Double(shares) * plan.entry
        return Sizing(
            accountValue: accountValue, riskDollars: riskDollars, entry: plan.entry, stop: plan.stop,
            distancePercent: plan.risk / plan.entry * 100, shares: shares, positionValue: value,
            percentOfAccount: value / accountValue * 100, limitedBy: limit
        )
    }
}

/// Exposure clusters for the concentration gate.
enum ExposureCluster {
    static let aiSemis: Set<String> = ["NVDA", "AMD", "AVGO", "TSM", "MRVL", "MU", "INTC", "QCOM", "ARM", "SMCI", "ASML", "LRCX", "AMAT", "KLAC", "TXN", "ADI", "MPWR", "ON", "SMH", "SOXX"]
    static let gold: Set<String> = ["GLD", "IAU", "NEM", "GOLD", "AEM", "KGC", "FNV", "WPM", "AU", "GDX", "GDXJ", "AGI", "BTG"]

    static let all: [(id: String, label: String)] = [("ai_semis", "AI semis"), ("gold", "Gold"), ("energy", "Energy")]

    static func cluster(symbol: String, sector: String?, industry: String?) -> String? {
        let upper = symbol.uppercased()
        let industry = industry?.lowercased() ?? ""
        if aiSemis.contains(upper) || industry.contains("semiconductor") { return "ai_semis" }
        if gold.contains(upper) || industry.contains("gold") { return "gold" }
        if sector?.lowercased() == "energy" || industry.contains("oil") || industry.contains("gas") { return "energy" }
        return nil
    }
}

struct GateInput: Sendable {
    let snapshot: TickerSnapshot
    let mode: TradeMode
    let settings: SettingsData
    /// The validated level plan (Quant's levels if they passed, else the deterministic plan).
    let plan: LevelPlan?
    /// "Already holding, averaging down" was marked for this run.
    let averagingDown: Bool
    let restricted: RestrictedList
    /// True when someone proposes a trade at the plan's levels (the Judge ruled GO or GO_HALF). The mechanical plan alone is not a proposal.
    var proposesTrade = false
}

enum GateEngine {
    static func evaluate(_ input: GateInput) -> [GateResult] {
        var results: [GateResult] = []
        func add(_ gate: GateID, _ make: () -> GateResult) {
            if input.settings.gates.disabled.contains(gate.rawValue) {
                results.append(GateResult(gate, .skipped, "Turned off in Settings.", overridden: true))
            } else {
                results.append(make())
            }
        }
        add(.circuitBreaker) { circuitBreaker(input) }
        add(.rewardRisk) { rewardRisk(input) }
        add(.earningsWindow) { earningsWindow(input) }
        add(.concentration) { concentration(input) }
        add(.liquidity) { liquidity(input) }
        add(.freshBuy) { freshBuyPending(input) }
        add(.employerPolicy) { employer(input) }
        add(.shariah) { shariah(input) }
        add(.modeSetup) { modeSetup(input) }
        add(.algorithms) { algorithms(input) }
        return results
    }

    // MARK: Individual gates

    static func circuitBreaker(_ input: GateInput) -> GateResult {
        let account = input.settings.account
        let limits = input.settings.gates
        if account.dailyPnLPercent == nil && account.weeklyPnLPercent == nil && account.consecutiveLosers == nil {
            return GateResult(.circuitBreaker, .skipped, "No account P&L entered in Settings.")
        }
        if let daily = account.dailyPnLPercent, daily <= -limits.dailyLossLimitPercent {
            return GateResult(.circuitBreaker, .fail, "Daily P&L \(Fmt.percent(daily)) is at or past the -\(Fmt.price(limits.dailyLossLimitPercent))% limit.")
        }
        if let weekly = account.weeklyPnLPercent, weekly <= -limits.weeklyLossLimitPercent {
            return GateResult(.circuitBreaker, .fail, "Weekly P&L \(Fmt.percent(weekly)) is at or past the -\(Fmt.price(limits.weeklyLossLimitPercent))% limit.")
        }
        if let losers = account.consecutiveLosers, losers >= limits.maxConsecutiveLosers {
            return GateResult(.circuitBreaker, .flag, "\(losers) consecutive losers. The verdict is capped at GO, HALF SIZE.", capsAtHalf: true)
        }
        return GateResult(.circuitBreaker, .pass, "Inside the daily, weekly and losing-streak limits.")
    }

    static func rewardRisk(_ input: GateInput) -> GateResult {
        guard let plan = input.plan, let rr = plan.rewardToRisk else {
            return GateResult(.rewardRisk, .fail, "No validated levels, so reward:risk cannot be computed.")
        }
        return rewardRiskResult(plan: plan, rr: rr, minimum: input.settings.gates.minRewardToRisk, proposesTrade: input.proposesTrade)
    }

    static func rewardRiskResult(plan: LevelPlan, rr: Double, minimum: Double, proposesTrade: Bool) -> GateResult {
        let text = "Reward:risk \(Fmt.price(rr)) to 1 (entry \(Fmt.price(plan.entry)), stop \(Fmt.price(plan.stop)), target \(Fmt.price(plan.target)); levels from \(plan.source))."
        if plan.source == "deterministic", !proposesTrade {
            return rr < minimum
                ? GateResult(.rewardRisk, .flag, text + " Nobody has proposed a trade at these mechanical levels, so this is information only. Any GO must come with levels that reach \(Fmt.price(minimum)) to 1.")
                : GateResult(.rewardRisk, .pass, text)
        }
        return rr < minimum
            ? GateResult(.rewardRisk, .fail, text + " Minimum is \(Fmt.price(minimum)) to 1.")
            : GateResult(.rewardRisk, .pass, text)
    }

    static func earningsWindow(_ input: GateInput) -> GateResult {
        guard let days = input.snapshot.fact("earn.days_to") else {
            return GateResult(.earningsWindow, .pass, "No earnings date scheduled.")
        }
        let daysText = days == 0 ? "today" : "in \(Int(days)) days"
        if input.mode == .preEarnings {
            if days < 1 { return GateResult(.earningsWindow, .fail, "Earnings \(daysText). A pre-earnings run-up must exit before the report.") }
            if days < 10 || days > 14 { return GateResult(.earningsWindow, .flag, "Earnings \(daysText). The mode expects entry 10 to 14 days before the report.") }
            return GateResult(.earningsWindow, .pass, "Earnings \(daysText). Inside the 10 to 14 day entry window; exit before the report.")
        }
        guard days <= Double(input.mode.holdingDays) else {
            return GateResult(.earningsWindow, .pass, "Earnings \(daysText), outside the \(input.mode.holdingDays)-day holding window.")
        }
        if input.mode != .longTerm, let plan = input.plan, let stopPct = plan.stopDistancePercent, let move = input.snapshot.fact("earn.expected_move_pct"), stopPct > move {
            return GateResult(.earningsWindow, .fail, "Earnings \(daysText), inside the holding window. The stop is \(Fmt.price(stopPct))% away, wider than the typical earnings move of \(Fmt.price(move))%.")
        }
        return GateResult(.earningsWindow, .flag, "Earnings \(daysText), inside the \(input.mode.holdingDays)-day holding window.")
    }

    static func concentration(_ input: GateInput) -> GateResult {
        let snapshot = input.snapshot
        guard let cluster = ExposureCluster.cluster(symbol: snapshot.symbol, sector: snapshot.sector, industry: snapshot.industry) else {
            return GateResult(.concentration, .pass, "Not in a tracked exposure cluster (AI semis, gold, energy).")
        }
        let account = input.settings.account
        let existing = account.positions.filter { $0.cluster == cluster && $0.symbol.uppercased() != snapshot.symbol }.reduce(0) { $0 + $1.weightPercent }
        let added = Sizing.compute(account: account, gates: input.settings.gates, plan: input.plan ?? LevelPlan(entry: 1, stop: 0, target: 0, source: ""))?.percentOfAccount ?? 0
        let total = existing + added
        let limit = input.settings.gates.concentrationLimitPercent
        let name = ExposureCluster.all.first { $0.id == cluster }?.label ?? cluster
        let text = "\(name): \(Fmt.price(existing))% held plus \(Fmt.price(added))% new = \(Fmt.price(total))% against a \(Fmt.price(limit))% limit."
        return total > limit ? GateResult(.concentration, .flag, text) : GateResult(.concentration, .pass, text)
    }

    static func liquidity(_ input: GateInput) -> GateResult {
        guard let dollarVolume = input.snapshot.fact("liq.avg_dollar_volume") else {
            return GateResult(.liquidity, .flag, "Average dollar volume unavailable.")
        }
        let minimum = input.settings.gates.minAverageDollarVolume
        let text = "Average dollar volume \(Fmt.compact(dollarVolume)) per day against a \(Fmt.compact(minimum)) minimum. Bid/ask spread is not available from the data feed."
        return dollarVolume < minimum ? GateResult(.liquidity, .fail, text) : GateResult(.liquidity, .pass, text)
    }

    static func freshBuyPending(_ input: GateInput) -> GateResult {
        input.averagingDown
            ? GateResult(.freshBuy, .flag, "Averaging down: the Bear and the Judge must answer whether they would buy this today with zero position. A \"no\" forces NO-GO.")
            : GateResult(.freshBuy, .skipped, "Not marked as averaging down.")
    }

    /// Final fresh-buy result once the Bear and the Judge have answered.
    static func freshBuyFinal(bearAnswer: String?, judgeAnswer: String?) -> GateResult {
        let answers = [bearAnswer, judgeAnswer].compactMap { $0?.uppercased() }
        if answers.contains("NO") {
            return GateResult(.freshBuy, .fail, "Asked whether they would buy this today with zero position, \(answers.filter { $0 == "NO" }.count) of the panel answered NO.")
        }
        if answers.isEmpty {
            return GateResult(.freshBuy, .fail, "Averaging down was marked, but no fresh-buy answer was returned. Treated as NO.")
        }
        return GateResult(.freshBuy, .pass, "Both answered YES to buying this today with zero position.")
    }

    static func employer(_ input: GateInput) -> GateResult {
        let list = input.restricted, snapshot = input.snapshot
        if list.isEmpty { return GateResult(.employerPolicy, .skipped, "No restricted list configured.") }
        if list.matches(symbol: snapshot.symbol, sector: snapshot.sector, industry: snapshot.industry) {
            let message = list.message.isEmpty ? "This name is on your restricted list." : list.message
            return GateResult(.employerPolicy, .flag, message)
        }
        return GateResult(.employerPolicy, .pass, "Not on your restricted list.")
    }

    /// Zoya's ruling. When the owner makes this a hard gate, only an explicit "compliant" gets through.
    static func shariah(_ input: GateInput) -> GateResult {
        guard let lookup = input.snapshot.halal else { return GateResult(.shariah, .skipped, "Not screened.") }
        let hard = input.settings.gates.shariahIsHardGate
        func unresolved(_ text: String, _ soft: GateResult.Outcome) -> GateResult {
            GateResult(.shariah, hard ? .fail : soft, text)
        }
        switch lookup {
        case .notConfigured: return unresolved("Not screened. Add a Zoya API key in Settings.", .skipped)
        case .sandbox: return unresolved("Not screened. The Zoya sandbox key returns randomized data; use a live key.", .skipped)
        case .notFound: return unresolved("Zoya has no report for this ticker.", .flag)
        case .failed(let message): return unresolved("Not screened. \(message)", .flag)
        case .report(let report):
            let date = report.reportDate.map { ", report dated \($0.prefix(10))" } ?? ""
            let text = "\(report.status.label) (AAOIFI)\(date)."
            return report.status == .compliant ? GateResult(.shariah, .pass, text) : unresolved(text, .flag)
        }
    }

    /// One gate over every enabled algorithm. It can only tighten a verdict.
    static func algorithms(_ input: GateInput) -> GateResult {
        guard let results = input.snapshot.algorithms, !results.isEmpty else {
            return GateResult(.algorithms, .skipped, "No algorithms enabled.")
        }
        // A blocking algorithm that could not run counts as a fail: its check did not happen.
        let blocked = results.contains { $0.canBlock && ($0.outcome == .fail || $0.error != nil) }
        let clean = results.allSatisfy { $0.outcome == .pass && $0.error == nil }
        let text = results.map { r in
            "\(r.name): \(r.error ?? "\(r.outcome.rawValue.uppercased()). \(r.note ?? r.signal ?? "")")"
        }.joined(separator: "\n")
        return GateResult(.algorithms, blocked ? .fail : (clean ? .pass : .flag), text)
    }

    static func modeSetup(_ input: GateInput) -> GateResult {
        let s = input.snapshot
        switch input.mode {
        case .longTerm:
            guard let quality = s.qualityScreen else { return GateResult(.modeSetup, .flag, "Quality screen unavailable.") }
            switch quality.outcome {
            case "pass": return GateResult(.modeSetup, .pass, "Passes the seven-test quality screen.")
            case "fail": return GateResult(.modeSetup, .flag, "Fails the quality screen: " + quality.failures.map { "\($0.name) (\($0.detail))" }.joined(separator: " "))
            default: return GateResult(.modeSetup, .flag, "Quality screen incomplete: " + quality.unknowns.map(\.name).joined(separator: ", ") + " lack data.")
            }
        case .swing, .preEarnings:
            return GateResult(.modeSetup, .pass, "\(input.mode.displayName) has no entry precondition beyond the other gates.")
        case .momentum:
            let gap = s.fact("px.gap_pct"), rvol = s.fact("px.rel_volume")
            guard let gap, let rvol else { return GateResult(.modeSetup, .flag, "Gap or relative volume unavailable.") }
            let ok = gap >= 5 && rvol >= 2
            return GateResult(.modeSetup, ok ? .pass : .flag, "Gap \(Fmt.percent(gap)), relative volume \(Fmt.multiple(rvol)). Momentum continuation needs a gap of 5% or more on 2x volume or more.")
        case .oversoldBounce:
            let rsi = s.fact("tech.rsi14"), drop = s.fact("tech.dist_high_20d_pct")
            guard let rsi, let drop else { return GateResult(.modeSetup, .flag, "RSI or 20-day high unavailable.") }
            let ok = rsi < 30 && drop <= -8 && drop >= -15
            return GateResult(.modeSetup, ok ? .pass : .flag, "RSI \(Fmt.price(rsi)), \(Fmt.percent(drop)) from the 20-day high. An oversold bounce needs RSI under 30 and a drop of 8% to 15%.")
        }
    }
}
