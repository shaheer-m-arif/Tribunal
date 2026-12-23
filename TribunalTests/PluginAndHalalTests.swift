import Foundation
import Testing
@testable import Tribunal

private let input = AlgorithmInput(
    symbol: "TEST", mode: "swing", price: 110, facts: [Fact(id: "tech.rsi14", label: "RSI", value: .number(75), unit: nil, asOf: Date())],
    bars: (0..<250).map { Bar(time: Date(timeIntervalSince1970: Double($0) * 86_400), open: 100, high: 101, low: 99, close: 100, volume: 1) }
)

private func source(_ code: String, canBlock: Bool = false) -> AlgorithmSource {
    AlgorithmSource(fileName: "t.js", code: code, canBlock: canBlock)
}

@Suite struct AlgorithmRunnerTests {
    @Test func returnsOutcomeMetricsAndFacts() async {
        let code = """
        const plugin = { id: "demo", name: "Demo" };
        function evaluate(i) { return { outcome: "flag", metrics: { rsi: i.facts["tech.rsi14"], sma: ta.sma(ta.closes(i.bars), 200), bad: NaN, "Bad Key": 1 } }; }
        """
        let result = await AlgorithmRunner.run(source(code), input: input)
        #expect(result.error == nil)
        #expect(result.outcome == .flag)
        #expect(result.metrics == [.init(key: "rsi", value: 75), .init(key: "sma", value: 100)])
        #expect(result.facts(asOf: Date()).map(\.id).contains("algo.demo.rsi"))
    }

    @Test(arguments: [
        "function evaluate() { return {outcome: 'pass'} }",
        "const plugin = {id: 'x'}; function evaluate() { return {outcome: 'buy'} }",
        "const plugin = {id: 'x'}; function evaluate() { throw new Error('boom') }",
        "const plugin = {id: 'x'}; function evaluate( {",
        "const plugin = {id: 'Not Valid'}; function evaluate() { return {outcome: 'pass'} }",
    ])
    func brokenScriptsReportAnError(code: String) async {
        let result = await AlgorithmRunner.run(source(code), input: input)
        #expect(result.error != nil)
        #expect(result.facts(asOf: Date()).isEmpty)
    }

    @Test func endlessLoopTimesOut() async {
        let result = await AlgorithmRunner.run(source("const plugin = {id: 'loop'}; function evaluate() { for (;;) {} }"), input: input)
        #expect(result.error == AlgorithmError.timedOut.localizedDescription)
    }

    @Test(arguments: AlgorithmStore.examples)
    func bundledExamplesRun(name: String) async throws {
        let code = try #require(AlgorithmStore.exampleCode(name))
        let result = await AlgorithmRunner.run(source(code), input: input)
        #expect(result.error == nil)
    }
}

@Suite struct ZoyaTests {
    private func decode(_ json: String) throws -> HalalReport? {
        try ZoyaClient.decode(Data(json.utf8), root: "basicCompliance")
    }

    @Test func decodesAReport() throws {
        let report = try decode(#"{"data":{"basicCompliance":{"report":{"name":"X","status":"COMPLIANT","reportDate":"2026-01-02T00:00:00Z","purificationRatio":0.1}}}}"#)
        #expect(report?.status == .compliant)
    }

    @Test func unknownStatusIsNeverCompliant() throws {
        #expect(try decode(#"{"data":{"basicCompliance":{"report":{"status":"SOMETHING_NEW"}}}}"#)?.status == .unrated)
    }

    @Test func missingReportIsNil() throws {
        #expect(try decode(#"{"data":{"basicCompliance":{"report":null}}}"#) == nil)
    }

    @Test func graphQLErrorsThrowEvenWithStatus200() {
        #expect(throws: ZoyaError.unauthorized) {
            try decode(#"{"data":null,"errors":[{"message":"Not Authorized","errorType":"Unauthorized"}]}"#)
        }
    }

    @Test func mapsNonUSSymbols() {
        #expect(ZoyaClient.zoyaSymbol("SHOP.TO") == "SHOP-CN")
        #expect(ZoyaClient.zoyaSymbol("AAPL") == "AAPL")
    }
}
