import SwiftData
import SwiftUI

struct RunView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: RunModel

    init(request: RunRequest) {
        _model = State(initialValue: RunModel(request: request))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s16) {
                if let failure = model.failure { ErrorBanner(messages: [failure]) }
                ForEach(model.warnings, id: \.self) { Text($0).font(Theme.small).foregroundStyle(Theme.inkSoft) }
                costMeter
                if let snapshot = model.snapshot, model.result == nil { liveHeader(snapshot) }
                ForEach(model.panel) { agent in
                    AgentCard(agent: agent, state: model.agents[agent], snapshot: model.snapshot, rebuttal: model.rebuttals[agent])
                }
                if model.judgeRunning {
                    HStack { ProgressView().controlSize(.small); Text("The Judge deliberates").font(Theme.small).foregroundStyle(Theme.inkSoft) }
                }
                if let result = model.result {
                    VerdictCard(result: result)
                }
                if model.isRunning {
                    Button("Stop run") { model.cancel() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(Theme.Space.s16)
        }
        .background(Theme.paper)
        .navigationTitle("\(model.request.symbol) · Tribunal")
        .navigationBarTitleDisplayMode(.inline)
        .task { model.start(environment: environment, context: context) }
        .onChange(of: scenePhase) { _, phase in
            // A run continues while foregrounded. If backgrounded, it stops cleanly and keeps partial results.
            if phase == .background, model.isRunning { model.cancel() }
        }
    }

    private var costMeter: some View {
        HStack {
            LabelText(model.isRunning ? model.phase : "Finished")
            Spacer()
            Text(String(format: "$%.3f of $%.2f budget", model.cost, model.budget.perRunUSD))
                .font(Theme.small).monospacedDigit().foregroundStyle(model.cost > model.budget.perRunUSD ? Theme.loss : Theme.inkSoft)
        }
        .padding(.bottom, Theme.Space.s8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    private func liveHeader(_ snapshot: TickerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(snapshot.symbol) \(Fmt.price(snapshot.price))").font(Theme.display(24)).monospacedDigit().foregroundStyle(Theme.ink)
            Text("Snapshot as of \(Fmt.clock(snapshot.priceAsOf)) · \(snapshot.session)").font(Theme.small).foregroundStyle(Theme.inkFaint)
            if let gate = model.preGates.first(where: { $0.gate == .employerPolicy && $0.outcome == .flag }) {
                Text(gate.detail).font(Theme.small).foregroundStyle(Theme.ink)
            }
        }
    }
}

/// A past run, read-only. Its data is labeled with its own timestamp and never reused for a new run.
struct StoredRunView: View {
    @Query private var runs: [Run]

    init(id: UUID) {
        _runs = Query(filter: #Predicate<Run> { $0.id == id })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s24) {
                if let run = runs.first, let result = run.result {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.symbol).font(Theme.display(28)).foregroundStyle(Theme.ink)
                        Text("Run \(result.startedAt.formatted(date: .abbreviated, time: .standard)) at \(Fmt.price(result.snapshot.price)). Frozen record.")
                            .font(Theme.small).foregroundStyle(Theme.inkFaint)
                    }
                    ForEach(result.analysts) { record in
                        AgentCard(agent: record.agent, state: .done(record), snapshot: result.snapshot,
                                  rebuttal: .some(result.rebuttals.first { $0.agent == record.agent }))
                    }
                    VerdictCard(result: result)
                } else {
                    Text("Run not found.").font(Theme.body).foregroundStyle(Theme.inkFaint)
                }
            }
            .padding(Theme.Space.s16)
        }
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
    }
}
