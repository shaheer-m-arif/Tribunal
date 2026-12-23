import SwiftUI

/// Price, change, volume vs average, market cap, 52-week position, next-earnings countdown, data age.
struct TerminalHeaderView: View {
    let model: TerminalModel

    var body: some View {
        Panel {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 10) {
                    titleRow
                    priceRow
                    ageRow(now: context.date)
                    Divider().overlay(Theme.rule)
                    statsGrid
                    rangeBar
                    earningsRow(now: context.date)
                }
            }
        }
    }

    // MARK: - Rows

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.symbol)
                .font(.system(.title2, design: .monospaced).weight(.bold))
                .foregroundStyle(Theme.ink)
            Text(model.profile?.value.companyName ?? model.quote?.value.name ?? "")
                .font(.footnote)
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
            Spacer(minLength: 0)
            Chip(text: model.session.label, color: sessionColor)
        }
    }

    private var priceRow: some View {
        let quote = model.quote?.value
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Fmt.price(quote?.price))
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.ink)
            Text(model.profile?.value.currency ?? "")
                .font(Theme.small)
                .foregroundStyle(Theme.inkFaint)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text(Fmt.signed(quote?.change))
                Text(Fmt.percent(quote?.changePercentage))
            }
            .font(Theme.body)
            .foregroundStyle(Theme.direction(quote?.change))
        }
        .monospacedDigit()
    }

    private func ageRow(now: Date) -> some View {
        HStack(spacing: 6) {
            if let quote = model.quote {
                let stale = model.isQuoteStale(now: now)
                Text("as of \(Fmt.clock(quote.fetchedAt))")
                Text("·")
                Text(Fmt.age(from: quote.fetchedAt, to: now))
                if stale {
                    Chip(text: "STALE", color: Theme.ink)
                }
            } else {
                Text(model.isLoading ? "loading…" : "no quote")
            }
            Spacer(minLength: 0)
            if model.session == .closed {
                Text("market closed: last tradeable price")
                    .foregroundStyle(Theme.ink)
            }
        }
        .font(Theme.small)
        .foregroundStyle(Theme.inkFaint)
        .monospacedDigit()
    }

    private var statsGrid: some View {
        let quote = model.quote?.value
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                stat("VOL", Fmt.compact(quote?.volume))
                stat("AVG VOL", Fmt.compact(model.profile?.value.averageVolume))
                stat("REL VOL", Fmt.multiple(model.relativeVolume))
            }
            GridRow {
                stat("MKT CAP", Fmt.compact(quote?.marketCap ?? model.profile?.value.marketCap))
                stat("DAY LOW", Fmt.price(quote?.dayLow))
                stat("DAY HIGH", Fmt.price(quote?.dayHigh))
            }
        }
    }

    @ViewBuilder
    private var rangeBar: some View {
        if let quote = model.quote?.value, let low = quote.yearLow, let high = quote.yearHigh, high > low {
            let position = min(max((quote.price - low) / (high - low), 0), 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("52W")
                        .font(Theme.label)
                        .foregroundStyle(Theme.inkFaint)
                    Spacer()
                    Text("\(Fmt.price(low)) – \(Fmt.price(high))")
                        .font(Theme.small)
                        .foregroundStyle(Theme.inkSoft)
                        .monospacedDigit()
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.rule).frame(height: 2)
                        Rectangle()
                            .fill(Theme.ink)
                            .frame(width: 2, height: 10)
                            .offset(x: max(0, geometry.size.width * position - 1))
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 10)
                .accessibilityLabel("52-week position \(Int(position * 100)) percent")
            }
        }
    }

    private func earningsRow(now: Date) -> some View {
        HStack(spacing: 6) {
            Text("EARNINGS")
                .font(Theme.label)
                .foregroundStyle(Theme.inkFaint)
            if model.blockErrors["Earnings"] != nil {
                Text("unavailable")
                    .foregroundStyle(Theme.loss)
            } else if let stamped = model.earnings {
                if let event = stamped.value {
                    let days = ExchangeTime.daysBetween(now, event.date)
                    Text(days == 0 ? "today" : "in \(days)d")
                        .foregroundStyle(days <= 14 ? Theme.ink : Theme.ink)
                    Text("(\(Fmt.shortDate(event.date)))")
                        .foregroundStyle(Theme.inkSoft)
                } else {
                    Text("none scheduled")
                        .foregroundStyle(Theme.inkSoft)
                }
            } else {
                Text(Fmt.dash).foregroundStyle(Theme.inkFaint)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.small)
        .monospacedDigit()
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(Theme.label)
                .foregroundStyle(Theme.inkFaint)
            Text(value)
                .font(Theme.small)
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
        }
    }

    private var sessionColor: Color {
        switch model.session {
        case .regular: Theme.gain
        case .preMarket, .afterHours: Theme.ink
        case .closed: Theme.inkSoft
        case .unverified: Theme.inkFaint
        }
    }
}
