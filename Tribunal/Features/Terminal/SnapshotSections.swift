import SwiftUI

/// Formats a snapshot fact for display.
enum FactFormat {
    static func text(_ fact: Fact) -> String {
        switch fact.value {
        case .text(let value): return value
        case .flag(let value): return value ? "yes" : "no"
        case .number(let number):
            let unit = fact.unit ?? ""
            switch unit {
            case "%": return String(format: "%.1f%%", number)
            case "x": return String(format: "%.2fx", number)
            default:
                if abs(number) >= 1_000_000 { return Fmt.compact(number) }
                if abs(number) >= 1000 { return String(format: "%.0f", number) }
                return String(format: abs(number) < 10 ? "%.2f" : "%.1f", number)
            }
        }
    }
}

/// Key stats grid: valuation, quality, technical, analyst consensus, with a target range bar.
struct StatsSection: View {
    let snapshot: TickerSnapshot

    private let groups: [(title: String, prefix: String)] = [
        ("Valuation", "val."), ("Quality", "qual."), ("Technical", "tech."), ("Analyst consensus", "an."), ("Earnings", "earn."), ("Halal screen", "halal."), ("Your algorithms", "algo."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s24) {
            targetBar
            ForEach(groups, id: \.prefix) { group in
                let facts = snapshot.facts.filter { $0.id.hasPrefix(group.prefix) }
                if !facts.isEmpty {
                    Panel(group.title) {
                        ForEach(facts, id: \.id) { fact in
                            HStack {
                                Text(fact.label).font(Theme.small).foregroundStyle(Theme.inkSoft)
                                Spacer(minLength: 8)
                                Text(FactFormat.text(fact)).font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink)
                            }
                            .padding(.vertical, 2)
                        }
                        if group.prefix == "halal." { ZoyaAttribution() }
                    }
                }
            }
            if let quality = snapshot.qualityScreen {
                Panel("Quality screen (up to \(quality.yearsUsed) years)") {
                    ForEach(quality.tests, id: \.id) { test in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(test.name).font(Theme.body).foregroundStyle(Theme.ink)
                                Spacer()
                                Chip(text: label(test.status), color: color(test.status))
                            }
                            Text(test.detail).font(Theme.small).foregroundStyle(Theme.inkSoft)
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
                    }
                    Text("Seven tests adapted from ai-berkshire (MIT), averaged over the years FMP provides. Exemptions A and C are not applied.")
                        .font(Theme.small).foregroundStyle(Theme.inkFaint)
                }
            }
            if !snapshot.unavailable.isEmpty {
                Panel("Unavailable") {
                    ForEach(snapshot.unavailable, id: \.block) { source in
                        Text("\(source.block): \(source.note ?? "not loaded")").font(Theme.small).foregroundStyle(Theme.inkFaint)
                    }
                }
            }
        }
    }

    private func label(_ status: QualityScreen.Status) -> String {
        switch status {
        case .pass: "PASS"
        case .fail: "FAIL"
        case .exempt: "EXEMPT"
        case .notApplicable: "N/A"
        case .unknown: "NO DATA"
        }
    }

    private func color(_ status: QualityScreen.Status) -> Color {
        switch status {
        case .pass: Theme.gain
        case .fail: Theme.loss
        default: Theme.inkSoft
        }
    }

    @ViewBuilder
    private var targetBar: some View {
        if let low = snapshot.fact("an.target_low"), let high = snapshot.fact("an.target_high"), high > low {
            Panel("Analyst target range") {
                TargetMarks(low: low, high: high, median: snapshot.fact("an.target_median"), price: snapshot.price)
                HStack {
                    Text("Low \(Fmt.price(low))")
                    Spacer()
                    if let median = snapshot.fact("an.target_median") { Text("Median \(Fmt.price(median))") }
                    Spacer()
                    Text("High \(Fmt.price(high))")
                }
                .font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
                Text("Price \(Fmt.price(snapshot.price)) (bold mark), median target (thin mark)").font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
        }
    }
}

