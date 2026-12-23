import Foundation

enum BudgetError: Error, LocalizedError, Equatable {
    case killSwitch
    case dailyCap(spent: Double, cap: Double)
    case runHardCap(spent: Double, cap: Double)

    var errorDescription: String? {
        switch self {
        case .killSwitch:
            "Kill switch is on. No Claude calls are allowed. Turn it off in Settings."
        case .dailyCap(let spent, let cap):
            "Daily Claude cap reached: $\(String(format: "%.2f", spent)) of $\(String(format: "%.2f", cap))."
        case .runHardCap(let spent, let cap):
            "Run stopped at the hard budget: $\(String(format: "%.2f", spent)) of $\(String(format: "%.2f", cap))."
        }
    }
}

/// One cost-ledger row, written to SwiftData by the caller.
struct CostRecord: Sendable, Equatable {
    let date: Date
    let model: String
    let stage: String
    let usage: ClaudeUsage
    let costUSD: Double
}

/// Per-run budget accountant (DESIGN.md §6). Reads the `usage` of every response, prices it from the local table,
/// and refuses calls that could push the run past its hard cap or the day past its daily cap.
actor BudgetTracker {
    private let settings: BudgetSettings
    private let pricing: PricingTable
    private let spentTodayBefore: Double
    private let onRecord: @Sendable (CostRecord) -> Void

    private(set) var runSpent: Double = 0
    private(set) var totalUsage = ClaudeUsage()
    private(set) var records: [CostRecord] = []

    init(settings: BudgetSettings, pricing: PricingTable, spentToday: Double, onRecord: @escaping @Sendable (CostRecord) -> Void) {
        self.settings = settings
        self.pricing = pricing
        self.spentTodayBefore = spentToday
        self.onRecord = onRecord
    }

    var softBudget: Double { settings.perRunUSD }

    /// Throws when no Claude call may start at all.
    func checkCanStart() throws {
        if settings.killSwitch { throw BudgetError.killSwitch }
        if spentTodayBefore >= settings.dailyCapUSD {
            throw BudgetError.dailyCap(spent: spentTodayBefore, cap: settings.dailyCapUSD)
        }
    }

    /// Worst-case cost of a call: estimated prompt, the full output allowance, and every allowed search.
    func worstCase(model: String, promptCharacters: Int, maxOutputTokens: Int, maxSearches: Int) throws -> Double {
        let rate = try pricing.rate(for: model)
        // 3.5 chars per token is conservative for English and JSON; each search can add several thousand tokens of results.
        let promptTokens = Double(promptCharacters) / 3.5 + Double(maxSearches) * 4000
        return promptTokens * rate.input / 1_000_000
            + Double(maxOutputTokens) * rate.output / 1_000_000
            + Double(maxSearches) * pricing.webSearchPerThousand / 1000
    }

    /// Refuses a call whose worst case could cross a hard cap.
    func precheck(worstCase: Double) throws {
        if settings.killSwitch { throw BudgetError.killSwitch }
        if runSpent + worstCase > settings.hardAbortUSD {
            throw BudgetError.runHardCap(spent: runSpent, cap: settings.hardAbortUSD)
        }
        if spentTodayBefore + runSpent + worstCase > settings.dailyCapUSD {
            throw BudgetError.dailyCap(spent: spentTodayBefore + runSpent, cap: settings.dailyCapUSD)
        }
    }

    /// Whether an optional stage fits inside the soft per-run budget.
    func fitsSoftBudget(additional: Double) -> Bool {
        !settings.killSwitch && runSpent + additional <= settings.perRunUSD
    }

    @discardableResult
    func record(model: String, stage: String, usage: ClaudeUsage) throws -> Double {
        let cost = try pricing.cost(model: model, usage: usage)
        runSpent += cost
        totalUsage.add(usage)
        let entry = CostRecord(date: Date(), model: model, stage: stage, usage: usage, costUSD: cost)
        records.append(entry)
        onRecord(entry)
        return cost
    }
}
