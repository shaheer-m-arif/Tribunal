import Foundation
import SwiftData

/// A position the owner logs by hand: shares and average buy price only. Never read from a broker.
@Model
final class Holding {
    @Attribute(.unique) var symbol: String
    var shares: Double
    var avgCost: Double
    var updatedAt: Date

    init(symbol: String, shares: Double, avgCost: Double, updatedAt: Date = Date()) {
        self.symbol = symbol
        self.shares = shares
        self.avgCost = avgCost
        self.updatedAt = updatedAt
    }
}
