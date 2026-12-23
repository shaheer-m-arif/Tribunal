import Foundation
import Observation

/// The user's algorithm files in Documents/Algorithms, which the Files app can see.
@MainActor
@Observable
final class AlgorithmStore {
    struct Item: Identifiable, Equatable {
        let fileName: String
        let manifest: AlgorithmManifest?
        let problem: String?
        var enabled: Bool
        var canBlock: Bool
        var id: String { fileName }
    }

    private(set) var items: [Item] = []
    let directory: URL
    private let defaults: UserDefaults
    private static let disabledKey = "tribunal.algorithms.disabled"
    private static let blockingKey = "tribunal.algorithms.blocking"

    /// Starting points bundled with the app.
    nonisolated static let examples = ["trend-filter", "breakout-volume", "my-first-algo"]

    init(directory: URL = URL.documentsDirectory.appending(path: "Algorithms"), defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var fileNames: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.lowercased().hasSuffix(".js") }.sorted()
    }

    func code(_ fileName: String) -> String? {
        try? String(contentsOf: directory.appending(path: fileName), encoding: .utf8)
    }

    /// The enabled algorithms, read from disk now so edits made in Files apply to the next run.
    func enabledSources() -> [AlgorithmSource] {
        let disabled = set(Self.disabledKey), blocking = set(Self.blockingKey)
        return fileNames.filter { !disabled.contains($0) }.compactMap { name in
            code(name).map { AlgorithmSource(fileName: name, code: $0, canBlock: blocking.contains(name)) }
        }
    }

    func reload() async {
        let disabled = set(Self.disabledKey), blocking = set(Self.blockingKey)
        var loaded: [Item] = []
        var seen: Set<String> = []
        for name in fileNames {
            var manifest: AlgorithmManifest?
            var problem: String?
            do {
                let found = try await AlgorithmRunner.inspect(code(name) ?? "")
                manifest = found
                if !seen.insert(found.id).inserted { problem = "Another file already uses the id \"\(found.id)\"." }
            } catch {
                problem = error.localizedDescription
            }
            loaded.append(Item(fileName: name, manifest: manifest, problem: problem,
                               enabled: !disabled.contains(name), canBlock: blocking.contains(name)))
        }
        items = loaded
    }

    /// Validates, then writes. Nothing is saved if the script does not load.
    func save(_ code: String, as fileName: String?) async throws {
        let manifest = try await AlgorithmRunner.inspect(code)
        let name = fileName ?? freeName(manifest.id)
        try code.write(to: directory.appending(path: name), atomically: true, encoding: .utf8)
        await reload()
    }

    func importFile(_ url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= AlgorithmRunner.maxBytes else { throw AlgorithmError.tooLarge }
        try await save(try String(contentsOf: url, encoding: .utf8), as: nil)
    }

    func addExample(_ example: String) async throws {
        guard let code = Self.exampleCode(example) else { throw AlgorithmError.script("example not found") }
        try await save(code, as: nil)
    }

    nonisolated static func exampleCode(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    func delete(_ fileName: String) async {
        try? FileManager.default.removeItem(at: directory.appending(path: fileName))
        setMember(Self.disabledKey, fileName, false)
        setMember(Self.blockingKey, fileName, false)
        await reload()
    }

    func setEnabled(_ fileName: String, _ on: Bool) {
        setMember(Self.disabledKey, fileName, !on)
        if let i = items.firstIndex(where: { $0.fileName == fileName }) { items[i].enabled = on }
    }

    func setCanBlock(_ fileName: String, _ on: Bool) {
        setMember(Self.blockingKey, fileName, on)
        if let i = items.firstIndex(where: { $0.fileName == fileName }) { items[i].canBlock = on }
    }

    private func freeName(_ base: String) -> String {
        let taken = Set(fileNames.map { $0.lowercased() })
        var name = "\(base).js"
        var n = 2
        while taken.contains(name) { name = "\(base)-\(n).js"; n += 1 }
        return name
    }

    private func set(_ key: String) -> Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }

    private func setMember(_ key: String, _ value: String, _ present: Bool) {
        var values = set(key)
        if present { values.insert(value) } else { values.remove(value) }
        defaults.set(values.sorted(), forKey: key)
    }
}
