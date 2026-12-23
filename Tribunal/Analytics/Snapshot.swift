import CryptoKit
import Foundation

struct NewsEntry: Codable, Sendable, Equatable {
    let title: String
    let publisher: String?
    let date: String
    let url: String
    let snippet: String?
}

struct GradeEntry: Codable, Sendable, Equatable {
    let date: String
    let firm: String?
    let action: String?
    let from: String?
    let to: String?
}

struct InsiderEntry: Codable, Sendable, Equatable {
    let date: String
    let name: String?
    let role: String?
    let type: String?
    let shares: Double?
    let price: Double?
}

struct EarningsEntry: Codable, Sendable, Equatable {
    let date: String
    let epsActual: Double?
    let epsEstimated: Double?
}

struct SourceStatus: Codable, Sendable, Equatable {
    let block: String
    let fetchedAt: Date?
    let ok: Bool
    let note: String?
}

/// The immutable snapshot every agent sees. Built fresh for every run; never reused (DESIGN.md §6).
/// Every numeric field is a `Fact` with a stable ID that agents cite.
struct TickerSnapshot: Codable, Sendable, Equatable {
    let symbol: String
    let companyName: String?
    let exchange: String?
    let sector: String?
    let industry: String?
    let currency: String?
    let createdAt: Date
    let session: String
    let price: Double
    let priceAsOf: Date
    let atr: Double?
    let high52: Double?
    let low52: Double?
    var facts: [Fact]
    let supports: [Level]
    let resistances: [Level]
    let plan: LevelPlan?
    let news: [NewsEntry]
    let grades: [GradeEntry]
    let insiders: [InsiderEntry]
    let earnings: [EarningsEntry]
    let sources: [SourceStatus]
    /// Zoya's answer. Nil on stored runs made before Zoya.
    var halal: HalalLookup? = nil
    /// Results of the user's algorithms. Nil when none are enabled.
    var algorithms: [AlgorithmResult]? = nil
    /// Seven-test quality screen over the available annual statements. Nil on stored runs made before it existed.
    let qualityScreen: QualityScreen.Result?

    func fact(_ id: String) -> Double? {
        facts.first { $0.id == id }?.number
    }

    var factIDs: Set<String> { Set(facts.map(\.id)) }
    var newsURLs: Set<String> { Set(news.map(\.url)) }

    /// Blocks that failed to load but were optional; agents are told they are missing.
    var unavailable: [SourceStatus] { sources.filter { !$0.ok } }
}

/// Everything fetched live for one run. Required blocks are non-optional; optional blocks carry their failure.
struct SnapshotInputs: Sendable {
    let symbol: String
    let now: Date
    let session: MarketSession
    let quote: Stamped<FMPQuote>
    let profile: Stamped<FMPProfile>
    let daily: Stamped<[Bar]>
    let intraday: Stamped<[Bar]>
    let earnings: Stamped<[FMPEarningsRow]>
    let incomeAnnual: Stamped<[FMPIncomeRow]>
    let incomeQuarterly: Stamped<[FMPIncomeRow]>
    let balanceQuarterly: Stamped<[FMPBalanceRow]>
    let balanceAnnual: Stamped<[FMPBalanceRow]>?
    let cashAnnual: Stamped<[FMPCashFlowRow]>
    let cashQuarterly: Stamped<[FMPCashFlowRow]>
    let keyMetrics: Stamped<FMPKeyMetricsTTM>
    let ratios: Stamped<FMPRatiosTTM>
    let priceTarget: Stamped<FMPPriceTarget>
    let news: Stamped<[FMPNewsItem]>
    let grades: Stamped<[FMPGrade]>?
    let gradeCounts: Stamped<[FMPGradeCounts]>?
    let estimates: Stamped<[FMPEstimate]>?
    let insiders: Stamped<[FMPInsiderTrade]>?
    let sectorPE: Stamped<Double?>?
    let spyDaily: Stamped<[Bar]>?
    /// Optional block name -> failure message.
    let optionalFailures: [String: String]
    var halal: HalalLookup = .notConfigured
}

