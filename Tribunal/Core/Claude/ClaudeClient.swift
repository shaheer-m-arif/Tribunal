import Foundation

struct ClaudeUsage: Codable, Sendable, Equatable {
    var inputTokens = 0
    var outputTokens = 0
    var cacheWriteTokens = 0
    var cacheReadTokens = 0
    var webSearches = 0

    mutating func add(_ other: ClaudeUsage) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cacheWriteTokens += other.cacheWriteTokens
        cacheReadTokens += other.cacheReadTokens
        webSearches += other.webSearches
    }
}

struct WebSource: Codable, Sendable, Equatable, Hashable {
    let url: String
    let title: String?
    let pageAge: String?
}

struct ClaudeRequest: Sendable {
    struct SystemBlock: Sendable {
        let text: String
        /// Marks the end of a cacheable prefix.
        let cache: Bool
    }

    let model: String
    let system: [SystemBlock]
    let user: String
    let maxTokens: Int
    /// nil: no tools. Otherwise the web search tool with this many uses allowed per request.
    let webSearchMaxUses: Int?
}

struct ClaudeResponse: Sendable {
    let text: String
    let usage: ClaudeUsage
    let stopReason: String?
    /// Every page the web search tool returned, plus every URL a text block cited.
    let sources: [WebSource]
}

enum ClaudeError: Error, LocalizedError, Equatable {
    case missingAPIKey
    case keychain(String)
    case unauthorized
    case http(status: Int, message: String)
    case transport(String)
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: "No Claude API key. Add it in Settings."
        case .keychain(let detail): "Could not read the Claude key from the Keychain: \(detail)"
        case .unauthorized: "Claude rejected the API key (401/403)."
        case .http(let status, let message): "Claude API error \(status): \(message)"
        case .transport(let detail): "Claude network error (\(detail))."
        case .malformed(let detail): "Unexpected Claude response (\(detail))."
        }
    }
}

