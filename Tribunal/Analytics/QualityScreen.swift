import Foundation

/// Seven hard quality tests with exemption B, adapted from the "quality-screen" skill in xbtlin/ai-berkshire (MIT).
/// The original uses 10-year ROE and 5-year averages from multiple sources; FMP gives this app five annual statements,
/// so every average here is over the available years (up to five) and the result says so. Exemption A (listed under
/// 10 years) needs an IPO date this app does not fetch, and exemption C (membership or platform models) is a judgment
/// about the business, so neither is applied. Pure: no I/O, no LLM.
enum QualityScreen {
    enum Status: String, Codable, Sendable { case pass, fail, exempt, notApplicable, unknown }

    struct Test: Codable, Sendable, Equatable {
        let id: String
        let name: String
        let status: Status
        let value: Double?
        let detail: String
    }

    struct Result: Codable, Sendable, Equatable {
        let tests: [Test]
        let yearsUsed: Int

        var failures: [Test] { tests.filter { $0.status == .fail } }
        var unknowns: [Test] { tests.filter { $0.status == .unknown } }
        /// pass: no failures and nothing unknown. fail: at least one failure. incomplete: no failures but missing data.
        var outcome: String {
            if !failures.isEmpty { return "fail" }
            return unknowns.isEmpty ? "pass" : "incomplete"
        }
    }

    static let minimumROE = 8.0
    static let minimumInterestCover = 2.0
    static let minimumGrossMargin = 15.0
    static let minimumCashConversion = 0.7
    static let minimumNetMargin = 5.0
    static let maximumDilution = 20.0

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func year(_ date: String) -> String { String(date.prefix(4)) }

