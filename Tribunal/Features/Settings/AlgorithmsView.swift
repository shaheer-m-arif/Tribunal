import SwiftUI
import UniformTypeIdentifiers

/// Add, edit, test and toggle user algorithms.
struct AlgorithmsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var editing: Draft?
    @State private var importing = false
    @State private var error: String?

    struct Draft: Identifiable {
        let id = UUID()
        let fileName: String?
        let code: String
    }

    var body: some View {
        let store = environment.algorithms
        Form {
            Section {
                Button("Write or paste a new algorithm") {
                    editing = Draft(fileName: nil, code: AlgorithmStore.exampleCode("my-first-algo") ?? "")
                }
                Button("Import a .js file") { importing = true }
                Menu("Add an example") {
                    ForEach(AlgorithmStore.examples, id: \.self) { name in
                        Button(name) { perform { try await store.addExample(name) } }
                    }
                }
                if let error { Text(error).font(Theme.small).foregroundStyle(Theme.loss) }
            } footer: {
                Text("Scripts run on this phone with no network or file access. Only add code you understand. You can also drop .js files into On My iPhone > Tribunal > Algorithms in the Files app.")
            }
            .listRowBackground(Theme.sheet)

            ForEach(store.items) { item in
                Section {
                    Toggle(item.manifest?.name ?? item.fileName, isOn: Binding(get: { item.enabled }, set: { store.setEnabled(item.fileName, $0) }))
                    if let text = item.manifest?.description, !text.isEmpty { Text(text).font(Theme.small).foregroundStyle(Theme.inkSoft) }
                    if let problem = item.problem { Text(problem).font(Theme.small).foregroundStyle(Theme.loss) }
                    Toggle("A \"fail\" forces NO-GO", isOn: Binding(get: { item.canBlock }, set: { store.setCanBlock(item.fileName, $0) }))
                        .font(Theme.small)
                    Button("Edit and test") { editing = Draft(fileName: item.fileName, code: store.code(item.fileName) ?? "") }
                    Button("Delete", role: .destructive) { Task { await store.delete(item.fileName) } }
                } header: {
                    Text(item.fileName).font(Theme.ref).foregroundStyle(Theme.inkFaint).textCase(nil)
                }
                .listRowBackground(Theme.sheet)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .navigationTitle("Algorithms")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.reload() }
        .sheet(item: $editing) { AlgorithmEditor(draft: $0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.javaScript, .plainText]) { result in
            perform {
                let url = try result.get()
                try await store.importFile(url)
            }
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }
}

private struct AlgorithmEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let draft: AlgorithmsView.Draft

    @State private var code = ""
    @State private var ticker = "AAPL"
    @State private var output: String?
    @State private var failed = false
    @State private var testing = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Space.s12) {
                TextEditor(text: $code)
                    .font(Theme.ref)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .background(Theme.sheet)
                HStack {
                    TextField("Ticker", text: $ticker)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled().frame(width: 100)
                    Button("Test on live data") { Task { await test() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(testing || !environment.hasFMPKey)
                    if testing { ProgressView().controlSize(.small) }
                }
                if let output {
                    ScrollView {
                        Text(output).font(Theme.small).foregroundStyle(failed ? Theme.loss : Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                }
            }
            .padding(Theme.Space.s16)
            .background(Theme.paper)
            .navigationTitle(draft.fileName ?? "New algorithm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } } }
            }
        }
        .onAppear { if code.isEmpty { code = draft.code } }
        .interactiveDismissDisabled(code != draft.code)
        // iOS smart punctuation turns typed quotes curly, which JavaScript cannot read.
        .onChange(of: code) { _, typed in
            let plain = typed.replacing("\u{201C}", with: "\"").replacing("\u{201D}", with: "\"")
                .replacing("\u{2018}", with: "'").replacing("\u{2019}", with: "'")
            if plain != typed { code = plain }
        }
    }

    private func save() async {
        do {
            try await environment.algorithms.save(code, as: draft.fileName)
            dismiss()
        } catch {
            show(error.localizedDescription, failed: true)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            let inputs = try await SnapshotLoader.load(symbol: ticker, fmp: environment.fmp)
            let source = AlgorithmSource(fileName: draft.fileName ?? "draft.js", code: code, canBlock: false)
            let snapshot = await SnapshotAssembler.assemble(inputs, algorithms: [source], mode: environment.settings.data.defaultMode)
            guard let result = snapshot.algorithms?.first else { return }
            if let problem = result.error { show(problem, failed: true); return }
            var lines = ["\(result.outcome.rawValue.uppercased())  \(result.signal ?? "")", result.note ?? ""]
            lines += result.metrics.map { "algo.\(result.id).\($0.key) = \($0.value.formatted())" }
            show(lines.filter { !$0.isEmpty }.joined(separator: "\n"), failed: false)
        } catch {
            show(error.bannerMessage, failed: true)
        }
    }

    private func show(_ text: String, failed: Bool) {
        output = text
        self.failed = failed
    }
}