/// Live Claude Messages API client. Checked against docs.claude.com on 2026-12-17:
/// POST /v1/messages, `x-api-key` + `anthropic-version: 2023-06-01`, web search tool type `web_search_20250305`
/// (client-visible `pause_turn` is resumed by sending the assistant turn back), cache breakpoints via `cache_control`.
actor ClaudeClient {
    typealias KeyProvider = @Sendable () throws -> String?

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2023-06-01"
    static let webSearchToolType = "web_search_20250305"
    /// How many times a paused turn is resumed before giving up.
    static let maxContinuations = 4

    private let session: URLSession
    private let retry: RetryPolicy
    private let keyProvider: KeyProvider

    init(session: URLSession = ClaudeClient.makeSession(), retry: RetryPolicy = RetryPolicy(maxAttempts: 4), keyProvider: @escaping KeyProvider) {
        self.session = session
        self.retry = retry
        self.keyProvider = keyProvider
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 150
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }

    func send(_ request: ClaudeRequest) async throws -> ClaudeResponse {
        let apiKey: String
        do {
            guard let stored = try keyProvider(), !stored.isEmpty else { throw ClaudeError.missingAPIKey }
            apiKey = stored
        } catch let error as ClaudeError {
            throw error
        } catch {
            throw ClaudeError.keychain(error.bannerMessage)
        }

        var messages: [[String: Any]] = [["role": "user", "content": request.user]]
        var usage = ClaudeUsage()
        var sources: [WebSource] = []
        var texts: [String] = []
        var stopReason: String?

        for _ in 0...Self.maxContinuations {
            let body = Self.body(for: request, messages: messages)
            let json = try await post(body, apiKey: apiKey)
            usage.add(Self.usage(from: json))
            let content = (json["content"] as? [[String: Any]]) ?? []
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String { texts.append(text) }
                    for citation in (block["citations"] as? [[String: Any]]) ?? [] {
                        if let url = citation["url"] as? String {
                            sources.append(WebSource(url: url, title: citation["title"] as? String, pageAge: nil))
                        }
                    }
                case "web_search_tool_result":
                    for result in (block["content"] as? [[String: Any]]) ?? [] {
                        if let url = result["url"] as? String {
                            sources.append(WebSource(url: url, title: result["title"] as? String, pageAge: result["page_age"] as? String))
                        }
                    }
                default:
                    break
                }
            }
            stopReason = json["stop_reason"] as? String
            if stopReason == "pause_turn" {
                // Resume: send the assistant's content back exactly as received.
                messages.append(["role": "assistant", "content": content])
                continue
            }
            break
        }
        let unique = Array(Set(sources)).sorted { $0.url < $1.url }
        return ClaudeResponse(text: texts.joined(separator: "\n"), usage: usage, stopReason: stopReason, sources: unique)
    }

    // MARK: - Request and response shaping

    static func body(for request: ClaudeRequest, messages: [[String: Any]]) -> [String: Any] {
        let system: [[String: Any]] = request.system.map { block in
            var entry: [String: Any] = ["type": "text", "text": block.text]
            if block.cache { entry["cache_control"] = ["type": "ephemeral"] }
            return entry
        }
        var body: [String: Any] = [
            "model": request.model,
            "max_tokens": request.maxTokens,
            "system": system,
            "messages": messages,
        ]
        if let uses = request.webSearchMaxUses {
            body["tools"] = [["type": webSearchToolType, "name": "web_search", "max_uses": uses]]
        }
        return body
    }

    static func usage(from json: [String: Any]) -> ClaudeUsage {
        let u = (json["usage"] as? [String: Any]) ?? [:]
        func int(_ key: String) -> Int { (u[key] as? Int) ?? Int((u[key] as? Double) ?? 0) }
        let server = (u["server_tool_use"] as? [String: Any]) ?? [:]
        return ClaudeUsage(
            inputTokens: int("input_tokens"),
            outputTokens: int("output_tokens"),
            cacheWriteTokens: int("cache_creation_input_tokens"),
            cacheReadTokens: int("cache_read_input_tokens"),
            webSearches: (server["web_search_requests"] as? Int) ?? 0
        )
    }

    // MARK: - Transport

    private func post(_ body: [String: Any], apiKey: String) async throws -> [String: Any] {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { throw ClaudeError.malformed("could not encode request") }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        var attempt = 0
        while true {
            try Task.checkCancellation()
            let responseData: Data
            let response: URLResponse
            do {
                (responseData, response) = try await session.data(for: request)
            } catch let urlError as URLError {
                if attempt + 1 < retry.maxAttempts, retry.shouldRetry(urlError: urlError) {
                    try await Task.sleep(for: retry.delay(forAttempt: attempt, retryAfter: nil))
                    attempt += 1
                    continue
                }
                throw ClaudeError.transport("URLError \(urlError.code.rawValue)")
            }
            guard let http = response as? HTTPURLResponse else { throw ClaudeError.transport("non-HTTP response") }
            switch http.statusCode {
            case 200..<300:
                guard let json = (try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any] else {
                    throw ClaudeError.malformed("not JSON")
                }
                return json
            case 401, 403:
                throw ClaudeError.unauthorized
            case let status where (status == 429 || status == 529 || status >= 500) && attempt + 1 < retry.maxAttempts:
                try await Task.sleep(for: retry.delay(forAttempt: attempt, retryAfter: RetryPolicy.retryAfterSeconds(http)))
                attempt += 1
            default:
                throw ClaudeError.http(status: http.statusCode, message: Self.errorMessage(from: responseData))
            }
        }
    }

    static func errorMessage(from data: Data) -> String {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let error = json["error"] as? [String: Any] else { return "no detail" }
        let type = error["type"] as? String ?? "error"
        let message = error["message"] as? String ?? ""
        return "\(type): \(message)".prefix(300).description
    }
}