    static func evaluate(
        income: [FMPIncomeRow], balance: [FMPBalanceRow]?, cash: [FMPCashFlowRow], sector: String?, industry: String?
    ) -> Result {
        let inc = income.sorted { $0.date > $1.date }
        let cf = cash.sorted { $0.date > $1.date }
        let bal = (balance ?? []).sorted { $0.date > $1.date }
        var tests: [Test] = []

        // 1. Average ROE: net income over year-end equity, years with positive equity only.
        var roes: [Double] = []
        for row in inc {
            guard let net = row.netIncome, let equity = bal.first(where: { year($0.date) == year(row.date) })?.totalStockholdersEquity, equity > 0 else { continue }
            roes.append(net / equity * 100)
        }
        if roes.count >= 3, let roe = mean(roes) {
            tests.append(Test(id: "qs.roe_avg", name: "Average ROE", status: roe >= minimumROE ? .pass : .fail, value: roe,
                              detail: String(format: "%.1f%% average over %d years; minimum is %.0f%%.", roe, roes.count, minimumROE)))
        } else {
            tests.append(Test(id: "qs.roe_avg", name: "Average ROE", status: .unknown, value: nil,
                              detail: "Needs at least 3 years with positive equity (annual balance sheets \(bal.isEmpty ? "unavailable" : "have \(roes.count) usable years"))."))
        }

        // 2. Cumulative free cash flow.
        let fcfs = cf.compactMap(\.freeCashFlow)
        if fcfs.count >= 3 {
            let total = fcfs.reduce(0, +)
            tests.append(Test(id: "qs.fcf_total", name: "Cumulative free cash flow", status: total > 0 ? .pass : .fail, value: total,
                              detail: "\(total > 0 ? "Positive" : "Negative") over \(fcfs.count) years."))
        } else {
            tests.append(Test(id: "qs.fcf_total", name: "Cumulative free cash flow", status: .unknown, value: nil, detail: "Fewer than 3 years of cash flow."))
        }

        // 3. Interest coverage (EBIT / interest expense). Not meaningful for banks and insurers.
        let lowered = ((industry ?? "") + " " + (sector ?? "")).lowercased()
        if lowered.contains("bank") || lowered.contains("insurance") {
            tests.append(Test(id: "qs.interest_cover", name: "Interest coverage", status: .notApplicable, value: nil, detail: "Not applicable to banks and insurers."))
        } else if let latest = inc.first, let ebit = latest.operatingIncome {
            let interest = abs(latest.interestExpense ?? 0)
            if interest == 0 {
                tests.append(Test(id: "qs.interest_cover", name: "Interest coverage", status: .pass, value: nil, detail: "No interest expense reported."))
            } else {
                let cover = ebit / interest
                tests.append(Test(id: "qs.interest_cover", name: "Interest coverage", status: cover >= minimumInterestCover ? .pass : .fail, value: cover,
                                  detail: String(format: "%.1fx in the latest year; minimum is %.0fx.", cover, minimumInterestCover)))
            }
        } else {
            tests.append(Test(id: "qs.interest_cover", name: "Interest coverage", status: .unknown, value: nil, detail: "Operating income unavailable."))
        }

        // 4. Gross margin.
        let grossMargins = inc.compactMap { row -> Double? in
            guard let revenue = row.revenue, revenue > 0, let gross = row.grossProfit else { return nil }
            return gross / revenue * 100
        }
        let grossAvg = mean(grossMargins)
        if grossMargins.count >= 3, let grossAvg {
            tests.append(Test(id: "qs.gross_margin_avg", name: "Gross margin", status: grossAvg >= minimumGrossMargin ? .pass : .fail, value: grossAvg,
                              detail: String(format: "%.1f%% average over %d years; minimum is %.0f%%.", grossAvg, grossMargins.count, minimumGrossMargin)))
        } else {
            tests.append(Test(id: "qs.gross_margin_avg", name: "Gross margin", status: .unknown, value: nil, detail: "Fewer than 3 years of gross profit."))
        }

        // 5. Cash conversion: operating cash flow over net income, years with positive earnings.
        let conversions = cf.compactMap { row -> Double? in
            guard let net = row.netIncome, net > 0, let ocf = row.operatingCashFlow else { return nil }
            return ocf / net
        }
        if conversions.count >= 3, let conversion = mean(conversions) {
            tests.append(Test(id: "qs.ocf_to_ni", name: "Cash conversion", status: conversion >= minimumCashConversion ? .pass : .fail, value: conversion,
                              detail: String(format: "%.2f average over %d profitable years; minimum is %.1f.", conversion, conversions.count, minimumCashConversion)))
        } else {
            tests.append(Test(id: "qs.ocf_to_ni", name: "Cash conversion", status: .unknown, value: nil, detail: "Fewer than 3 profitable years with cash flow data."))
        }

        // 6. Net margin, with exemption B (a high gross margin and a recovering net margin).
        let netMargins = inc.compactMap { row -> Double? in
            guard let revenue = row.revenue, revenue > 0, let net = row.netIncome else { return nil }
            return net / revenue * 100
        }
        if netMargins.count >= 3, let netAvg = mean(netMargins) {
            if netAvg >= minimumNetMargin {
                tests.append(Test(id: "qs.net_margin_avg", name: "Net margin", status: .pass, value: netAvg,
                                  detail: String(format: "%.1f%% average over %d years; minimum is %.0f%%.", netAvg, netMargins.count, minimumNetMargin)))
            } else {
                // netMargins is newest first.
                let recentTwo = Array(netMargins.prefix(2))
                let recovered = recentTwo.count == 2 && (recentTwo.allSatisfy { $0 >= minimumNetMargin } || recentTwo[0] > recentTwo[1])
                if let grossAvg, grossAvg > 30, recovered {
                    tests.append(Test(id: "qs.net_margin_avg", name: "Net margin", status: .exempt, value: netAvg,
                                      detail: String(format: "%.1f%% average is under %.0f%%, exempt: gross margin %.0f%% is over 30%% and the latest margin is recovering.", netAvg, minimumNetMargin, grossAvg)))
                } else {
                    tests.append(Test(id: "qs.net_margin_avg", name: "Net margin", status: .fail, value: netAvg,
                                      detail: String(format: "%.1f%% average over %d years; minimum is %.0f%%.", netAvg, netMargins.count, minimumNetMargin)))
                }
            }
        } else {
            tests.append(Test(id: "qs.net_margin_avg", name: "Net margin", status: .unknown, value: nil, detail: "Fewer than 3 years of net income."))
        }

        // 7. Share count growth across the available years.
        let shares = inc.compactMap { row -> (String, Double)? in
            guard let count = row.weightedAverageShsOutDil, count > 0 else { return nil }
            return (row.date, count)
        }
        if shares.count >= 3, let newest = shares.first?.1, let oldest = shares.last?.1 {
            let growth = (newest / oldest - 1) * 100
            tests.append(Test(id: "qs.dilution_pct", name: "Share count growth", status: growth <= maximumDilution ? .pass : .fail, value: growth,
                              detail: String(format: "%+.1f%% over %d years; maximum is %.0f%%.", growth, shares.count, maximumDilution)))
        } else {
            tests.append(Test(id: "qs.dilution_pct", name: "Share count growth", status: .unknown, value: nil, detail: "Fewer than 3 years of share counts."))
        }

        return Result(tests: tests, yearsUsed: inc.count)
    }
}
