import Foundation
import SwiftData

/// A watchlist entry. Prices are never stored here; they are fetched live every time.
@Model
final class WatchItem {
    @Attribute(.unique) var symbol: String
    var addedAt: Date
    var sortIndex: Int
    /// Badge from the most recent Tribunal run (filled in from milestone 5).
    var lastVerdict: String?
    var lastVerdictAt: Date?

    init(symbol: String, sortIndex: Int, addedAt: Date = Date()) {
        self.symbol = symbol
        self.sortIndex = sortIndex
        self.addedAt = addedAt
    }
}
