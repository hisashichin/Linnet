import XCTest
@testable import NatureAtlasCore

final class RecordTimestampTests: XCTestCase {
    func testFastPathMatchesFormatterAndRoundTrips() throws {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var samples = ["2000-02-29T23:59:59.999Z", "1900-02-28T00:00:00.000Z", "2026-12-31T12:34:56.001Z", "2100-03-01T00:00:00.500Z", "1970-01-01T00:00:00.000Z", "2001-01-01T00:00:00.000Z"]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<3_000 { samples.append(formatter.string(from: Date(timeIntervalSince1970: Double(Int64.random(in: -5_000_000_000...5_000_000_000, using: &generator)) + Double(Int.random(in: 0...999, using: &generator)) / 1_000))) }
        for text in samples {
            let date = try RecordTimestamp.decode(text)
            XCTAssertEqual(date.timeIntervalSinceReferenceDate, formatter.date(from: text)!.timeIntervalSinceReferenceDate, accuracy: 0.000_01, text)
            XCTAssertEqual(RecordTimestamp.encode(date), text)
        }
        XCTAssertThrowsError(try RecordTimestamp.decode("2026-13-01T00:00:00.000Z"))
        XCTAssertThrowsError(try RecordTimestamp.decode("not a date"))
        XCTAssertEqual(try RecordTimestamp.decode("2026-01-02T03:04:05Z"), try RecordTimestamp.decode("2026-01-02T03:04:05.000Z"))
    }
}