enum SnapshotBuilder {
    static func build(_ input: SnapshotInputs) -> TickerSnapshot {
        let q = input.quote.value
        let p = input.profile.value
        let now = input.now
        let price = q.price
        var f = FactBuilder()
        let qAt = input.quote.fetchedAt

        // Daily series with today's live quote folded in, so indicators describe the price we would actually trade.
        var daily = input.daily.value
        let today = ExchangeTime.calendar.startOfDay(for: now)
        if let last = daily.last {
            let lastDay = ExchangeTime.calendar.startOfDay(for: last.time)
            if lastDay == today {
                daily[daily.count - 1] = Bar(time: last.time, open: last.open, high: max(last.high, price),
                                             low: min(last.low, price), close: price, volume: max(last.volume, q.volume ?? 0))
            } else if input.session == .regular {
                daily.append(Bar(time: today, open: q.open ?? price, high: q.dayHigh ?? price, low: q.dayLow ?? price,
                                 close: price, volume: q.volume ?? 0))
            }
        }
        let closes = daily.map(\.close)
        let dAt = input.daily.fetchedAt

        // Meta and price.
        f.text("meta.sector", "Sector", p.sector, asOf: input.profile.fetchedAt)
        f.text("meta.industry", "Industry", p.industry, asOf: input.profile.fetchedAt)
        f.text("meta.exchange", "Exchange", p.exchange ?? q.exchange, asOf: input.profile.fetchedAt)
        f.text("meta.currency", "Currency", p.currency, asOf: input.profile.fetchedAt)
        f.text("px.session", "Market session", input.session.label, asOf: qAt)
        f.number("px.last", "Last price", price, asOf: qAt)
        f.number("px.change_pct", "Change today", q.changePercentage, unit: "%", asOf: qAt)
        f.number("px.prev_close", "Previous close", q.previousClose, asOf: qAt)
        f.number("px.open", "Open", q.open, asOf: qAt)
        f.number("px.day_high", "Day high", q.dayHigh, asOf: qAt)
        f.number("px.day_low", "Day low", q.dayLow, asOf: qAt)
        f.number("px.volume", "Volume", q.volume, asOf: qAt)
        f.number("px.avg_volume", "Average volume", p.averageVolume, asOf: input.profile.fetchedAt)
        let rvol = Indicators.relativeVolume(volume: q.volume, average: p.averageVolume)
        f.number("px.rel_volume", "Relative volume", rvol, unit: "x", asOf: qAt)
        f.number("px.market_cap", "Market cap", q.marketCap ?? p.marketCap, asOf: qAt)
        f.number("px.high_52w", "52-week high", q.yearHigh, asOf: qAt)
        f.number("px.low_52w", "52-week low", q.yearLow, asOf: qAt)
        if let high = q.yearHigh, high > 0 { f.number("px.dist_high_52w_pct", "Distance below 52w high", (price / high - 1) * 100, unit: "%", asOf: qAt) }
        if let low = q.yearLow, low > 0 { f.number("px.dist_low_52w_pct", "Distance above 52w low", (price / low - 1) * 100, unit: "%", asOf: qAt) }
        f.number("px.gap_pct", "Gap vs previous close", Indicators.gapPercent(open: q.open, previousClose: q.previousClose), unit: "%", asOf: qAt)
        if let avg = p.averageVolume { f.number("liq.avg_dollar_volume", "Average dollar volume per day", avg * price, asOf: input.profile.fetchedAt) }

        // Technicals.
        func last(_ series: [Double?]) -> Double? { series.last ?? nil }
        let sma20 = last(Indicators.sma(closes, 20)), sma50 = last(Indicators.sma(closes, 50)), sma200 = last(Indicators.sma(closes, 200))
        f.number("tech.sma20", "SMA 20", sma20, asOf: dAt)
        f.number("tech.sma50", "SMA 50", sma50, asOf: dAt)
        f.number("tech.sma200", "SMA 200", sma200, asOf: dAt)
        f.number("tech.ema9", "EMA 9", last(Indicators.ema(closes, 9)), asOf: dAt)
        f.number("tech.ema21", "EMA 21", last(Indicators.ema(closes, 21)), asOf: dAt)
        if let sma50 { f.number("tech.price_vs_sma50_pct", "Price vs SMA 50", (price / sma50 - 1) * 100, unit: "%", asOf: dAt) }
        if let sma200 { f.number("tech.price_vs_sma200_pct", "Price vs SMA 200", (price / sma200 - 1) * 100, unit: "%", asOf: dAt) }
        f.number("tech.rsi14", "RSI 14", last(Indicators.rsi(closes)), asOf: dAt)
        if let stage = TrendStage.reading(daily) {
            f.text("tech.phase", "Trend phase", stage.phase.rawValue, asOf: dAt)
            f.number("tech.template_passed", "Trend Template criteria passed (of 7, price only)", Double(stage.templatePassed), asOf: dAt)
        }
        if let spy = input.spyDaily?.value {
            if let market = TrendStage.reading(spy) { f.text("mkt.spy_phase", "SPY trend phase", market.phase.rawValue, asOf: input.spyDaily?.fetchedAt ?? dAt) }
            f.number("tech.rs63_vs_spy_pct", "63-day return minus SPY's (points)", TrendStage.relativeStrength63(asset: daily, market: spy), unit: "%", asOf: dAt)
        }
        let macd = Indicators.macd(closes)
        f.number("tech.macd", "MACD line", last(macd.macd), asOf: dAt)
        f.number("tech.macd_signal", "MACD signal", last(macd.signal), asOf: dAt)
        f.number("tech.macd_hist", "MACD histogram", last(macd.histogram), asOf: dAt)
        let atr = last(Indicators.atr(daily))
        f.number("tech.atr14", "ATR 14", atr, asOf: dAt)
        if let atr, price > 0 { f.number("tech.atr14_pct", "ATR 14 as percent of price", atr / price * 100, unit: "%", asOf: dAt) }
        let bands = Indicators.bollinger(closes)
        let bbUpper = last(bands.upper), bbLower = last(bands.lower)
        f.number("tech.bb_upper", "Bollinger upper", bbUpper, asOf: dAt)
        f.number("tech.bb_mid", "Bollinger middle", last(bands.middle), asOf: dAt)
        f.number("tech.bb_lower", "Bollinger lower", bbLower, asOf: dAt)
        if let bbUpper, let bbLower, bbUpper > bbLower { f.number("tech.bb_pct_b", "Bollinger %B", (price - bbLower) / (bbUpper - bbLower), asOf: dAt) }
        let intraday = input.intraday.value
        let latestDay = intraday.last.map { ExchangeTime.calendar.startOfDay(for: $0.time) }
        let sessionBars = intraday.filter { ExchangeTime.calendar.startOfDay(for: $0.time) == latestDay }
        f.number("tech.vwap", "VWAP (latest session)", last(Indicators.vwap(sessionBars)), asOf: input.intraday.fetchedAt)
        f.number("tech.realized_vol20", "Realized volatility 20d", Indicators.realizedVolatility(closes, window: 20), unit: "%", asOf: dAt)
        f.number("tech.realized_vol60", "Realized volatility 60d", Indicators.realizedVolatility(closes, window: 60), unit: "%", asOf: dAt)
        f.number("tech.max_drawdown_1y", "Max drawdown 1y", Indicators.maxDrawdown(closes), unit: "%", asOf: dAt)
        f.number("tech.ret_1m", "Return 1 month", Indicators.returnOver(closes, bars: 21), unit: "%", asOf: dAt)
        f.number("tech.ret_3m", "Return 3 months", Indicators.returnOver(closes, bars: 63), unit: "%", asOf: dAt)
        f.number("tech.ret_6m", "Return 6 months", Indicators.returnOver(closes, bars: 126), unit: "%", asOf: dAt)
        if daily.count >= 20 {
            let high20 = daily.suffix(20).map(\.high).max() ?? price
            if high20 > 0 { f.number("tech.dist_high_20d_pct", "Distance below 20d high", (price / high20 - 1) * 100, unit: "%", asOf: dAt) }
        }
        let beta = input.spyDaily.flatMap { Indicators.beta(asset: daily, market: $0.value) } ?? p.beta
        f.number("tech.beta_spy", "Beta vs SPY", beta, asOf: input.spyDaily?.fetchedAt ?? input.profile.fetchedAt)

        // Support and resistance.
        let levels = Levels.compute(daily: daily, atr: atr)
        for (i, level) in levels.support.enumerated() {
            f.number("lvl.support\(i + 1)", "Support \(i + 1)", level.price, asOf: dAt)
            f.number("lvl.support\(i + 1).strength", "Support \(i + 1) strength", Double(level.strength), asOf: dAt)
        }
        for (i, level) in levels.resistance.enumerated() {
            f.number("lvl.resistance\(i + 1)", "Resistance \(i + 1)", level.price, asOf: dAt)
            f.number("lvl.resistance\(i + 1).strength", "Resistance \(i + 1) strength", Double(level.strength), asOf: dAt)
        }

        // Fundamentals.
        let ttm = FundamentalsAnalytics.ttm(incomeQuarterly: input.incomeQuarterly.value, cashQuarterly: input.cashQuarterly.value)
        let finAt = input.incomeQuarterly.fetchedAt
        f.number("fin.revenue_ttm", "Revenue TTM", ttm.revenue, asOf: finAt)
        f.number("fin.net_income_ttm", "Net income TTM", ttm.netIncome, asOf: finAt)
        f.number("fin.ebitda_ttm", "EBITDA TTM", ttm.ebitda, asOf: finAt)
        f.number("fin.fcf_ttm", "Free cash flow TTM", ttm.freeCashFlow, asOf: input.cashQuarterly.fetchedAt)
        if let revenue = ttm.revenue, let prior = ttm.priorRevenue, prior > 0 {
            f.number("qual.rev_growth_yoy", "Revenue growth TTM vs prior TTM", (revenue / prior - 1) * 100, unit: "%", asOf: finAt)
        }
        let annual = input.incomeAnnual.value
        if annual.count >= 2 {
            f.number("fin.rev_cagr", "Revenue CAGR over \(annual.count - 1) years", FundamentalsAnalytics.cagr(newest: annual.first?.revenue, oldest: annual.last?.revenue, years: annual.count - 1), unit: "%", asOf: input.incomeAnnual.fetchedAt)
        }
        let balance = input.balanceQuarterly.value.first
        let balAt = input.balanceQuarterly.fetchedAt
        f.number("fin.total_debt", "Total debt", balance?.totalDebt, asOf: balAt)
        f.number("fin.net_debt", "Net debt", balance?.netDebt, asOf: balAt)
        f.number("fin.cash", "Cash and short-term investments", balance?.cashAndShortTermInvestments, asOf: balAt)

        let ratios = input.ratios.value, metrics = input.keyMetrics.value
        let ratiosAt = input.ratios.fetchedAt, metricsAt = input.keyMetrics.fetchedAt
        var pe = ratios.priceToEarningsRatioTTM
        if pe == nil || (pe ?? 0) <= 0, let eps = ttm.epsDiluted, eps > 0 { pe = price / eps }
        let positivePE = (pe ?? 0) > 0 ? pe : nil
        f.number("val.pe", "P/E (TTM)", positivePE, unit: "x", asOf: ratiosAt)
        let estimate = input.estimates.flatMap { FundamentalsAnalytics.nextFiscalYearEstimate($0.value, now: now) }
        var forwardPE: Double?
        if let eps = estimate?.epsAvg, eps > 0 { forwardPE = price / eps }
        f.number("val.pe_fwd", "Forward P/E (next fiscal year)", forwardPE, unit: "x", asOf: input.estimates?.fetchedAt ?? now)
        var epsGrowth: Double?
        if let next = estimate?.epsAvg, let current = annual.first?.epsDiluted, current > 0 { epsGrowth = (next / current - 1) * 100 }
        f.number("qual.eps_growth_next_fy", "Expected EPS growth, next fiscal year", epsGrowth, unit: "%", asOf: input.estimates?.fetchedAt ?? now)
        if let forwardPE, let epsGrowth, epsGrowth > 0 { f.number("val.peg", "PEG (forward P/E over EPS growth)", forwardPE / epsGrowth, asOf: now) }
        if let sectorPE = input.sectorPE?.value, sectorPE > 0 {
            f.number("val.sector_pe", "Sector median P/E", sectorPE, unit: "x", asOf: input.sectorPE?.fetchedAt ?? now)
            if let positivePE { f.number("val.pe_vs_sector_pct", "P/E premium to sector", (positivePE / sectorPE - 1) * 100, unit: "%", asOf: now) }
        }
        f.number("val.ev_ebitda", "EV/EBITDA", metrics.evToEBITDATTM ?? ratios.enterpriseValueMultipleTTM, unit: "x", asOf: metricsAt)
        f.number("val.p_fcf", "Price / free cash flow", (ratios.priceToFreeCashFlowRatioTTM ?? 0) > 0 ? ratios.priceToFreeCashFlowRatioTTM : nil, unit: "x", asOf: ratiosAt)
        f.number("val.p_s", "Price / sales", ratios.priceToSalesRatioTTM, unit: "x", asOf: ratiosAt)
        f.number("val.p_b", "Price / book", ratios.priceToBookRatioTTM, unit: "x", asOf: ratiosAt)
        if let y = metrics.freeCashFlowYieldTTM { f.number("val.fcf_yield", "Free cash flow yield", y * 100, unit: "%", asOf: metricsAt) }

        if let roic = metrics.returnOnInvestedCapitalTTM { f.number("qual.roic", "ROIC", roic * 100, unit: "%", asOf: metricsAt) }
        if let v = ratios.grossProfitMarginTTM { f.number("qual.gross_margin", "Gross margin TTM", v * 100, unit: "%", asOf: ratiosAt) }
        if let v = ratios.operatingProfitMarginTTM { f.number("qual.op_margin", "Operating margin TTM", v * 100, unit: "%", asOf: ratiosAt) }
        if let v = ratios.netProfitMarginTTM { f.number("qual.net_margin", "Net margin TTM", v * 100, unit: "%", asOf: ratiosAt) }
        f.number("qual.gross_margin_trend_pp", "Gross margin change over annual history", FundamentalsAnalytics.marginTrend(annual, numerator: \.grossProfit), unit: "pp", asOf: input.incomeAnnual.fetchedAt)
        f.number("qual.op_margin_trend_pp", "Operating margin change over annual history", FundamentalsAnalytics.marginTrend(annual, numerator: \.operatingIncome), unit: "pp", asOf: input.incomeAnnual.fetchedAt)
        f.number("qual.net_debt_ebitda", "Net debt / EBITDA", metrics.netDebtToEBITDATTM, unit: "x", asOf: metricsAt)
        if let ebit = ttm.operatingIncome, let interest = ttm.interestExpense, interest > 0 {
            f.number("qual.interest_coverage", "Interest coverage (operating income / interest expense)", ebit / interest, unit: "x", asOf: finAt)
        }
        if let fcf = ttm.freeCashFlow, let income = ttm.netIncome, income > 0 { f.number("qual.fcf_conversion", "FCF conversion (FCF / net income)", fcf / income, asOf: finAt) }
        f.number("qual.current_ratio", "Current ratio", metrics.currentRatioTTM, asOf: metricsAt)

        // Analysts.
        let target = input.priceTarget.value, targetAt = input.priceTarget.fetchedAt
        f.number("an.target_high", "Price target high", target.targetHigh, asOf: targetAt)
        f.number("an.target_low", "Price target low", target.targetLow, asOf: targetAt)
        f.number("an.target_median", "Price target median", target.targetMedian, asOf: targetAt)
        f.number("an.target_consensus", "Price target consensus", target.targetConsensus, asOf: targetAt)
        if let consensus = target.targetConsensus, price > 0 {
            f.number("an.target_vs_price_pct", "Consensus target vs price", (consensus / price - 1) * 100, unit: "%", asOf: targetAt)
            if let high = target.targetHigh, let low = target.targetLow, consensus > 0 {
                f.number("an.target_dispersion", "Target dispersion ((high - low) / consensus)", (high - low) / consensus, asOf: targetAt)
            }
        }
        if let counts = input.gradeCounts?.value.first {
            let at = input.gradeCounts?.fetchedAt ?? now
            f.number("an.strong_buy", "Analysts: strong buy", counts.analystRatingsStrongBuy.map(Double.init), asOf: at)
            f.number("an.buy", "Analysts: buy", counts.analystRatingsBuy.map(Double.init), asOf: at)
            f.number("an.hold", "Analysts: hold", counts.analystRatingsHold.map(Double.init), asOf: at)
            f.number("an.sell", "Analysts: sell", counts.analystRatingsSell.map(Double.init), asOf: at)
            f.number("an.strong_sell", "Analysts: strong sell", counts.analystRatingsStrongSell.map(Double.init), asOf: at)
        }
        let cutoff30 = ExchangeTime.calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let recentGrades = (input.grades?.value ?? []).filter { grade in
            guard let date = ExchangeTime.parse(grade.date) else { return false }
            return date >= cutoff30
        }
        if input.grades != nil {
            let at = input.grades?.fetchedAt ?? now
            f.number("an.upgrades_30d", "Upgrades, last 30 days", Double(recentGrades.filter { $0.action?.lowercased() == "upgrade" }.count), asOf: at)
            f.number("an.downgrades_30d", "Downgrades, last 30 days", Double(recentGrades.filter { $0.action?.lowercased() == "downgrade" }.count), asOf: at)
        }
        f.number("an.eps_est_next_fy", "EPS estimate, next fiscal year", estimate?.epsAvg, asOf: input.estimates?.fetchedAt ?? now)
        if let est = estimate, let high = est.epsHigh, let low = est.epsLow, let avg = est.epsAvg, avg != 0 {
            f.number("an.eps_est_dispersion", "EPS estimate dispersion ((high - low) / avg)", (high - low) / abs(avg), asOf: input.estimates?.fetchedAt ?? now)
        }

        // Earnings.
        let summary = EarningsStats.summarize(rows: input.earnings.value, daily: input.daily.value)
        let earnAt = input.earnings.fetchedAt
        let nextEvent = EarningsSelector.next(from: input.earnings.value, now: now)
        if let nextEvent {
            f.text("earn.next_date", "Next earnings date", ExchangeTime.dayString(nextEvent.date), asOf: earnAt)
            f.number("earn.days_to", "Days to next earnings", Double(ExchangeTime.daysBetween(now, nextEvent.date)), asOf: earnAt)
            f.number("earn.eps_estimate", "EPS estimate for next report", nextEvent.epsEstimated, asOf: earnAt)
        }
        f.number("earn.expected_move_pct", "Average absolute price move around the last reports", summary.expectedMovePercent, unit: "%", asOf: earnAt)
        f.number("earn.surprise_avg", "Average EPS surprise", summary.averageSurprisePercent, unit: "%", asOf: earnAt)
        f.number("earn.last_surprise_pct", "Last EPS surprise", summary.lastSurprisePercent, unit: "%", asOf: earnAt)
        f.number("earn.beats", "Quarters that beat the estimate", Double(summary.beats), asOf: earnAt)
        f.number("earn.quarters", "Reported quarters counted", Double(summary.quartersCounted), asOf: earnAt)

        // Insiders.
        let insiderRows = input.insiders?.value ?? []
        if input.insiders != nil {
            let at = input.insiders?.fetchedAt ?? now
            let buys = insiderRows.filter { ($0.transactionType ?? "").hasPrefix("P") }
            let sells = insiderRows.filter { ($0.transactionType ?? "").hasPrefix("S") }
            func value(_ rows: [FMPInsiderTrade]) -> Double { rows.reduce(0) { $0 + ($1.securitiesTransacted ?? 0) * ($1.price ?? 0) } }
            f.number("own.insider_buys_90d", "Insider purchases, last 90 days (count)", Double(buys.count), asOf: at)
            f.number("own.insider_sells_90d", "Insider sales, last 90 days (count)", Double(sells.count), asOf: at)
            f.number("own.insider_buy_value_90d", "Insider purchase value, last 90 days", value(buys), asOf: at)
            f.number("own.insider_sell_value_90d", "Insider sale value, last 90 days", value(sells), asOf: at)
        }

        for fact in input.halal.facts(asOf: now) { f.append(fact) }

        // Quality screen (ai-berkshire method) over the annual statements.
        let quality = QualityScreen.evaluate(
            income: input.incomeAnnual.value, balance: input.balanceAnnual?.value, cash: input.cashAnnual.value,
            sector: p.sector, industry: p.industry
        )
        for test in quality.tests {
            if let value = test.value {
                let unit: String? = switch test.id {
                case "qs.roe_avg", "qs.gross_margin_avg", "qs.net_margin_avg", "qs.dilution_pct": "%"
                case "qs.interest_cover": "x"
                default: nil
                }
                f.number(test.id, test.name, value, unit: unit, asOf: input.incomeAnnual.fetchedAt)
            }
        }
        f.text("qs.result", "Quality screen result", quality.outcome, asOf: input.incomeAnnual.fetchedAt)

        // Entries for the prompt payload.
        let newsEntries = input.news.value.prefix(20).map {
            NewsEntry(title: $0.title, publisher: $0.publisher ?? $0.site, date: $0.publishedDate, url: $0.url,
                      snippet: $0.text.map { String($0.prefix(200)) })
        }
        let gradeEntries = recentGrades.prefix(12).map {
            GradeEntry(date: $0.date, firm: $0.gradingCompany, action: $0.action, from: $0.previousGrade, to: $0.newGrade)
        }
        let insiderEntries = insiderRows
            .sorted { ($0.securitiesTransacted ?? 0) * ($0.price ?? 0) > ($1.securitiesTransacted ?? 0) * ($1.price ?? 0) }
            .prefix(10)
            .map {
                InsiderEntry(date: $0.transactionDate ?? $0.filingDate ?? "", name: $0.reportingName, role: $0.typeOfOwner,
                             type: $0.transactionType, shares: $0.securitiesTransacted, price: $0.price)
            }
        let earningsEntries = input.earnings.value.sorted { $0.date > $1.date }.prefix(10)
            .map { EarningsEntry(date: $0.date, epsActual: $0.epsActual, epsEstimated: $0.epsEstimated) }

        var sources: [SourceStatus] = [
            SourceStatus(block: "Quote", fetchedAt: input.quote.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "Profile", fetchedAt: input.profile.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "Daily OHLCV", fetchedAt: input.daily.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "Intraday 5m", fetchedAt: input.intraday.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "Fundamentals", fetchedAt: input.incomeQuarterly.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "Analyst targets", fetchedAt: input.priceTarget.fetchedAt, ok: true, note: nil),
            SourceStatus(block: "News", fetchedAt: input.news.fetchedAt, ok: true, note: nil),
        ]
        for (block, message) in input.optionalFailures.sorted(by: { $0.key < $1.key }) {
            sources.append(SourceStatus(block: block, fetchedAt: nil, ok: false, note: message))
        }
        sources.append(SourceStatus(block: "Institutional holders", fetchedAt: nil, ok: false, note: "Not fetched: 13F data is outside this app's plan."))
        sources.append(SourceStatus(block: "Short interest", fetchedAt: nil, ok: false, note: "Not fetched: not available from the endpoints this app uses."))

        let plan = LevelPlanner.plan(price: price, atr: atr, supports: levels.support, resistances: levels.resistance, high52: q.yearHigh)

        return TickerSnapshot(
            symbol: input.symbol, companyName: p.companyName ?? q.name, exchange: p.exchange ?? q.exchange,
            sector: p.sector, industry: p.industry, currency: p.currency, createdAt: now,
            session: input.session.label, price: price, priceAsOf: qAt, atr: atr, high52: q.yearHigh, low52: q.yearLow,
            facts: f.facts, supports: levels.support, resistances: levels.resistance, plan: plan,
            news: Array(newsEntries), grades: Array(gradeEntries), insiders: Array(insiderEntries),
            earnings: Array(earningsEntries), sources: sources, halal: input.halal, qualityScreen: quality
        )
    }
}

