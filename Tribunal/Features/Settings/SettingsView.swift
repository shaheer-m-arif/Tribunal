import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(KeychainItem.allCases) { item in
                    KeySection(item: item)
                }
                Section {
                    NavigationLink("Your algorithms") { AlgorithmsView() }
                }
                .listRowBackground(Theme.sheet)
                TribunalSettingsSections()
                Section {
                    Text("Keys are stored in the iOS Keychain on this device only. They are not synced to iCloud and not included in backups restored to another device.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                }
                .listRowBackground(Theme.sheet)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct KeySection: View {
    @Environment(AppEnvironment.self) private var environment
    let item: KeychainItem

    @State private var draft = ""
    @State private var message: String?
    @State private var messageIsError = false
    @State private var confirmDelete = false
    @State private var testing = false

    var body: some View {
        Section {
            HStack {
                Text("STATUS")
                    .font(Theme.label)
                    .foregroundStyle(Theme.inkFaint)
                Spacer()
                if environment.keyPresent[item] == true {
                    Text("stored ••••\(environment.keySuffix(item) ?? "")")
                        .font(Theme.small)
                        .foregroundStyle(Theme.gain)
                } else {
                    Text("not set")
                        .font(Theme.small)
                        .foregroundStyle(Theme.ink)
                }
            }

            SecureField(environment.keyPresent[item] == true ? "Replace key" : "Paste key", text: $draft)
                .font(Theme.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button("Save") { save() }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if item == .fmpAPIKey && environment.keyPresent[item] == true {
                Button {
                    Task { await testFMP() }
                } label: {
                    HStack {
                        Text("Test with SPY quote")
                        if testing {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(testing)
            }

            if item == .claudeAPIKey && environment.keyPresent[item] == true {
                Button {
                    Task { await testClaude() }
                } label: {
                    HStack {
                        Text("Test with a one-token call (about $0.0001)")
                        if testing {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(testing)
            }

            if item == .zoyaAPIKey {
                if environment.keyPresent[item] == true {
                    Button("Test with AAPL") { Task { await testZoya() } }.disabled(testing)
                }
                Link(HalalLookup.attributionText, destination: URL(string: HalalLookup.attributionURL) ?? URL(filePath: "/"))
                    .font(Theme.small)
            }

            if environment.keyPresent[item] == true {
                Button("Delete key", role: .destructive) { confirmDelete = true }
            }

            if let message {
                Text(message)
                    .font(Theme.small)
                    .foregroundStyle(messageIsError ? Theme.loss : Theme.gain)
            }
        } header: {
            Text(item.displayName.uppercased())
                .font(Theme.label)
                .foregroundStyle(Theme.inkFaint)
        }
        .listRowBackground(Theme.sheet)
        .confirmationDialog("Delete \(item.displayName)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
        }
    }

    private func save() {
        do {
            try environment.saveKey(draft, for: item)
            draft = ""
            show("Saved.", error: false)
        } catch {
            show(error.bannerMessage, error: true)
        }
    }

    private func delete() {
        do {
            try environment.deleteKey(item)
            show("Deleted.", error: false)
        } catch {
            show(error.bannerMessage, error: true)
        }
    }

    private func testFMP() async {
        testing = true
        defer { testing = false }
        do {
            let quote = try await environment.fmp.quote("SPY")
            show("OK: SPY \(Fmt.price(quote.value.price)) at \(Fmt.clock(quote.fetchedAt))", error: false)
        } catch {
            show(error.bannerMessage, error: true)
        }
    }

    private func testClaude() async {
        testing = true
        defer { testing = false }
        do {
            let request = ClaudeRequest(model: AgentID.quant.defaultModel, system: [], user: "Reply with the single word OK.", maxTokens: 8, webSearchMaxUses: nil)
            let response = try await environment.claude.send(request)
            show("OK: Claude replied (\(response.usage.inputTokens + response.usage.outputTokens) tokens).", error: false)
        } catch {
            show(error.bannerMessage, error: true)
        }
    }

    private func testZoya() async {
        testing = true
        defer { testing = false }
        switch await environment.zoya.lookup("AAPL") {
        case .report(let report): show("OK: AAPL is \(report.status.label.lowercased()).", error: false)
        case .sandbox: show("Sandbox key saved. Its data is randomized, so tickers are not screened.", error: true)
        case .failed(let message): show(message, error: true)
        case .notFound: show("Connected, but Zoya returned no report for AAPL.", error: true)
        case .notConfigured: show("No key stored.", error: true)
        }
    }

    private func show(_ text: String, error: Bool) {
        message = text
        messageIsError = error
    }
}
