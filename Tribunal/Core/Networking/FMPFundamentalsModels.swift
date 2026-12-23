import Foundation

// Raw DTOs for the fundamentals, analyst, ownership and news blocks. Field names verified against FMP's
// stable docs (2026-12-17). Everything except identifiers is optional so a missing field degrades one fact,
// not the whole block.

struct FMPIncomeRow: Decodable, Sendable, Equatable {
    let date: String
    let period: String?
    let fiscalYear: String?
    let revenue: Double?
    let grossProfit: Double?
    let operatingIncome: Double?
    let netIncome: Double?
    let ebitda: Double?
    let interestIncome: Double?
    let interestExpense: Double?
    let epsDiluted: Double?
    let depreciationAndAmortization: Double?
    let weightedAverageShsOutDil: Double?
}

struct FMPBalanceRow: Decodable, Sendable, Equatable {
    let date: String
    let cashAndCashEquivalents: Double?
    let shortTermInvestments: Double?
    let cashAndShortTermInvestments: Double?
    let longTermInvestments: Double?
    let totalCurrentAssets: Double?
    let totalCurrentLiabilities: Double?
    let totalAssets: Double?
    let totalDebt: Double?
    let netDebt: Double?
    let totalStockholdersEquity: Double?
}

struct FMPCashFlowRow: Decodable, Sendable, Equatable {
    let date: String
    let netIncome: Double?
    let operatingCashFlow: Double?
    let capitalExpenditure: Double?
    let freeCashFlow: Double?
    let stockBasedCompensation: Double?
    let netCommonStockIssuance: Double?
}

struct FMPKeyMetricsTTM: Decodable, Sendable, Equatable {
    let symbol: String
    let enterpriseValueTTM: Double?
    let evToEBITDATTM: Double?
    let evToFreeCashFlowTTM: Double?
    let netDebtToEBITDATTM: Double?
    let returnOnInvestedCapitalTTM: Double?
    let freeCashFlowYieldTTM: Double?
    let earningsYieldTTM: Double?
    let incomeQualityTTM: Double?
    let currentRatioTTM: Double?
}

struct FMPRatiosTTM: Decodable, Sendable, Equatable {
    let symbol: String
    let grossProfitMarginTTM: Double?
    let operatingProfitMarginTTM: Double?
    let netProfitMarginTTM: Double?
    let priceToEarningsRatioTTM: Double?
    let priceToEarningsGrowthRatioTTM: Double?
    let priceToFreeCashFlowRatioTTM: Double?
    let priceToSalesRatioTTM: Double?
    let priceToBookRatioTTM: Double?
    let debtToMarketCapTTM: Double?
    let debtToEquityRatioTTM: Double?
    let interestCoverageRatioTTM: Double?
    let freeCashFlowOperatingCashFlowRatioTTM: Double?
    let dividendYieldTTM: Double?
    let enterpriseValueMultipleTTM: Double?
}

struct FMPPriceTarget: Decodable, Sendable, Equatable {
    let symbol: String
    let targetHigh: Double?
    let targetLow: Double?
    let targetConsensus: Double?
    let targetMedian: Double?
}

struct FMPGrade: Decodable, Sendable, Equatable {
    let symbol: String
    let date: String
    let gradingCompany: String?
    let previousGrade: String?
    let newGrade: String?
    let action: String?
}

struct FMPGradeCounts: Decodable, Sendable, Equatable {
    let symbol: String
    let date: String
    let analystRatingsStrongBuy: Int?
    let analystRatingsBuy: Int?
    let analystRatingsHold: Int?
    let analystRatingsSell: Int?
    let analystRatingsStrongSell: Int?
}

struct FMPEstimate: Decodable, Sendable, Equatable {
    let symbol: String
    let date: String
    let epsAvg: Double?
    let epsHigh: Double?
    let epsLow: Double?
    let revenueAvg: Double?
    let numAnalystsEps: Int?
    let numAnalystsRevenue: Int?
}

struct FMPInsiderTrade: Decodable, Sendable, Equatable {
    let symbol: String
    let filingDate: String?
    let transactionDate: String?
    let transactionType: String?
    let securitiesTransacted: Double?
    let price: Double?
    let reportingName: String?
    let typeOfOwner: String?
    let acquisitionOrDisposition: String?
    let url: String?
}

struct FMPNewsItem: Decodable, Sendable, Equatable, Identifiable {
    let symbol: String?
    let publishedDate: String
    let publisher: String?
    let title: String
    let site: String?
    let text: String?
    let url: String

    var id: String { url }
}

struct FMPSectorPE: Decodable, Sendable, Equatable {
    let date: String?
    let sector: String?
    let exchange: String?
    let pe: Double?
}
