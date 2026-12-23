import Foundation

/// Persona prompts live in `Resources/Prompts/*.md` so they can be tuned without code changes (DESIGN.md §3).
struct PromptLibrary: Sendable {
    enum PromptError: Error, LocalizedError {
        case missing(String)
        var errorDescription: String? {
            switch self {
            case .missing(let name): "Prompt file \(name).md is missing from the app bundle."
            }
        }
    }

    private let texts: [String: String]

    init(bundle: Bundle = .main) throws {
        var loaded: [String: String] = [:]
        for name in ["preamble", "bull", "bear", "quant", "auditor", "macro", "rebuttal", "judge"] {
            guard let url = bundle.url(forResource: name, withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) else {
                throw PromptError.missing(name)
            }
            loaded[name] = text
        }
        texts = loaded
    }

    init(texts: [String: String]) {
        self.texts = texts
    }

    func text(_ name: String) -> String { texts[name] ?? "" }

    static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = template
        for (key, value) in values { result = result.replacingOccurrences(of: "{{\(key)}}", with: value) }
        return result
    }
}
