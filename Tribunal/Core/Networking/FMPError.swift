import Foundation

/// Typed errors for the FMP data layer. Every case names the block that failed (DESIGN.md §2:
/// "If any required block fails to fetch, the run stops and says which one.")
/// Messages never include the request URL, because the URL carries the API key.
enum FMPError: Error, LocalizedError, Equatable {
    case missingAPIKey
    case keychain(String)
    case invalidSymbol(String)
    case badURL(block: String)
    case unauthorized(block: String)
    case notOnPlan(block: String)
    case http(block: String, status: Int)
    case api(block: String, message: String)
    case decoding(block: String, detail: String)
    case empty(block: String)
    case transport(block: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "No FMP API key. Add it in Settings."
        case .keychain(let detail):
            "Could not read the FMP key from the Keychain: \(detail)"
        case .invalidSymbol(let symbol):
            "\"\(symbol)\" is not a valid ticker."
        case .badURL(let block):
            "\(block): could not build request."
        case .unauthorized(let block):
            "\(block): FMP rejected the API key (401/403)."
        case .notOnPlan(let block):
            "\(block): endpoint not available on this FMP plan (402)."
        case .http(let block, let status):
            "\(block): HTTP \(status)."
        case .api(let block, let message):
            "\(block): FMP error: \(message)"
        case .decoding(let block, let detail):
            "\(block): unexpected response shape (\(detail))."
        case .empty(let block):
            "\(block): no data returned."
        case .transport(let block, let detail):
            "\(block): network error (\(detail))."
        }
    }
}

extension Error {
    /// User-facing one-liner for inline banners.
    var bannerMessage: String {
        (self as? LocalizedError)?.errorDescription ?? localizedDescription
    }
}
