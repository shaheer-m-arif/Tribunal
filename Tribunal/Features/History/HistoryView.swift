import SwiftData
import SwiftUI

/// Past runs with the price at run time versus now (live), plus an honest scorecard by verdict.
struct HistoryView: View {
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: \Run.startedAt, order: .reverse) private var runs: [Run]
    @State private var prices: [String: Double] = [:]
    @State private var forward: [String: [Bar]] = [:]
    @State private var horizon = 5
    @State private var priceAsOf: Date?
    @State private var error: String?

    let openRun: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s24) {
                if let error { ErrorBanner(messages: [error]) }
                scorecard
                Panel("Runs") {
                    if runs.isEmpty { Text("No runs yet.").font(Theme.small).foregroundStyle(Theme.inkFaint) }
                    ForEach(runs) { run in
                        Button { openRun(run.id) } label: { row(run) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(Theme.Space.s16)
        }
        .background(Theme.paper)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: AppRoute.ruleLab) { Image(systemName: "testtube.2") }
                    .accessibilityLabel("Rule lab")
            }
        }
        .task(id: runs.count) { await refresh() }
        .refreshable { await refresh() }
    }

    private func change(_ run: Run) -> Double? {
        guard let now = prices[run.symbol], run.priceAtRun > 0 else { return nil }
        return (now / run.priceAtRun - 1) * 100
    }

    private func row(_ run: Run) -> some View {
        LedgerRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(run.symbol).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("\(run.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(String(format: "$%.2f", run.costUSD))")
                    .font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
        } trailing: {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    if let score = run.finalScore { Text("\(score)").font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft) }
                    VerdictBadge(verdict: run.verdict)
                }
                if let g = grade(run) {
                    Text("\(horizon)d \(Fmt.percent(g.returnPercent))\(g.result.map { " · \($0.rawValue)" } ?? "")\(touchText(g.firstTouch))")
                        .font(Theme.small).monospacedDigit().foregroundStyle(Theme.inkSoft)
                }
                let move = change(run)
                Text("\(Fmt.price(run.priceAtRun)) → \(Fmt.price(prices[run.symbol]))  \(Theme.arrow(move)) \(Fmt.percent(move))")
                    .font(Theme.small).monospacedDigit().foregroundStyle(Theme.direction(move))
            }
        }
    }

    private func grade(_ run: Run) -> OutcomeGrader.Grade? {
        guard let raw = run.verdict, let verdict = Verdict(rawValue: raw), let bars = forward[run.symbol] else { return nil }
        let plan = run.result?.finalPlan
        return OutcomeGrader.grade(
            verdict: verdict, runPrice: run.priceAtRun, plan: plan,
            forward: OutcomeGrader.forwardBars(bars, after: run.startedAt), horizon: horizon
        )
    }

    private func touchText(_ touch: OutcomeGrader.FirstTouch?) -> String {
        switch touch {
        case .target: " · target first"
        case .stop: " · stop first"
        case .ambiguousStop: " · both in one day, counted as stop"
        case .neither, nil: ""
        }
    }

    private var scorecard: some View {
        Panel("Scorecard") {
            Picker("Horizon", selection: $horizon) {
                ForEach(OutcomeGrader.horizons, id: \.self) { Text("\($0)d").tag($0) }
            }
            .pickerStyle(.segmented)

            let groups: [(String, [String])] = [("GO", ["GO", "GO_HALF"]), ("WAIT", ["WAIT"]), ("NO-GO", ["NO_GO"])]
            ForEach(groups, id: \.0) { name, verdicts in
                let grades = runs.filter { verdicts.contains($0.verdict ?? "") }.compactMap(grade)
                let summary = OutcomeGrader.summarize(grades)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(name).font(Theme.body).foregroundStyle(Theme.ink)
                        Spacer()
                        if grades.isEmpty {
                            Text("no graded runs").font(Theme.small).foregroundStyle(Theme.inkFaint)
                        } else if let average = summary.averageReturn {
                            Text("\(grades.count) runs · avg \(Theme.arrow(average)) \(Fmt.percent(average))")
                                .font(Theme.small).monospacedDigit().foregroundStyle(Theme.direction(average))
                        }
                    }
                    if name != "WAIT", summary.graded > 0 {
                        Text("\(summary.hits) hit · \(summary.misses) miss · \(summary.neutrals) neutral\(summary.hitRate.map { String(format: " · hit rate %.0f%%", $0) } ?? "") (\(summary.reading))")
                            .font(Theme.small).foregroundStyle(Theme.inkSoft)
                    }
                }
                .padding(.vertical, 4)
            }
            Text("A GO is a hit if the stock closed more than 2% higher after the chosen days, a miss if more than 2% lower. A NO-GO is a hit if it fell more than 2%. Within 2% is neutral. WAIT makes no directional claim. Runs without enough trading days since they were made are left out. Under 10 graded runs says nothing, under 30 is a hint.")
                .font(Theme.small).foregroundStyle(Theme.inkFaint)
            if let priceAsOf { Text("Prices as of \(Fmt.clock(priceAsOf))").font(Theme.small).foregroundStyle(Theme.inkFaint) }
        }
    }

    private func refresh() async {
        let symbols = Set(runs.map(\.symbol))
        var next: [String: Double] = [:]
        var bars: [String: [Bar]] = [:]
        var failures: [String] = []
        for symbol in symbols {
            do { next[symbol] = try await environment.fmp.quote(symbol).value.price } catch { failures.append("\(symbol): \(error.bannerMessage)") }
            do { bars[symbol] = try await environment.fmp.dailyBars(symbol).value } catch { failures.append("\(symbol) bars: \(error.bannerMessage)") }
        }
        prices = next
        forward = bars
        priceAsOf = Date()
        error = failures.first
    }
}
