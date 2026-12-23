import Foundation
import Testing
@testable import Tribunal

private func income(_ year: Int, revenue: Double, gross: Double, op: Double, net: Double, interest: Double = 0, shares: Double = 100) -> FMPIncomeRow {
    FMPIncomeRow(date: "\(year)-12-31", period: "FY", fiscalYear: "\(year)", revenue: revenue, grossProfit: gross, operatingIncome: op,
                 netIncome: net, ebitda: nil, interestIncome: nil, interestExpense: interest, epsDiluted: nil,
                 depreciationAndAmortization: nil, weightedAverageShsOutDil: shares)
}

private func balance(_ year: Int, equity: Double) -> FMPBalanceRow {
    FMPBalanceRow(date: "\(year)-12-31", cashAndCashEquivalents: nil, shortTermInvestments: nil, cashAndShortTermInvestments: nil,
                  longTermInvestments: nil, totalCurrentAssets: nil, totalCurrentLiabilities: nil, totalAssets: nil, totalDebt: nil,
                  netDebt: nil, totalStockholdersEquity: equity)
}

private func cash(_ year: Int, net: Double, ocf: Double, fcf: Double) -> FMPCashFlowRow {
    FMPCashFlowRow(date: "\(year)-12-31", netIncome: net, operatingCashFlow: ocf, capitalExpenditure: nil, freeCashFlow: fcf,
                   stockBasedCompensation: nil, netCommonStockIssuance: nil)
}

@Suite struct QualityScreenTests {
    private let years = [2022, 2023, 2024, 2025, 2026]

    private func healthy() -> QualityScreen.Result {
        QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 200, interest: 10, shares: 100) },
            balance: years.map { balance($0, equity: 1000) },
            cash: years.map { cash($0, net: 200, ocf: 240, fcf: 180) }, sector: "Technology", industry: "Software"
        )
    }

    @Test func healthyCompanyPassesEverything() {
        let result = healthy()
        #expect(result.outcome == "pass")
        #expect(result.tests.count == 7)
    }

    @Test func lowRoeFails() {
        let result = QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 50) },
            balance: years.map { balance($0, equity: 1000) },
            cash: years.map { cash($0, net: 50, ocf: 60, fcf: 40) }, sector: nil, industry: nil
        )
        #expect(result.tests.first { $0.id == "qs.roe_avg" }?.status == .fail)
        #expect(result.outcome == "fail")
    }

    @Test func negativeCumulativeFreeCashFlowFails() {
        let result = QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 200) },
            balance: years.map { balance($0, equity: 1000) },
            cash: years.map { cash($0, net: 200, ocf: 240, fcf: -10) }, sector: nil, industry: nil
        )
        #expect(result.tests.first { $0.id == "qs.fcf_total" }?.status == .fail)
    }

    @Test func dilutionOverTwentyPercentFails() {
        let rows = zip(years, [100.0, 105, 115, 130, 150]).map { income($0, revenue: 1000, gross: 500, op: 300, net: 200, shares: $1) }
        let result = QualityScreen.evaluate(income: rows, balance: years.map { balance($0, equity: 1000) },
                                            cash: years.map { cash($0, net: 200, ocf: 240, fcf: 180) }, sector: nil, industry: nil)
        let test = result.tests.first { $0.id == "qs.dilution_pct" }
        #expect(test?.status == .fail)
        #expect(abs((test?.value ?? 0) - 50) < 0.001)
    }

    @Test func thinMarginsWithHighGrossMarginAndRecoveryAreExempt() {
        let nets: [Double] = [10, 20, 30, 50, 70] // oldest to newest, average 36 on revenue 1000 = 3.6%
        let rows = zip(years, nets).map { income($0, revenue: 1000, gross: 400, op: 100, net: $1) }
        let result = QualityScreen.evaluate(income: rows, balance: years.map { balance($0, equity: 400) },
                                            cash: years.map { cash($0, net: 36, ocf: 50, fcf: 30) }, sector: nil, industry: nil)
        #expect(result.tests.first { $0.id == "qs.net_margin_avg" }?.status == .exempt)
    }

    @Test func thinMarginsWithoutRecoveryFail() {
        let nets: [Double] = [70, 50, 30, 20, 10]
        let rows = zip(years, nets).map { income($0, revenue: 1000, gross: 400, op: 100, net: $1) }
        let result = QualityScreen.evaluate(income: rows, balance: years.map { balance($0, equity: 400) },
                                            cash: years.map { cash($0, net: 36, ocf: 50, fcf: 30) }, sector: nil, industry: nil)
        #expect(result.tests.first { $0.id == "qs.net_margin_avg" }?.status == .fail)
    }

    @Test func banksSkipInterestCoverage() {
        let result = QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 200, interest: 400) },
            balance: years.map { balance($0, equity: 1000) },
            cash: years.map { cash($0, net: 200, ocf: 240, fcf: 180) }, sector: "Financial Services", industry: "Banks - Regional"
        )
        #expect(result.tests.first { $0.id == "qs.interest_cover" }?.status == .notApplicable)
    }

    @Test func missingAnnualBalanceSheetLeavesRoeUnknown() {
        let result = QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 200) }, balance: nil,
            cash: years.map { cash($0, net: 200, ocf: 240, fcf: 180) }, sector: nil, industry: nil
        )
        #expect(result.tests.first { $0.id == "qs.roe_avg" }?.status == .unknown)
        #expect(result.outcome == "incomplete")
    }

    @Test func negativeEquityIsNotTreatedAsHighRoe() {
        let result = QualityScreen.evaluate(
            income: years.map { income($0, revenue: 1000, gross: 500, op: 300, net: 200) },
            balance: years.map { balance($0, equity: -500) },
            cash: years.map { cash($0, net: 200, ocf: 240, fcf: 180) }, sector: nil, industry: nil
        )
        #expect(result.tests.first { $0.id == "qs.roe_avg" }?.status == .unknown)
    }
}