// MARK: - Agent payload

enum SnapshotPayload {
    /// Compact, deterministic JSON the agents read. Numbers are rounded so the prompt stays small.
    static func json(_ snapshot: TickerSnapshot) -> String {
        var facts: [String: Any] = [:]
        for fact in snapshot.facts {
            switch fact.value {
            case .number(let v): facts[fact.id] = rounded(v)
            case .text(let s): facts[fact.id] = s
            case .flag(let b): facts[fact.id] = b
            }
        }
        var root: [String: Any] = [
            "symbol": snapshot.symbol,
            "company": snapshot.companyName ?? "",
            "as_of": ISO8601DateFormatter().string(from: snapshot.createdAt),
            "facts": facts,
            "levels": [
                "support": snapshot.supports.map { ["price": rounded($0.price), "strength": $0.strength] },
                "resistance": snapshot.resistances.map { ["price": rounded($0.price), "strength": $0.strength] },
            ],
            "news_last_14d": snapshot.news.map { ["title": $0.title, "publisher": $0.publisher ?? "", "date": $0.date, "url": $0.url, "snippet": $0.snippet ?? ""] },
            "analyst_actions_30d": snapshot.grades.map { ["date": $0.date, "firm": $0.firm ?? "", "action": $0.action ?? "", "from": $0.from ?? "", "to": $0.to ?? ""] },
            "insider_largest_90d": snapshot.insiders.map { ["date": $0.date, "name": $0.name ?? "", "role": $0.role ?? "", "type": $0.type ?? "", "shares": $0.shares ?? 0, "price": $0.price ?? 0] },
            "earnings_history": snapshot.earnings.map { ["date": $0.date, "eps_actual": $0.epsActual as Any? ?? NSNull(), "eps_estimate": $0.epsEstimated as Any? ?? NSNull()] },
            "unavailable_blocks": snapshot.unavailable.map { "\($0.block): \($0.note ?? "failed")" },
        ]
        if let plan = snapshot.plan {
            root["deterministic_level_plan"] = ["entry": rounded(plan.entry), "stop": rounded(plan.stop), "target": rounded(plan.target)]
        }
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func hash(_ json: String) -> String {
        SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    private static func rounded(_ value: Double) -> Double {
        let digits = abs(value) >= 1000 ? 0.0 : (abs(value) >= 1 ? 3.0 : 5.0)
        let scale = pow(10, digits)
        return (value * scale).rounded() / scale
    }
}

extension SnapshotInputs {
    /// The same inputs with a fresh quote, for the pre-verdict re-check.
    func replacingQuote(_ newQuote: Stamped<FMPQuote>, now: Date) -> SnapshotInputs {
        SnapshotInputs(
            symbol: symbol, now: now, session: MarketCalendar.session(at: now, exchange: profile.value.exchange ?? newQuote.value.exchange),
            quote: newQuote, profile: profile, daily: daily, intraday: intraday, earnings: earnings,
            incomeAnnual: incomeAnnual, incomeQuarterly: incomeQuarterly, balanceQuarterly: balanceQuarterly, balanceAnnual: balanceAnnual,
            cashAnnual: cashAnnual, cashQuarterly: cashQuarterly, keyMetrics: keyMetrics, ratios: ratios,
            priceTarget: priceTarget, news: news, grades: grades, gradeCounts: gradeCounts, estimates: estimates,
            insiders: insiders, sectorPE: sectorPE, spyDaily: spyDaily, optionalFailures: optionalFailures, halal: halal
        )
    }
}
