import Foundation

/// Loads JSON fixtures bundled with the test target (TribunalTests/Fixtures).
///
/// These are SHAPE fixtures written from FMP's documented response format. Replace them with recorded
/// responses from your own key (see README, "Recording fixtures") so the tests prove the real shape.
final class Fixture {
    enum Failure: Error { case missing(String) }

    static func data(_ name: String) throws -> Data {
        guard let url = Bundle(for: Fixture.self).url(forResource: name, withExtension: "json") else {
            throw Failure.missing(name)
        }
        return try Data(contentsOf: url)
    }
}
