import SwiftData
import SwiftUI

/// Optional add-on: log shares and average buy price for this ticker. The Tribunal then also says HOLD, SELL, BUY MORE or DCA.
struct HoldingPanel: View {
    let symbol: String
    let price: Double?
    let accountValue: Double?

    @Environment(\.modelContext) private var context
    @Query private var holdings: [Holding]
    @State private var sharesText = ""
    @State private var costText = ""
    @State private var loaded = false

    private var existing: Holding? { holdings.first { $0.symbol == symbol.uppercased() } }
    private var parsedShares: Double? { Double(sharesText.replacingOccurrences(of: ",", with: "")).flatMap { $0 > 0 ? $0 : nil } }
    private var parsedCost: Double? { Double(costText.replacingOccurrences(of: ",", with: "")).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        Panel("Your position") {
            HStack {
                field("Shares", $sharesText)
                field("Avg buy price", $costText)
            }
            HStack {
                Button(existing == nil ? "Save position" : "Update position") { save() }
                    .buttonStyle(.bordered).tint(Theme.ink)
                    .disabled(parsedShares == nil || parsedCost == nil)
                if let existing {
                    Button("Remove") { context.delete(existing); sharesText = ""; costText = "" }
                        .buttonStyle(.bordered).tint(Theme.inkSoft)
                }
            }
            if let math = summary {
                row("Market value", Fmt.price(math.marketValue))
                row("Unrealised P&L", "\(Fmt.price(math.pnl))  (\(Fmt.percent(math.pnlPercent)))", color: math.pnl >= 0 ? Theme.gain : Theme.loss)
                if let weight = math.weightPercent { row("Share of account", "\(Fmt.price(weight))%") }
                row("Average if you doubled up now", Fmt.price(math.avgAfterDoubling))
                Text("The Tribunal run will also say HOLD, SELL, BUY MORE or DCA for this position.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            } else {
                Text("Optional. Enter what you own and the Tribunal reviews the position as well as the trade.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let existing {
                sharesText = Fmt.price(existing.shares).replacingOccurrences(of: ",", with: "")
                costText = String(existing.avgCost)
            }
        }
    }

    private var summary: PositionMath? {
        guard let existing, let price else { return nil }
        return PositionMath.compute(HoldingInput(shares: existing.shares, avgCost: existing.avgCost), price: price, accountValue: accountValue)
    }

    private func save() {
        guard let shares = parsedShares, let cost = parsedCost else { return }
        if let existing {
            existing.shares = shares
            existing.avgCost = cost
            existing.updatedAt = Date()
        } else {
            context.insert(Holding(symbol: symbol.uppercased(), shares: shares, avgCost: cost))
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.small).foregroundStyle(Theme.inkSoft)
            TextField("0", text: text).keyboardType(.decimalPad).font(Theme.body).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ name: String, _ value: String, color: Color = Theme.ink) -> some View {
        HStack {
            Text(name).font(Theme.small).foregroundStyle(Theme.inkSoft)
            Spacer()
            Text(value).font(Theme.small).monospacedDigit().foregroundStyle(color)
        }
    }
}
