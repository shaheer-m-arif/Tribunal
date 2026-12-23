import Foundation

/// Pulls a JSON object out of model text, tolerating code fences and stray prose.
enum JSONExtract {
    static func object(from text: String) -> Data? {
        let characters = Array(text)
        guard let first = characters.firstIndex(of: "{") else { return nil }
        // Walk balanced braces from the first "{", honouring strings, to find the end of the first object.
        var depth = 0, inString = false, escaped = false
        for i in first..<characters.count {
            let c = characters[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(characters[first...i]).data(using: .utf8) }
            default: break
            }
        }
        return nil
    }
}

enum ValidationFailure: Error, Equatable {
    case invalid([String])

    var messages: [String] {
        switch self {
        case .invalid(let messages): messages
        }
    }
}

/// Decides which cites are real. A cite is a snapshot fact ID, a snapshot news URL, or a URL the web search tool returned this turn.
struct CiteChecker: Sendable {
    let factIDs: Set<String>
    let urls: Set<String>

    func isValid(_ cite: String) -> Bool {
        let trimmed = cite.trimmingCharacters(in: .whitespaces)
        return factIDs.contains(trimmed) || urls.contains(trimmed)
    }

    /// Drops invalid cites. A claim left with no valid cite is removed entirely.
    func clean(_ claims: [Claim]) -> (kept: [Claim], dropped: Int) {
        var kept: [Claim] = []
        var dropped = 0
        for claim in claims {
            let valid = claim.cites.filter(isValid)
            if valid.isEmpty || claim.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dropped += 1
            } else {
                kept.append(Claim(text: claim.text, cites: valid))
            }
        }
        return (kept, dropped)
    }
}

enum AgentValidator {
    struct Validated<Output: Sendable>: Sendable {
        let output: Output
        let dropped: Int
    }

    static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace }.count
    }

    /// Schema checks, then citation checks. Throws `.invalid` with messages suitable for a retry prompt.
    static func analyst(_ text: String, agent: AgentID, checker: CiteChecker) throws -> Validated<AnalystOutput> {
        guard let data = JSONExtract.object(from: text) else { throw ValidationFailure.invalid(["No JSON object found in the reply."]) }
        var output: AnalystOutput
        do {
            output = try JSONDecoder().decode(AnalystOutput.self, from: data)
        } catch {
            throw ValidationFailure.invalid(["The JSON does not match the schema: \(describe(error))."])
        }

        var problems: [String] = []
        if !(1...10).contains(output.conviction) { problems.append("conviction must be an integer from 1 to 10.") }
        if output.agent.lowercased() != agent.rawValue { problems.append("agent must be \"\(agent.rawValue)\".") }
        if wordCount(output.headline) > 25 { problems.append("headline must be one sentence under 20 words.") }
        if !(3...5).contains(output.thesis.count) { problems.append("thesis must have 3 to 5 items.") }
        if agent != .quant, let levels = output.levels, levels.entry != nil || levels.invalidation != nil || levels.target != nil {
            // Only the Quant may propose levels; silently clear rather than retry.
            output.levels = nil
        }
        if !problems.isEmpty { throw ValidationFailure.invalid(problems) }

        let cleaned = checker.clean(output.thesis)
        var dropped = cleaned.dropped
        output.thesis = cleaned.kept
        output.catalysts = output.catalysts.filter { !$0.event.trimmingCharacters(in: .whitespaces).isEmpty }
        if let kill = output.killShot {
            let result = checker.clean([kill])
            dropped += result.dropped
            output.killShot = result.kept.first
        }
        guard !output.thesis.isEmpty else {
            throw ValidationFailure.invalid(["Every thesis item lacked a valid cite. Each item needs cites that are snapshot fact IDs (for example \"val.pe_fwd\") or URLs you retrieved or that appear in news_last_14d."])
        }
        return Validated(output: output, dropped: dropped)
    }

    static func rebuttal(_ text: String, agent: AgentID, checker: CiteChecker) throws -> Validated<RebuttalOutput> {
        guard let data = JSONExtract.object(from: text) else { throw ValidationFailure.invalid(["No JSON object found in the reply."]) }
        var output: RebuttalOutput
        do {
            output = try JSONDecoder().decode(RebuttalOutput.self, from: data)
        } catch {
            throw ValidationFailure.invalid(["The JSON does not match the schema: \(describe(error))."])
        }
        if output.rebuttal.isEmpty || output.rebuttal.count > 3 {
            throw ValidationFailure.invalid(["rebuttal must have 1 to 3 items."])
        }
        let cleaned = checker.clean(output.rebuttal)
        output.rebuttal = cleaned.kept
        guard !output.rebuttal.isEmpty else {
            throw ValidationFailure.invalid(["Every rebuttal item lacked a valid cite."])
        }
        return Validated(output: output, dropped: cleaned.dropped)
    }

    static func judge(_ text: String, checker: CiteChecker) throws -> Validated<JudgeOutput> {
        guard let data = JSONExtract.object(from: text) else { throw ValidationFailure.invalid(["No JSON object found in the reply."]) }
        var output: JudgeOutput
        do {
            output = try JSONDecoder().decode(JudgeOutput.self, from: data)
        } catch {
            throw ValidationFailure.invalid(["The JSON does not match the schema: \(describe(error))."])
        }
        var problems: [String] = []
        if !(0...100).contains(output.tribunalScore) { problems.append("tribunal_score must be an integer from 0 to 100.") }
        if !(2...3).contains(output.whatChangesMyMind.count) { problems.append("what_changes_my_mind must have 2 or 3 items.") }
        if !problems.isEmpty { throw ValidationFailure.invalid(problems) }
        let valid = output.decidingReasonCites.filter(checker.isValid)
        let dropped = valid.isEmpty ? 1 : 0
        output.decidingReasonCites = valid
        return Validated(output: output, dropped: dropped)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): "missing field \"\(key.stringValue)\""
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case DecodingError.dataCorrupted: "invalid JSON"
        default: "decode failed"
        }
    }
}
