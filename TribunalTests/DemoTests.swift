import Foundation
import Testing
@testable import Tribunal

/// The demo is the first thing a newcomer sees, so it runs the whole pipeline here too.
@MainActor
struct DemoTests {
    @Test func demoRunsTheWholePipelineWithNothingDropped() async throws {
        let environment = AppEnvironment.demo()
        let config = RunConfig(runID: UUID(), symbol: DemoMarket.symbol, mode: .swing, quick: false, averagingDown: false,
                               settings: environment.settings.data, restricted: environment.restricted, survey: true,
                               algorithms: environment.algorithms.enabledSources())
        let result = try await environment.makeOrchestrator().run(config: config, spentToday: 0, onCost: { _ in }, onEvent: { _ in })

        #expect(result.status == .complete)
        #expect(result.verdict == .wait)
        #expect(result.validatorDrops == 0)
        #expect(result.analysts.allSatisfy { $0.status == .ok })
        #expect(result.rebuttals.count == 5)
        #expect(result.scenarios?.count == TradeMode.allCases.count)
        #expect(result.totalCostUSD == 0)
    }
}
