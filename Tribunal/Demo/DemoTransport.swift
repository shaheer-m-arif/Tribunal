import Foundation

/// Answers every request from a demo session on the device. It claims all requests, so a demo session cannot reach
/// the network at all.
final class DemoURLProtocol: URLProtocol, @unchecked Sendable {
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DemoURLProtocol.self]
        config.urlCache = nil
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body: Any
        var delay: TimeInterval = 0.15
        if url.host() == "api.anthropic.com" {
            let reply = DemoPanel.reply(system: Self.systemText(of: request))
            delay = reply.delay
            body = ["content": [["type": "text", "text": reply.text]], "stop_reason": "end_turn",
                    "usage": ["input_tokens": 0, "output_tokens": 0]] as [String: Any]
        } else {
            let path = url.path().replacingOccurrences(of: "/stable/", with: "")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            body = DemoMarket(now: Date()).response(path: path, query: query)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// The system prompt blocks of a Messages request. URLSession hands the body to a protocol as a stream.
    private static func systemText(of request: URLRequest) -> String {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let system = json["system"] as? [[String: Any]] else { return "" }
        // The shared block comes first and is cacheable; the persona is last.
        return (system.last?["text"] as? String) ?? ""
    }
}
