import Foundation
import XCTest
@testable import NatureAtlasCore

final class JPEGMetadataTests: XCTestCase, @unchecked Sendable {
    func testActualImageIOReadsSyntheticCameraEXIFAndPreservesWallClock() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        for (make, model) in [("NIKON CORPORATION", "NIKON Z 8"), ("NIKON CORPORATION", "NIKON Z f"), ("Apple", "iPhone 18 Pro"), ("Apple", "iPhone 15 Pro")] {
            let url = temp.url.appendingPathComponent(UUID().uuidString + ".jpg")
            try JPEGFixture.write(url, make: make, model: model, date: "2024:02:29 23:59:58", offset: "+09:00", orientation: 6)
            let source = try JPEGInspector.inspect(url)
            XCTAssertEqual(source.metadata.make, make); XCTAssertEqual(source.metadata.model, model)
            XCTAssertEqual(source.metadata.captureLocal, "2024-02-29T23:59:58"); XCTAssertEqual(source.metadata.utcOffsetMinutes, 540)
            XCTAssertEqual(source.metadata.originalDateTime, "2024:02:29 23:59:58"); XCTAssertEqual(source.metadata.subsecond, "123")
            XCTAssertEqual(source.metadata.pixelWidth, 64); XCTAssertEqual(source.metadata.orientation, 6)
            XCTAssertTrue(source.metadata.rawJSON.contains("300")); XCTAssertTrue(source.metadata.rawJSON.contains("GPS"))
            XCTAssertEqual(source.sha256.count, 64); XCTAssertEqual(source.fileSize, Int64(try Data(contentsOf: url).count))
        }
    }

    func testMissingOrInvalidMetadataNeverAcquiresFileDateOrCurrentTimezone() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("undated.jpg")
        try JPEGFixture.write(url)
        let source = try JPEGInspector.inspect(url)
        XCTAssertNil(source.metadata.captureLocal); XCTAssertNil(source.metadata.utcOffsetMinutes); XCTAssertNil(source.metadata.make)
        XCTAssertNil(JPEGInspector.normalizedCapture("2023:02:29 10:00:00"))
        XCTAssertNil(JPEGInspector.normalizedCapture("2024:01:01 25:00:00"))
        XCTAssertNil(JPEGInspector.parseOffset("+14:01")); XCTAssertNil(JPEGInspector.parseOffset("9:00"))
        XCTAssertEqual(JPEGInspector.parseOffset("-03:30"), -210)
        try JPEGFixture.write(url, date: "2024:03:01 10:11:12")
        XCTAssertNil(try JPEGInspector.inspect(url).metadata.utcOffsetMinutes)
    }

    func testRecursiveScanSkipsRAWAndRejectsSymlinksAndFakeJPEGs() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let parent = temp.url.appendingPathComponent("Sources")
        try JPEGFixture.write(parent.appendingPathComponent("one.JPG"))
        try JPEGFixture.write(parent.appendingPathComponent("sub/two.jpeg"), color: 120)
        try Data("not a JPEG".utf8).write(to: parent.appendingPathComponent("fake.jpg"))
        try Data("RAW sentinel".utf8).write(to: parent.appendingPathComponent("skip.NEF"))
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("link.jpg"), withDestinationURL: parent.appendingPathComponent("one.JPG"))
        let result = try JPEGInspector.scan([parent, parent.appendingPathComponent("one.JPG")])
        XCTAssertEqual(result.sources.count, 2); XCTAssertEqual(result.ignoredFiles, 1); XCTAssertEqual(result.issues.count, 2)
        XCTAssertEqual(try JPEGInspector.scan([parent], recursively: false).sources.count, 1)
    }

    func testNamingTemplateAndUndatedValuesAndPathSafety() throws {
        XCTAssertEqual(try PhotoNaming.relativePath(captureLocal: "2026-10-22T06:05:04", photographer: "HC", camera: "Z8", originalFilename: "DSC_0012.JPEG"),
            "Photos/2026/10/22/20261022_060504_HC_Z8_DSC_0012.jpg")
        XCTAssertEqual(try PhotoNaming.relativePath(captureLocal: nil, photographer: "REF", camera: "UNK", originalFilename: "bird.jpg"),
            "Photos/Undated/UNDATED_NOTIME_REF_UNK_bird.jpg")
        XCTAssertThrowsError(try PhotoNaming.relativePath(template: "../{originalStem}.jpg", captureLocal: nil, photographer: "HC", camera: "UNK", originalFilename: "a.jpg"))
        XCTAssertThrowsError(try PhotoNaming.relativePath(template: "{unsupported}.jpg", captureLocal: nil, photographer: "HC", camera: "UNK", originalFilename: "a.jpg"))
        XCTAssertThrowsError(try PhotoNaming.relativePath(template: "unfinished{", captureLocal: nil, photographer: "HC", camera: "UNK", originalFilename: "a.jpg"))
        let long = try PhotoNaming.relativePath(captureLocal: nil, photographer: "HC", camera: "UNK", originalFilename: String(repeating: "鳥", count: 200) + ".jpg")
        XCTAssertLessThanOrEqual(URL(fileURLWithPath: long).lastPathComponent.utf8.count, 200)
    }

    func testTruncatedJPEGIsRejectedAndCatalogMatchesHashOnly() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("fixture.jpg"); try JPEGFixture.write(url)
        let source = try JPEGInspector.inspect(url)
        let original = try Data(contentsOf: url)
        try original.prefix(original.count / 2).write(to: url)
        XCTAssertThrowsError(try JPEGInspector.inspect(url))
        var input = JPEGImportDraft(source: source); input.photographerID = UUID()
        let entry: [String: Any] = ["sha256": source.sha256, "author": "TEST FIXTURE author", "source_page": "https://example.org/source",
            "license": "TEST FIXTURE CC0", "license_url": "https://example.org/license", "file": "../must-never-be-opened.jpg", "scientific_name": "Must not become a taxon"]
        let catalog = try ExternalAttributionCatalog(data: JSONSerialization.data(withJSONObject: ["format_version": 1, "images": [entry]]))
        let result = catalog.applying(to: [input])
        XCTAssertEqual(result.matched, 1); XCTAssertEqual(result.drafts[0].mediaRole, .externalReference)
        XCTAssertNil(result.drafts[0].photographerID); XCTAssertEqual(result.drafts[0].source.url, source.url)
        var conflicting = entry; conflicting["author"] = "different author for same hash"
        XCTAssertThrowsError(try ExternalAttributionCatalog(data: JSONSerialization.data(withJSONObject: ["format_version": 1, "images": [entry, conflicting]])))
    }
}
