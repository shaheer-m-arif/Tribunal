import Foundation

/// Builds the deterministic snapshot, then adds the results of the user's algorithms as citable `algo.*` facts.
enum SnapshotAssembler {
    static func assemble(_ inputs: SnapshotInputs, algorithms: [AlgorithmSource], mode: TradeMode) async -> TickerSnapshot {
        var snapshot = SnapshotBuilder.build(inputs)
        guard !algorithms.isEmpty else { return snapshot }
        let input = AlgorithmInput(snapshot: snapshot, bars: inputs.daily.value, mode: mode)
        var results: [AlgorithmResult] = []
        var seen: Set<String> = []
        for source in algorithms {
            var result = await AlgorithmRunner.run(source, input: input)
            if !seen.insert(result.id).inserted {
                result.error = "Another algorithm already uses the id \"\(result.id)\"."
                result.outcome = .flag
            } else {
                snapshot.facts += result.facts(asOf: inputs.now)
            }
            results.append(result)
        }
        snapshot.algorithms = results
        return snapshot
    }
}
