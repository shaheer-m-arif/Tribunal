import Foundation

/// Pure decoding helpers, separated from the client so they can be tested against recorded fixtures.
enum FMPDecoding {
    /// FMP sometimes answers 200 with `{"Error Message": "..."}` instead of an array.
    private struct APIErrorBody: Decodable {
        let message: String
        enum CodingKeys: String, CodingKey { case message = "Error Message" }
    }

    static func decodeArray<T: Decodable>(_ type: T.Type, from data: Data, block: String) throws -> [T] {
        let decoder = JSONDecoder()
        do {
            return try decoder.decode([T].self, from: data)
        } catch let arrayError {
            if let apiError = try? decoder.decode(APIErrorBody.self, from: data) {
                throw FMPError.api(block: block, message: apiError.message)
            }
            throw FMPError.decoding(block: block, detail: describe(arrayError))
        }
    }

    /// Converts raw bars to app bars, sorted oldest-first. Rows with unparseable dates are dropped
    /// (counted, not silently: the caller can compare counts).
    static func bars(from dtos: [FMPBarDTO]) -> [Bar] {
        dtos.compactMap { dto -> Bar? in
            guard let time = ExchangeTime.parse(dto.date) else { return nil }
            return Bar(time: time, open: dto.open, high: dto.high, low: dto.low, close: dto.close, volume: dto.volume ?? 0)
        }
        .sorted { $0.time < $1.time }
    }

    /// Keeps the last `sessions` distinct New York trading days of intraday bars.
    static func lastSessions(_ bars: [Bar], sessions: Int) -> [Bar] {
        let cal = ExchangeTime.calendar
        var days: [Date] = []
        for bar in bars {
            let day = cal.startOfDay(for: bar.time)
            if days.last != day { days.append(day) }
        }
        guard let cutoff = days.suffix(sessions).first else { return [] }
        return bars.filter { $0.time >= cutoff }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _):
            "missing \(key.stringValue)"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "bad value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case DecodingError.dataCorrupted:
            "not JSON"
        default:
            "decode failed"
        }
    }
}
