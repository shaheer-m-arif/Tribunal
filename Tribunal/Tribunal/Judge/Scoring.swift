import Foundation

/// Deterministic scoring (DESIGN.md §4).
enum Scoring {
    /// Conviction-weighted stance balance mapped to 0...100, or nil with no analysts.
    static func stanceBalanceBase(_ outputs: [AnalystOutput]) -> Int? {
        let totalConviction = outputs.reduce(0.0) { $0 + Double($1.conviction) }
        guard !outputs.isEmpty, totalConviction > 0 else { return nil }
        let weighted = outputs.reduce(0.0) { $0 + $1.stance.sign * Double($1.conviction) } / totalConviction
        return Int(((weighted + 1) / 2 * 100).rounded())
    }

    /// `panelSize` is how many analysts were asked, so "all five agree" only applies to a full panel.
    static func breakdown(outputs: [AnalystOutput], panelSize: Int, validatorDrops: Int, judgeScore: Int?) -> ScoreBreakdown {
        let base = stanceBalanceBase(outputs)
        let unanimous = panelSize >= 5 && outputs.count == panelSize && Set(outputs.map(\.stance)).count == 1
        let agreementPenalty = unanimous ? 10 : 0
        let citationPenalty = 3 * validatorDrops
        var computed: Int?
        if let base { computed = min(100, max(0, base - agreementPenalty - citationPenalty)) }

        var final: Int?
        var diverges = false
        if let judgeScore {
            if let computed {
                diverges = abs(judgeScore - computed) > 20
                // The Judge's score, clamped to within 20 points of the computed score.
                final = min(computed + 20, max(computed - 20, judgeScore))
            } else {
                final = judgeScore
            }
        }
        return ScoreBreakdown(
            judgeScore: judgeScore, computedScore: computed, finalScore: final, stanceBalanceBase: base,
            agreementPenalty: agreementPenalty, citationPenalty: citationPenalty, unanimous: unanimous, diverges: diverges
        )
    }
}

/// Applies the deterministic rules after the Judge speaks. The LLM cannot override a hard gate (DESIGN.md §0.6).
enum VerdictEnforcer {
    struct Outcome: Equatable {
        let verdict: Verdict
        let notes: [String]
    }

    static func enforce(judge: Verdict, finalScore: Int?, gates: [GateResult]) -> Outcome {
        var verdict = judge
        var notes: [String] = []

        if let finalScore {
            let band = Verdict.band(forScore: finalScore)
            if band.rank < verdict.rank {
                notes.append("Score \(finalScore) falls in the \(band.label) band, so the Judge's \(judge.label) was lowered.")
                verdict = band
            }
        }
        let failures = gates.filter(\.isBlocking)
        if !failures.isEmpty, verdict != .noGo {
            notes.append("Hard gate failed: " + failures.map(\.title).joined(separator: ", ") + ". The verdict is forced to NO-GO.")
            verdict = .noGo
        }
        if let cap = gates.first(where: { $0.capsAtHalf }), verdict.rank > Verdict.goHalf.rank {
            notes.append("\(cap.title): the verdict is capped at GO, HALF SIZE.")
            verdict = .goHalf
        }
        return Outcome(verdict: verdict, notes: notes)
    }
}
