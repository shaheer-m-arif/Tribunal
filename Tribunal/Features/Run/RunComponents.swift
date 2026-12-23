import SwiftUI

enum VerdictStyle {
    static func color(_ verdict: Verdict?) -> Color {
        switch verdict {
        case .go, .goHalf: Theme.gain
        case .noGo: Theme.loss
        case .wait: Theme.ink
        case nil: Theme.inkFaint
        }
    }

    static func arrow(_ verdict: Verdict?) -> String {
        switch verdict {
        case .go, .goHalf: "▲"
        case .noGo: "▼"
        default: ""
        }
    }
}

extension Stance {
    var color: Color {
        switch self {
        case .long: Theme.gain
        case .short: Theme.loss
        case .avoid: Theme.inkSoft
        }
    }
}

extension AgentID {
    var role: String {
        switch self {
        case .bull: "Growth PM, builds the long case"
        case .bear: "Short-seller, forensic"
        case .quant: "Technicals and levels, numbers only"
        case .auditor: "Value investor, valuation and balance sheet"
        case .macro: "Risk officer, macro and event risk"
        case .judge: "Impartial, blunt"
        }
    }
}

struct ConvictionBar: View {
    let value: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...10, id: \.self) { index in
                Rectangle().fill(index <= value ? Theme.ink : Theme.rule).frame(width: 10, height: 6)
            }
            Text("\(value)/10").font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft).padding(.leading, 6)
        }
        .accessibilityElement()
        .accessibilityLabel("Conviction \(value) of 10")
    }
}

/// Citations: URLs open in-app; fact IDs show their snapshot value.
struct CitationList: View {
    let cites: [String]
    let snapshot: TickerSnapshot?
    @State private var link: SafariLink?

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(cites, id: \.self) { cite in
                if cite.hasPrefix("http"), let url = URL(string: cite) {
                    Button { link = SafariLink(url: url) } label: {
                        Text(url.host() ?? cite).font(Theme.ref).foregroundStyle(Theme.ink).underline()
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(factText(cite)).font(Theme.ref).foregroundStyle(Theme.inkFaint)
                }
            }
        }
        .sheet(item: $link) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    private func factText(_ id: String) -> String {
        if let fact = snapshot?.facts.first(where: { $0.id == id }) { return "\(id) = \(FactFormat.text(fact))" }
        return id
    }
}

/// Simple wrapping layout for citation chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct AgentCard: View {
    let agent: AgentID
    let state: RunModel.AgentState?
    let snapshot: TickerSnapshot?
    var rebuttal: RebuttalRecord??

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            HStack(alignment: .firstTextBaseline) {
                Text(agent.displayName).font(Theme.display(20, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                header
            }
            Text(agent.role).font(Theme.small).foregroundStyle(Theme.inkFaint)
            content
        }
        .padding(.vertical, Theme.Space.s12)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    @ViewBuilder
    private var header: some View {
        switch state {
        case .done(let record):
            if let output = record.output { Chip(text: output.stance.rawValue, color: output.stance.color) } else { Chip(text: "FAILED", color: Theme.loss) }
        case .running: ProgressView().controlSize(.small)
        case nil: Chip(text: "WAITING", color: Theme.inkFaint)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .done(let record) = state {
            if let output = record.output {
                ConvictionBar(value: output.conviction)
                Text(output.headline).font(Theme.body).foregroundStyle(Theme.ink)
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: Theme.Space.s12) {
                        ForEach(Array(output.thesis.enumerated()), id: \.offset) { _, claim in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(claim.text).font(Theme.small).foregroundStyle(Theme.ink)
                                CitationList(cites: claim.cites, snapshot: snapshot)
                            }
                        }
                        if let kill = output.killShot {
                            VStack(alignment: .leading, spacing: 4) {
                                LabelText("Strongest point against itself")
                                Text(kill.text).font(Theme.small).foregroundStyle(Theme.ink)
                                CitationList(cites: kill.cites, snapshot: snapshot)
                            }
                        }
                        if let levels = output.levels, levels.entry != nil {
                            Text("Levels: entry \(Fmt.price(levels.entry)), invalidation \(Fmt.price(levels.invalidation)), target \(Fmt.price(levels.target))")
                                .font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(Array(output.catalysts.enumerated()), id: \.offset) { _, catalyst in
                            Text("Catalyst: \(catalyst.event)\(catalyst.date.map { ", \($0)" } ?? "")\(catalyst.direction.map { " (\($0))" } ?? "")")
                                .font(Theme.small).foregroundStyle(Theme.inkSoft)
                        }
                        if record.dropped > 0 {
                            Text("\(record.dropped) uncited claim(s) dropped.").font(Theme.small).foregroundStyle(Theme.inkFaint)
                        }
                        if let rebuttal = rebuttal ?? nil, let out = rebuttal.output {
                            VStack(alignment: .leading, spacing: 4) {
                                LabelText("Rebuttal\(out.changedMind == true ? " (changed their mind)" : "")")
                                ForEach(Array(out.rebuttal.enumerated()), id: \.offset) { _, claim in
                                    Text(claim.text).font(Theme.small).foregroundStyle(Theme.ink)
                                    CitationList(cites: claim.cites, snapshot: snapshot)
                                }
                            }
                        }
                        Text("\(record.model) · \(String(format: "$%.3f", record.costUSD)) · \(String(format: "%.0fs", record.latencySeconds))\(record.retried ? " · retried" : "")")
                            .font(Theme.ref).foregroundStyle(Theme.inkFaint)
                    }
                    .padding(.top, 8)
                } label: {
                    Text(expanded ? "Hide thesis" : "Show thesis").font(Theme.small).foregroundStyle(Theme.inkSoft)
                }
            } else {
                Text(record.failure ?? "No valid answer.").font(Theme.small).foregroundStyle(Theme.loss)
            }
        } else if state == .running {
            Text("Working. Searching the last 14 days of news.").font(Theme.small).foregroundStyle(Theme.inkFaint)
        }
    }
}

