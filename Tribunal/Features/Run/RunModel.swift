import Foundation
import Observation
import SwiftData
import UIKit

@MainActor
@Observable
final class RunModel {
    enum AgentState: Equatable {
        case running
        case done(AgentRecord)
    }

    let request: RunRequest
    let runID = UUID()

    private(set) var phase = "Starting"
    private(set) var snapshot: TickerSnapshot?
    private(set) var preGates: [GateResult] = []
    private(set) var preSizing: Sizing?
    private(set) var agents: [AgentID: AgentState] = [:]
    private(set) var rebuttals: [AgentID: RebuttalRecord?] = [:]
    private(set) var judgeRunning = false
    private(set) var judge: JudgeOutput?
    private(set) var cost = 0.0
    private(set) var warnings: [String] = []
    private(set) var recheck: RecheckNote?
    private(set) var result: RunResult?
    private(set) var failure: String?
    private(set) var isRunning = false
    private(set) var budget: BudgetSettings = BudgetSettings()

    private var task: Task<Void, Never>?

    init(request: RunRequest) {
        self.request = request
    }

    var panel: [AgentID] { request.quick ? AgentID.quickAnalysts : AgentID.analysts }

    func start(environment: AppEnvironment, context: ModelContext) {
        guard task == nil else { return }
        isRunning = true
        let settings = environment.settings.data
        budget = settings.budget
        let spent = environment.spentToday(in: context)
        let config = RunConfig(runID: runID, symbol: request.symbol, mode: request.mode, quick: request.quick,
                               averagingDown: request.averagingDown, settings: settings, restricted: environment.restricted, holding: request.holding, survey: request.survey,
                               algorithms: environment.algorithms.enabledSources())
        let orchestrator: TribunalOrchestrator
        do {
            orchestrator = try environment.makeOrchestrator()
        } catch {
            failure = error.bannerMessage
            isRunning = false
            return
        }
        // Events are consumed in order on the main actor.
        let (stream, continuation) = AsyncStream.makeStream(of: RunEvent.self)
        let consumer = Task { @MainActor [weak self] in
            for await event in stream { self?.handle(event, context: context) }
        }
        task = Task { [weak self] in
            do {
                let result = try await orchestrator.run(
                    config: config, spentToday: spent,
                    onCost: { continuation.yield(.ledger($0)) },
                    onEvent: { continuation.yield($0) }
                )
                continuation.finish()
                await consumer.value
                self?.finish(result, context: context)
            } catch {
                continuation.finish()
                await consumer.value
                self?.fail(error)
            }
        }
    }

    /// Cancels the run. Partial results are kept and saved by the orchestrator's abort path.
    func cancel() {
        task?.cancel()
    }

    private func handle(_ event: RunEvent, context: ModelContext) {
        switch event {
        case .phase(let text): phase = text
        case .snapshot(let value): snapshot = value
        case .preGates(let gates, let sizing): preGates = gates; preSizing = sizing
        case .agentStarted(let agent): if agents[agent] == nil { agents[agent] = .running }
        case .agentFinished(let record): agents[record.agent] = .done(record)
        case .rebuttalStarted(let agent): if rebuttals[agent] == nil { rebuttals[agent] = .some(nil) }
        case .rebuttalFinished(let record): rebuttals[record.agent] = .some(record)
        case .recheck(let note): recheck = note
        case .judgeStarted: judgeRunning = true
        case .judgeFinished(let output): judgeRunning = false; judge = output
        case .cost(let value): cost += value
        case .ledger(let record): context.insert(CostEntry(record: record, runID: runID))
        case .warning(let text): warnings.append(text)
        }
    }

    private func finish(_ result: RunResult, context: ModelContext) {
        self.result = result
        isRunning = false
        task = nil
        let run = Run(result: result, latencySeconds: (result.finishedAt ?? Date()).timeIntervalSince(result.startedAt))
        context.insert(run)
        if let verdict = result.verdict {
            let symbol = result.symbol
            let descriptor = FetchDescriptor<WatchItem>(predicate: #Predicate { $0.symbol == symbol })
            if let item = try? context.fetch(descriptor).first {
                item.lastVerdict = verdict.rawValue
                item.lastVerdictAt = result.finishedAt
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        try? context.save()
    }

    private func fail(_ error: Error) {
        failure = error.bannerMessage
        isRunning = false
        task = nil
    }
}
