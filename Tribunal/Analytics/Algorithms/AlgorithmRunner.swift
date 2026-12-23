import Foundation
import JavaScriptCore
import os

enum AlgorithmError: Error, LocalizedError, Equatable {
    case tooLarge
    case timedOut
    case script(String)
    case badManifest(String)
    case badResult(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge: "The file is over 200 KB."
        case .timedOut: "Took longer than the time limit. Check for an endless loop, then restart the app."
        case .script(let message): "Script error: \(message)"
        case .badManifest(let message): "plugin block: \(message)"
        case .badResult(let message): "evaluate() result: \(message)"
        }
    }
}

/// Runs user algorithms in JavaScriptCore. The context has no network, file or app access: a script sees only
/// its input and returns a value. Each call gets a fresh context and a time limit.
enum AlgorithmRunner {
    static let timeLimit: TimeInterval = 2
    static let maxBytes = 200_000
    static let maxMetrics = 20

    /// Code of scripts that overran. A stuck thread cannot be stopped, so such a script is not started again.
    private static let hung = OSAllocatedUnfairLock(initialState: Set<String>())

    /// Helpers every script can use.
    static let prelude = """
    const ta = {
      closes: bars => bars.map(b => b.c),
      sma: (values, n) => values.length < n ? null : values.slice(-n).reduce((a, b) => a + b, 0) / n,
      ema: (values, n) => {
        if (values.length < n) return null;
        const k = 2 / (n + 1);
        let e = values.slice(0, n).reduce((a, b) => a + b, 0) / n;
        for (let i = n; i < values.length; i++) e = values[i] * k + e * (1 - k);
        return e;
      },
      highest: (values, n) => values.length ? Math.max(...values.slice(-n)) : null,
      lowest: (values, n) => values.length ? Math.min(...values.slice(-n)) : null,
      pct: (a, b) => b ? (a / b - 1) * 100 : null
    };
    """

    static func run(_ source: AlgorithmSource, input: AlgorithmInput) async -> AlgorithmResult {
        let json = input.json
        do {
            let (manifest, raw) = try await limited(source.code) { code -> (AlgorithmManifest, String) in
                let context = try load(code)
                let manifest = try manifest(in: context)
                context.setObject(json, forKeyedSubscript: "__input" as NSString)
                let raw = try evaluate("JSON.stringify(evaluate(JSON.parse(__input)))", in: context)
                return (manifest, raw.isString ? raw.toString() : "")
            }
            var result = try parse(raw, manifest: manifest)
            result.canBlock = source.canBlock
            return result
        } catch {
            var result = AlgorithmResult(id: slug(source.fileName), name: source.fileName)
            result.error = error.localizedDescription
            result.outcome = .flag
            result.canBlock = source.canBlock
            return result
        }
    }

    /// Loads a script and reads its `plugin` block without running `evaluate`. Used on import and save.
    static func inspect(_ code: String) async throws -> AlgorithmManifest {
        try await limited(code) { code in
            let context = try load(code)
            guard try evaluate("typeof evaluate === 'function'", in: context).toBool() else {
                throw AlgorithmError.script("define function evaluate(input)")
            }
            return try manifest(in: context)
        }
    }

    // MARK: - Internals

    private static func load(_ code: String) throws -> JSContext {
        guard let context = JSContext() else { throw AlgorithmError.script("JavaScript is unavailable") }
        _ = try evaluate(prelude, in: context)
        _ = try evaluate(code, in: context)
        return context
    }

    @discardableResult
    private static func evaluate(_ script: String, in context: JSContext) throws -> JSValue {
        let value = context.evaluateScript(script)
        if let exception = context.exception {
            context.exception = nil
            throw AlgorithmError.script(String(exception.toString().prefix(200)))
        }
        guard let value else { throw AlgorithmError.script("no value") }
        return value
    }

    private static func manifest(in context: JSContext) throws -> AlgorithmManifest {
        let value = try evaluate("typeof plugin === 'object' ? JSON.stringify(plugin) : ''", in: context)
        guard let text = value.toString(), let object = object(text) else {
            throw AlgorithmError.badManifest("add const plugin = { id, name }")
        }
        guard let id = object["id"] as? String, isIdentifier(id, allowDash: true) else {
            throw AlgorithmError.badManifest("id must be 1 to 40 characters of a-z, 0-9, _ or -")
        }
        let name = (object["name"] as? String).map { String($0.prefix(60)) } ?? id
        return AlgorithmManifest(id: id, name: name, version: String((object["version"] as? String ?? "1.0").prefix(20)),
                                 description: String((object["description"] as? String ?? "").prefix(300)))
    }

    static func parse(_ raw: String, manifest: AlgorithmManifest) throws -> AlgorithmResult {
        guard let object = object(raw) else { throw AlgorithmError.badResult("return an object") }
        guard let text = object["outcome"] as? String, let outcome = AlgorithmResult.Outcome(rawValue: text) else {
            throw AlgorithmError.badResult("outcome must be \"pass\", \"flag\" or \"fail\"")
        }
        var result = AlgorithmResult(id: manifest.id, name: manifest.name, outcome: outcome)
        result.signal = (object["signal"] as? String).map { String($0.prefix(40)) }
        result.note = (object["note"] as? String).map { String($0.prefix(300)) }
        let metrics = object["metrics"] as? [String: Any] ?? [:]
        result.metrics = metrics.keys.sorted()
            .filter { isIdentifier($0, allowDash: false) && !["outcome", "signal", "note"].contains($0) }
            .compactMap { key in
                guard let number = metrics[key] as? NSNumber, number.doubleValue.isFinite else { return nil }
                return AlgorithmResult.Metric(key: key, value: number.doubleValue)
            }
            .prefix(maxMetrics).map { $0 }
        return result
    }

    private static func object(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }

    private static func isIdentifier(_ text: String, allowDash: Bool) -> Bool {
        (1...40).contains(text.count) && text.allSatisfy { c in
            (c.isASCII && (c.isLowercase || c.isNumber)) || c == "_" || (allowDash && c == "-")
        }
    }

    static func slug(_ fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension.lowercased()
        return String(base.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }.prefix(40))
    }

    /// Runs `work` on its own thread and gives up after `timeLimit`.
    private static func limited<T: Sendable>(_ code: String, _ work: @escaping @Sendable (String) throws -> T) async throws -> T {
        guard code.utf8.count <= maxBytes else { throw AlgorithmError.tooLarge }
        guard !hung.withLock({ $0.contains(code) }) else { throw AlgorithmError.timedOut }
        let finished = OSAllocatedUnfairLock(initialState: false)
        return try await withCheckedThrowingContinuation { continuation in
            @Sendable func claim() -> Bool {
                finished.withLock { done in
                    if done { return false }
                    done = true
                    return true
                }
            }
            let thread = Thread {
                let result = Result { try work(code) }
                if claim() { continuation.resume(with: result) }
            }
            thread.stackSize = 1 << 20
            thread.start()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit) {
                if claim() {
                    hung.withLock { _ = $0.insert(code) }
                    continuation.resume(throwing: AlgorithmError.timedOut)
                }
            }
        }
    }
}