/// The verdict: big word, score, reason, failed gates, sizing, what changes it, dissent.
struct VerdictCard: View {
    let result: RunResult
    @State private var stamped = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s24) {
            if let verdict = result.verdict, let judge = result.judge {
                headline(verdict, judge)
            } else {
                incomplete
            }
            if let scenarios = result.scenarios { scenarioSection(scenarios) }
            if let review = result.positionReview { positionSection(review) }
            if let judge = result.judge { judgeSections(judge) }
            let shown = result.gates.filter { $0.outcome == .fail || $0.outcome == .flag }
            if !shown.isEmpty {
                Panel("Gates that matter") { ForEach(shown) { GateRow(gate: $0) } }
            }
            if let plan = result.finalPlan { PlanTable(plan: plan, sizing: result.sizing) }
            Panel("Run") {
                line("Cost", String(format: "$%.3f", result.totalCostUSD))
                line("Validator drops", "\(result.validatorDrops)")
                line("Inputs hash", result.inputsHash)
                if !result.overriddenGates.isEmpty { line("Gate overrides used", result.overriddenGates.joined(separator: ", ")) }
                if let recheck = result.recheck {
                    Text("Price moved \(Fmt.price(recheck.priceAtSnapshot)) to \(Fmt.price(recheck.priceBeforeJudge)) before the verdict; levels and gates were recomputed\(recheck.rerunQuant ? " and the Quant re-ran" : "").")
                        .font(Theme.small).foregroundStyle(Theme.inkSoft)
                }
                if result.snapshot.session != MarketSession.regular.label {
                    Text("Market state: \(result.snapshot.session). Levels use the latest tradeable price.").font(Theme.small).foregroundStyle(Theme.inkSoft)
                }
            }
            Text("Research tool, not financial advice.").font(Theme.small).foregroundStyle(Theme.inkFaint)
        }
    }

    private func headline(_ verdict: Verdict, _ judge: JudgeOutput) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s12) {
            HStack(alignment: .center) {
                Text("\(VerdictStyle.arrow(verdict)) \(verdict.label)")
                    .font(Theme.display(40, weight: .medium))
                    .foregroundStyle(VerdictStyle.color(verdict))
                    .accessibilityLabel("Verdict \(verdict.label)")
                Spacer()
                SealStamp(size: 56)
            }
            HStack(spacing: Theme.Space.s16) {
                scoreFigure("Final", result.score.finalScore)
                scoreFigure("Judge", result.score.judgeScore)
                scoreFigure("Computed", result.score.computedScore)
            }
            if result.score.diverges {
                Text("The Judge's score and the computed score differ by more than 20 points.").font(Theme.small).foregroundStyle(Theme.loss)
            }
            if result.score.unanimous {
                Text("All five analysts agree. Consensus = crowded?").font(Theme.small).foregroundStyle(Theme.inkSoft)
            }
            Text(judge.decidingReason).font(Theme.body).foregroundStyle(Theme.ink)
            ForEach(result.enforcementNotes, id: \.self) { Text($0).font(Theme.small).foregroundStyle(Theme.loss) }
        }
    }

    private var incomplete: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            Text("No verdict").font(Theme.display(32, weight: .medium)).foregroundStyle(Theme.ink)
            Text(result.abortReason ?? "The run did not finish.").font(Theme.body).foregroundStyle(Theme.loss)
            Text("Partial results are saved. Nothing here is a trade signal.").font(Theme.small).foregroundStyle(Theme.inkFaint)
        }
    }

    private func scenarioSection(_ scenarios: [ScenarioResult]) -> some View {
        let viable = scenarios.filter(\.viable)
        return Panel("Scenarios") {
            Text(viable.isEmpty ? "Not viable in any scenario." : "Viable in: " + viable.map { $0.mode.displayName }.joined(separator: ", ") + ".")
                .font(Theme.body).foregroundStyle(Theme.ink)
            ForEach(scenarios) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.mode.displayName).font(Theme.body).foregroundStyle(Theme.ink)
                        Spacer()
                        if let score = item.score { Text("\(score)").font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft) }
                        Chip(text: item.verdict.label, color: VerdictStyle.color(item.verdict))
                    }
                    Text(item.reason).font(Theme.small).foregroundStyle(Theme.inkSoft)
                    if !item.failedGates.isEmpty {
                        Text("Blocked by: " + item.failedGates.joined(separator: ", ")).font(Theme.small).foregroundStyle(Theme.loss)
                    }
                }
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
            }
        }
    }

    private func positionSection(_ review: PositionReview) -> some View {
        Panel("Your position") {
            HStack {
                Text(review.action.label).font(Theme.display(28, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(Fmt.price(review.math.shares)) sh at \(Fmt.price(review.math.avgCost))").font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
            }
            Text(review.reason).font(Theme.body).foregroundStyle(Theme.ink)
            ForEach(review.notes, id: \.self) { Text($0).font(Theme.small).foregroundStyle(Theme.loss) }
            line("Market value", Fmt.price(review.math.marketValue))
            HStack {
                Text("Unrealised P&L").font(Theme.small).foregroundStyle(Theme.inkSoft)
                Spacer()
                Text("\(Fmt.price(review.math.pnl))  (\(Fmt.percent(review.math.pnlPercent)))").font(Theme.small).monospacedDigit()
                    .foregroundStyle(review.math.pnl >= 0 ? Theme.gain : Theme.loss)
            }
            if let weight = review.math.weightPercent { line("Share of account", "\(Fmt.price(weight))%") }
            line("Average if you doubled up now", Fmt.price(review.math.avgAfterDoubling))
        }
    }

    @ViewBuilder
    private func judgeSections(_ judge: JudgeOutput) -> some View {
        Panel("Argument quality") {
            line("Best argued", "\(name(judge.bestArgued.agent))")
            Text(judge.bestArgued.reason).font(Theme.small).foregroundStyle(Theme.inkSoft)
            line("Worst argued", "\(name(judge.worstArgued.agent))")
            Text(judge.worstArgued.reason).font(Theme.small).foregroundStyle(Theme.inkSoft)
        }
        Panel("What changes my mind") {
            ForEach(judge.whatChangesMyMind, id: \.self) { Text("• \($0)").font(Theme.small).foregroundStyle(Theme.ink) }
        }
        Panel("Dissent") {
            Text("\(name(judge.dissent.agent)): \(judge.dissent.view)").font(Theme.small).foregroundStyle(Theme.ink)
        }
    }

    private func name(_ raw: String) -> String { AgentID(rawValue: raw.lowercased())?.displayName ?? raw }

    private func scoreFigure(_ title: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabelText(title)
            Text(value.map(String.init) ?? Fmt.dash).font(Theme.display(24)).monospacedDigit().foregroundStyle(Theme.ink)
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).font(Theme.small).foregroundStyle(Theme.inkSoft)
            Spacer()
            Text(value).font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink)
        }
    }
}
