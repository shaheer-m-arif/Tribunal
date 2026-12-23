import SwiftData
import SwiftUI

/// Budgets, kill switch, spend, account context, gates, defaults and per-agent models.
struct TribunalSettingsSections: View {
    @Environment(AppEnvironment.self) private var environment
    @Query private var costs: [CostEntry]
    @Query private var runs: [Run]

    var body: some View {
        @Bindable var settings = environment.settings
        Group {
            spendSection
            Section {
                Toggle("Kill switch: no Claude calls", isOn: $settings.data.budget.killSwitch)
                money("Per-run budget (optional stages stop past it)", $settings.data.budget.perRunUSD)
                money("Per-run hard abort", $settings.data.budget.hardAbortUSD)
                money("Daily cap", $settings.data.budget.dailyCapUSD)
            } header: { header("Budgets") }
            .listRowBackground(Theme.sheet)

            Section {
                Picker("Default mode", selection: $settings.data.defaultMode) {
                    ForEach(TradeMode.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Round 2 cross-examination", isOn: $settings.data.roundTwoEnabled)
                Toggle("Quick mode by default", isOn: $settings.data.quickMode)
            } header: { header("Defaults") }
            .listRowBackground(Theme.sheet)

            Section {
                optional("Account value", $settings.data.account.accountValue)
                optional("Cash", $settings.data.account.cash)
                optional("Today's P&L %", $settings.data.account.dailyPnLPercent)
                optional("This week's P&L %", $settings.data.account.weeklyPnLPercent)
                HStack {
                    Text("Consecutive losers").font(Theme.body)
                    Spacer()
                    TextField("0", value: $settings.data.account.consecutiveLosers, format: .number)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
                }
                ForEach($settings.data.account.positions) { $position in
                    HStack {
                        TextField("Ticker", text: $position.symbol).textInputAutocapitalization(.characters).autocorrectionDisabled().frame(width: 70)
                        TextField("%", value: $position.weightPercent, format: .number).keyboardType(.decimalPad).frame(width: 50)
                        Picker("", selection: $position.cluster) {
                            Text("None").tag("")
                            ForEach(ExposureCluster.all, id: \.id) { Text($0.label).tag($0.id) }
                        }
                        .labelsHidden()
                    }
                    .font(Theme.small)
                }
                .onDelete { settings.data.account.positions.remove(atOffsets: $0) }
                Button("Add position") { settings.data.account.positions.append(Position(symbol: "", weightPercent: 0, cluster: "")) }
            } header: { header("Account context (typed in, never pulled from a broker)") }
            .listRowBackground(Theme.sheet)

            Section {
                number("Daily loss limit %", $settings.data.gates.dailyLossLimitPercent)
                number("Weekly loss limit %", $settings.data.gates.weeklyLossLimitPercent)
                Stepper("Max consecutive losers: \(settings.data.gates.maxConsecutiveLosers)", value: $settings.data.gates.maxConsecutiveLosers, in: 1...10)
                number("Minimum reward:risk", $settings.data.gates.minRewardToRisk)
                number("Risk per trade %", $settings.data.gates.riskPerTradePercent)
                number("Max position %", $settings.data.gates.maxPositionPercent)
                number("Cash buffer %", $settings.data.gates.cashBufferPercent)
                number("Concentration limit %", $settings.data.gates.concentrationLimitPercent)
                number("Min average dollar volume", $settings.data.gates.minAverageDollarVolume)
                Toggle("Halal screen: only compliant passes", isOn: $settings.data.gates.shariahIsHardGate)
            } header: { header("Gate thresholds") }
            .listRowBackground(Theme.sheet)

            Section {
                ForEach(GateID.allCases) { gate in
                    Toggle(gate.title, isOn: Binding(
                        get: { !settings.data.gates.disabled.contains(gate.rawValue) },
                        set: { on in
                            if on { settings.data.gates.disabled.remove(gate.rawValue) } else { settings.data.gates.disabled.insert(gate.rawValue) }
                        }
                    ))
                }
                Text("Turning a gate off is logged on every run that uses the override.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            } header: { header("Gates on / off") }
            .listRowBackground(Theme.sheet)

            Section {
                ForEach(AgentID.allCases) { agent in
                    HStack {
                        Text(agent.displayName).font(Theme.body)
                        Spacer()
                        TextField(agent.defaultModel, text: Binding(
                            get: { settings.data.models[agent.rawValue] ?? "" },
                            set: { settings.data.models[agent.rawValue] = $0 }
                        ))
                        .font(Theme.ref).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                Text("Blank uses the default. A model must have a rate in pricing.json or runs refuse to start.").font(Theme.small).foregroundStyle(Theme.inkFaint)
            } header: { header("Models per agent") }
            .listRowBackground(Theme.sheet)
        }
    }

    private var spendSection: some View {
        let start = Calendar.current.startOfDay(for: Date())
        let monthStart = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? start
        let today = costs.filter { $0.date >= start }.reduce(0) { $0 + $1.costUSD }
        let month = costs.filter { $0.date >= monthStart }.reduce(0) { $0 + $1.costUSD }
        let finished = runs.filter { $0.costUSD > 0 }
        let average = finished.isEmpty ? nil : finished.reduce(0) { $0 + $1.costUSD } / Double(finished.count)
        return Section {
            stat("Today", String(format: "$%.2f", today))
            stat("This month", String(format: "$%.2f", month))
            stat("Average per run", average.map { String(format: "$%.2f", $0) } ?? Fmt.dash)
        } header: { header("Claude spend") }
        .listRowBackground(Theme.sheet)
    }

    private func stat(_ name: String, _ value: String) -> some View {
        HStack { Text(name).font(Theme.body); Spacer(); Text(value).font(Theme.body).monospacedDigit().foregroundStyle(Theme.inkSoft) }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased()).font(Theme.label).foregroundStyle(Theme.inkFaint)
    }

    private func money(_ name: String, _ binding: Binding<Double>) -> some View {
        HStack {
            Text(name).font(Theme.small)
            Spacer()
            TextField("0", value: binding, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
        }
    }

    private func number(_ name: String, _ binding: Binding<Double>) -> some View { money(name, binding) }

    private func optional(_ name: String, _ binding: Binding<Double?>) -> some View {
        HStack {
            Text(name).font(Theme.body)
            Spacer()
            TextField("not set", value: binding, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 120)
        }
    }
}
