import Foundation

/// Scripted replies standing in for Claude in the demo. They go through the same validator, gates and scoring as real
/// ones, so the cites must be fact IDs the snapshot really has. No model is called.
enum DemoPanel {
    private struct Line {
        let text: String
        let cites: [String]
        var json: [String: Any] { ["text": text, "cites": cites] }
    }

    /// Picks the script from the persona prompt the orchestrator sent. Returns the reply and how long to "think".
    static func reply(system: String) -> (text: String, delay: TimeInterval) {
        if system.contains("YOU ARE THE JUDGE") { return (encode(judge()), 1.6) }
        let agents: [AgentID] = [.bull, .bear, .quant, .auditor, .macro]
        let agent = agents.first { system.contains("\"agent\": \"\($0.rawValue)\"") } ?? .bull
        let order = Double(agents.firstIndex(of: agent) ?? 0)
        if system.contains("ROUND 2") { return (encode(rebuttal(agent)), 0.8 + 0.3 * order) }
        return (encode(analyst(agent)), 1.2 + 0.7 * order)
    }

    private static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func analyst(_ agent: AgentID) -> [String: Any] {
        let stance: Stance, conviction: Int, headline: String, thesis: [Line], kill: Line
        switch agent {
        case .bull:
            (stance, conviction) = (.long, 8)
            headline = "The toaster is now a platform and the orbit contract proves it."
            thesis = [
                Line(text: "Revenue is still growing at a pace appliance makers only dream about.", cites: ["qual.rev_growth_yoy"]),
                Line(text: "Software-like gross margin on a device that makes toast.", cites: ["qual.gross_margin"]),
                Line(text: "The orbital contract is a fresh catalyst the multiple has not absorbed.", cites: [DemoMarket.newsURLs[0]]),
                Line(text: "The long trend is intact: price still sits above its 200-day average.", cites: ["tech.price_vs_sma200_pct"]),
            ]
            kill = Line(text: "A close below the 200-day average would say the story is over.", cites: ["tech.sma200"])
        case .bear:
            (stance, conviction) = (.short, 7)
            headline = "Insiders are selling the bread while the story is still warm."
            thesis = [
                Line(text: "Three insiders sold inside 90 days and nobody bought.", cites: ["own.insider_sells_90d", DemoMarket.newsURLs[1]]),
                Line(text: "The earnings multiple prices in flawless execution on a kitchen appliance.", cites: ["val.pe", "val.p_s"]),
                Line(text: "A crumb tray recall is exactly the quality slip a premium brand cannot afford.", cites: [DemoMarket.newsURLs[2]]),
            ]
            kill = Line(text: "Free cash flow is real, so this is expensive rather than broken.", cites: ["fin.fcf_ttm"])
        case .quant:
            (stance, conviction) = (.long, 5)
            headline = "Uptrend. Pullback. No trigger yet."
            thesis = [
                Line(text: "Trend positive against the 200-day.", cites: ["tech.price_vs_sma200_pct"]),
                Line(text: "Momentum reset. MACD histogram is the tell.", cites: ["tech.rsi14", "tech.macd_hist"]),
                Line(text: "Volatility sizes the stop. Use ATR, not hope.", cites: ["tech.atr14"]),
            ]
            kill = Line(text: "Volume does not yet confirm a turn.", cites: ["px.rel_volume"])
        case .auditor:
            (stance, conviction) = (.avoid, 6)
            headline = "A good business at a price Graham would not touch."
            thesis = [
                Line(text: "Earnings yield is thin for the risk carried.", cites: ["val.pe", "val.pe_vs_sector_pct"]),
                Line(text: "Enterprise value to EBITDA leaves no margin of safety.", cites: ["val.ev_ebitda"]),
                Line(text: "Analyst targets are spread wide, which is another word for guessing.", cites: ["an.target_dispersion"]),
            ]
            kill = Line(text: "Net cash and high interest cover mean the balance sheet is not the problem.", cites: ["qual.interest_coverage"])
        default:
            (stance, conviction) = (.short, 4)
            headline = "A discretionary gadget priced as if consumers never tighten."
            thesis = [
                Line(text: "High beta: a bad tape hits this harder than the index.", cites: ["tech.beta_spy"]),
                Line(text: "Earnings are close enough to matter for any swing entry.", cites: ["earn.days_to"]),
                Line(text: "Realized volatility says size smaller than your appetite.", cites: ["tech.realized_vol20"]),
            ]
            kill = Line(text: "No sector-wide shock is visible in the current window.", cites: ["tech.rs63_vs_spy_pct"])
        }
        var output: [String: Any] = [
            "agent": agent.rawValue, "stance": stance.rawValue, "conviction": conviction, "headline": headline,
            "thesis": thesis.map(\.json), "kill_shot": kill.json, "catalysts": [Any](),
        ]
        if agent == .bear { output["fresh_buy_answer"] = "NO" }
        return output
    }

    private static func rebuttal(_ agent: AgentID) -> [String: Any] {
        let line: Line
        switch agent {
        case .bull: line = Line(text: "Insider sales are small next to a company of this size. Growth is not.", cites: ["qual.rev_growth_yoy"])
        case .bear: line = Line(text: "The Bull is pricing a contract whose economics nobody has seen.", cites: [DemoMarket.newsURLs[0]])
        case .quant: line = Line(text: "Opinions noted. Price has not reclaimed the short averages.", cites: ["tech.ema21"])
        case .auditor: line = Line(text: "A wonderful margin bought at any price is still a poor investment.", cites: ["val.pe", "qual.gross_margin"])
        default: line = Line(text: "Nobody has addressed what the report does to a half-built position.", cites: ["earn.days_to"])
        }
        return ["agent": agent.rawValue, "rebuttal": [line.json], "changed_mind": false]
    }

    private static func judge() -> [String: Any] {
        [
            "verdict": Verdict.wait.rawValue, "tribunal_score": 57,
            "deciding_reason": "Good company, unconvinced tape: wait for price to prove the pullback is over.",
            "deciding_reason_cites": ["tech.macd_hist", "val.pe"],
            "best_argued": ["agent": "bear", "reason": "Specific, dated and falsifiable."],
            "worst_argued": ["agent": "macro", "reason": "Generic worry that fits any gadget maker."],
            "what_changes_my_mind": [
                "A daily close back above the 21-day average on above-average volume.",
                "An insider buying on the open market.",
                "Disclosed terms for the orbital contract.",
            ],
            "dissent": ["agent": "bull", "view": "Waiting for confirmation means paying more once the contract is priced."],
            "fresh_buy_answer": "NO",
            "scenarios": TradeMode.allCases.map(scenario),
        ]
    }

    private static func scenario(_ mode: TradeMode) -> [String: Any] {
        let call: (Verdict, Int, String) = switch mode {
        case .swing: (.wait, 57, "Pullback not finished. Wait for the 21-day average.")
        case .preEarnings: (.wait, 52, "Too early to start a run-up trade.")
        case .momentum: (.noGo, 31, "No gap and no volume surge. There is no momentum to chase.")
        case .oversoldBounce: (.noGo, 38, "A dip is not a washout.")
        case .longTerm: (.wait, 61, "Quality business, demanding price.")
        }
        return ["mode": mode.rawValue, "verdict": call.0.rawValue, "score": call.1, "reason": call.2]
    }
}
