import Foundation
import Observation
import SwiftData

/// App-wide dependencies. Injected through the SwiftUI environment.
@MainActor
@Observable
final class AppEnvironment {
    let keychain: KeychainStore
    let fmp: FMPClient
    let claude: ClaudeClient
    let zoya: ZoyaClient
    let algorithms = AlgorithmStore()
    let settings: AppSettings

    /// Whether each key is present. Never holds the key itself.
    private(set) var keyPresent: [KeychainItem: Bool] = [:]

    private let pricingResult: Result<PricingTable, Error>
    private let promptsResult: Result<PromptLibrary, Error>
    /// The owner's restricted list, for the employer-policy banner.
    let restricted = RestrictedList.loadFromBundle()

    init(keychain: KeychainStore = KeychainStore(), settings: AppSettings = AppSettings()) {
        self.keychain = keychain
        self.settings = settings
        // Providers read the Keychain per request so a key saved in Settings takes effect immediately.
        self.fmp = FMPClient(session: FMPClient.makeUncachedSession()) { try keychain.read(.fmpAPIKey) }
        self.claude = ClaudeClient { try keychain.read(.claudeAPIKey) }
        self.zoya = ZoyaClient(session: FMPClient.makeUncachedSession()) { try keychain.read(.zoyaAPIKey) }
        self.pricingResult = Result { try PricingTable.loadFromBundle() }
        self.promptsResult = Result { try PromptLibrary() }
        refreshKeyStatus()
    }

    var hasFMPKey: Bool { keyPresent[.fmpAPIKey] ?? false }
    var hasClaudeKey: Bool { keyPresent[.claudeAPIKey] ?? false }

    func refreshKeyStatus() {
        for item in KeychainItem.allCases {
            let value = (try? keychain.read(item)) ?? nil
            keyPresent[item] = !(value?.isEmpty ?? true)
        }
    }

    /// Last four characters, for "stored: ••••abcd". Never more.
    func keySuffix(_ item: KeychainItem) -> String? {
        guard let value = (try? keychain.read(item)) ?? nil, value.count >= 4 else { return nil }
        return String(value.suffix(4))
    }

    func saveKey(_ value: String, for item: KeychainItem) throws {
        try keychain.write(value, for: item)
        refreshKeyStatus()
    }

    func deleteKey(_ item: KeychainItem) throws {
        try keychain.delete(item)
        refreshKeyStatus()
    }

    // MARK: - Tribunal

    func makeOrchestrator() throws -> TribunalOrchestrator {
        TribunalOrchestrator(fmp: fmp, claude: claude, pricing: try pricingResult.get(), prompts: try promptsResult.get(), zoya: zoya)
    }

    var pricingTable: PricingTable? { try? pricingResult.get() }

    /// Total Claude spend since the start of the local day, from the ledger.
    func spentToday(in context: ModelContext) -> Double {
        let start = Calendar.current.startOfDay(for: Date())
        let descriptor = FetchDescriptor<CostEntry>(predicate: #Predicate { $0.date >= start })
        return ((try? context.fetch(descriptor)) ?? []).reduce(0) { $0 + $1.costUSD }
    }
}