/// 14-day news feed. Tapping opens an in-app Safari view.
struct NewsSection: View {
    let news: [NewsEntry]
    @State private var link: SafariLink?

    var body: some View {
        Panel("News, last 14 days") {
            if news.isEmpty {
                Text("No news in the last 14 days.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
            ForEach(Array(news.prefix(25).enumerated()), id: \.offset) { _, item in
                Button {
                    if let url = URL(string: item.url) { link = SafariLink(url: url) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(Theme.body).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text([item.publisher, item.date].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.small).foregroundStyle(Theme.inkFaint)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(item: $link) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}

/// Deterministic gates and sizing, shown before any AI is involved.
struct GatesSection: View {
    let gates: [GateResult]
    let sizing: Sizing?
    let plan: LevelPlan?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s24) {
            Panel("Gates") {
                ForEach(gates) { gate in GateRow(gate: gate) }
            }
            if let plan { PlanTable(plan: plan, sizing: sizing) }
        }
    }
}

struct GateRow: View {
    let gate: GateResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(gate.title).font(Theme.body).foregroundStyle(Theme.ink)
                Spacer()
                Chip(text: label, color: color)
            }
            Text(gate.detail).font(Theme.small).foregroundStyle(Theme.inkSoft)
            if gate.gate == .shariah && gate.outcome != .skipped { ZoyaAttribution() }
            if gate.overridden { Text("Override on: this gate is switched off in Settings.").font(Theme.small).foregroundStyle(Theme.inkFaint) }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    private var label: String {
        switch gate.outcome {
        case .pass: "PASS"
        case .flag: "FLAG"
        case .fail: "FAIL"
        case .skipped: "SKIPPED"
        }
    }

    private var color: Color {
        switch gate.outcome {
        case .pass: Theme.gain
        case .fail: Theme.loss
        case .flag, .skipped: Theme.inkSoft
        }
    }
}

/// Zoya's terms require this link next to their data.
struct ZoyaAttribution: View {
    var body: some View {
        if let url = URL(string: HalalLookup.attributionURL) {
            Link(HalalLookup.attributionText, destination: url).font(Theme.small).foregroundStyle(Theme.inkSoft)
        }
    }
}

/// Entry, stop, target and the sizing math.
struct PlanTable: View {
    let plan: LevelPlan
    let sizing: Sizing?

    var body: some View {
        Panel("Levels and sizing (\(plan.source))") {
            row("Entry", Fmt.price(plan.entry))
            row("Stop", Fmt.price(plan.stop))
            row("Target", Fmt.price(plan.target))
            row("Reward : risk", plan.rewardToRisk.map { String(format: "%.2f : 1", $0) } ?? Fmt.dash)
            if let sizing {
                row("Account", Fmt.price(sizing.accountValue))
                row("Risk", Fmt.price(sizing.riskDollars))
                row("Stop distance", String(format: "%.2f%%", sizing.distancePercent))
                row("Shares", "\(sizing.shares)")
                row("Position value", Fmt.price(sizing.positionValue))
                row("Of account", String(format: "%.1f%%", sizing.percentOfAccount))
                Text("Share count set by: \(sizing.limitedBy).").font(Theme.small).foregroundStyle(Theme.inkFaint)
            } else {
                Text("Add account value in Settings to see position sizing.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).font(Theme.small).foregroundStyle(Theme.inkSoft)
            Spacer()
            Text(value).font(Theme.body).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .padding(.vertical, 2)
    }
}

private struct TargetMarks: View {
    let low: Double
    let high: Double
    let median: Double?
    let price: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.rule).frame(height: 2)
                if let median {
                    Rectangle().fill(Theme.inkSoft).frame(width: 2, height: 14).offset(x: position(median, width))
                }
                Rectangle().fill(Theme.ink).frame(width: 3, height: 20).offset(x: position(price, width))
            }
            .frame(height: 20)
        }
        .frame(height: 20)
    }

    private func position(_ value: Double, _ width: CGFloat) -> CGFloat {
        width * CGFloat(min(1, max(0, (value - low) / (high - low))))
    }
}
