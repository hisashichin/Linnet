import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LinnetCore

final class PersonAvatarTests: XCTestCase, @unchecked Sendable {
    private func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) { XCTAssertEqual(a, b, message, file: file, line: line) }
    private func expectNotEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) { XCTAssertNotEqual(a, b, message, file: file, line: line) }
    private func expectNil<T>(_ a: T?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertNil(a, file: file, line: line) }
    private func expectNotNil<T>(_ a: T?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertNotNil(a, file: file, line: line) }
    private func image() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        context.setFillColor(CGColor(red: 0.8, green: 0.4, blue: 0.1, alpha: 1)); context.fill(CGRect(x: 450, y: 0, width: 450, height: 600))
        let data = NSMutableData(), destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 30.0, kCGImagePropertyGPSLongitude: 130.0]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination)); return data as Data
    }
    func testCropProducesSmallOrientedDerivativeWithoutPrivateMetadata() throws {
        let original = try image(), before = original
        let left = try PersonAvatarRenderer.render(original, crop: PersonAvatarCrop(centerX: 0, zoom: 2))
        let right = try PersonAvatarRenderer.render(original, crop: PersonAvatarCrop(centerX: 1, zoom: 2))
        expectNotEqual(left, right); expectEqual(original, before); XCTAssertLessThan(left.count, 4_000_000)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(left as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        expectEqual(props[kCGImagePropertyPixelWidth as String] as? Int, 512)
        expectEqual(props[kCGImagePropertyPixelHeight as String] as? Int, 512)
        expectNil(props[kCGImagePropertyGPSDictionary as String]); let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        XCTAssertTrue(Set(exif.keys).isSubset(of: [kCGImagePropertyExifPixelXDimension as String, kCGImagePropertyExifPixelYDimension as String]))
        XCTAssertThrowsError(try PersonAvatarRenderer.render(Data("not an image".utf8)))
        XCTAssertThrowsError(try PersonAvatarRenderer.render(original, crop: PersonAvatarCrop(zoom: .nan)))
        XCTAssertThrowsError(try PersonAvatarRenderer.render(Data(repeating: 0, count: 40_000_001)))
    }
    func testAvatarReplacementResetAndReopenAreDisplayOnly() async throws {
        let temp = try TemporaryDirectory(), store = try await LibraryStore.openWithFamily(root: temp.url)
        let person = try await store.snapshot().people[0], original = try image()
        var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.status = .accepted
        let taxon = try await store.createTaxon(fields)
        var observation = ObservationFields(observedOn: "2020-01-01"); observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
        let record = try await store.createObservation(observation, observerIDs: [person.id])
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: .observation, recordID: record.id)], disposition: .verified, reason: "Isolated avatar evidence verification")
        let plan = try await store.previewPersonalLifeDex(personIDs: [person.id]); _ = try await store.applyPersonalLifeDex(previewID: plan.id)
        let before = try await store.personalLifeDex(personID: person.id)
        try await store.setPersonAvatar(personID: person.id, imageData: original)
        let first = try await store.personAvatar(personID: person.id); expectNotNil(first)
        try await store.setPersonAvatar(personID: person.id, imageData: original, crop: PersonAvatarCrop(centerX: 1, zoom: 2))
        let second = try await store.personAvatar(personID: person.id); expectNotEqual(first, second)
        let after = try await store.personalLifeDex(personID: person.id)
        expectEqual(before.entries, after.entries)
        expectEqual(try await store.observations().first, record)
        try await store.close()
        let reopened = try await LibraryStore.openWithFamily(root: temp.url, mode: .existing)
        expectEqual(try await reopened.personAvatar(personID: person.id), second)
        try await reopened.resetPersonAvatar(personID: person.id)
        expectNil(try await reopened.personAvatar(personID: person.id))
        expectEqual(try await reopened.personalLifeDex(personID: person.id).entries, before.entries)
        let derivatives = try FileManager.default.contentsOfDirectory(atPath: temp.url.appendingPathComponent("ImportLogs/PersonAvatars/" + person.id.uuidString).path)
        expectEqual(derivatives.count, 2, "Reset retains earlier derivatives and never deletes an original")
    }
    func testAFeatherTakesThePlaceOfAPictureAndIsKeptWithTheLibrary() async throws {
        let temp = try TemporaryDirectory(), store = try await LibraryStore.openWithFamily(root: temp.url)
        let people = try await store.snapshot().people, person = people[0]
        expectEqual(try await store.personFeathers(), [:])
        try await store.setPersonFeather(personID: person.id, name: "white-throated-kingfisher")
        try await store.setPersonAvatar(personID: person.id, imageData: image())
        expectNotNil(try await store.personAvatar(personID: person.id)); expectEqual(try await store.personFeathers(), [person.id: "white-throated-kingfisher"])
        try await store.setPersonFeather(personID: person.id, name: "ibis")
        expectNil(try await store.personAvatar(personID: person.id)); expectEqual(try await store.personFeathers(), [person.id: "ibis"])
        do { try await store.setPersonFeather(personID: person.id, name: "Ibis; DROP"); XCTFail("not a name") } catch {}
        do { try await store.setPersonFeather(personID: UUID(), name: "ibis"); XCTFail("nobody") } catch {}
        try await store.close()
        let reopened = try await LibraryStore.openWithFamily(root: temp.url, mode: .existing)
        expectEqual(try await reopened.personFeathers(), [person.id: "ibis"])
    }
    func testAvatarIncludedInFullBackupAndCorruptionFallsBack() async throws {
        let temp = try TemporaryDirectory(), store = try await LibraryStore.openWithFamily(root: temp.url)
        let person = try await store.snapshot().people[0]
        try await store.setPersonAvatar(personID: person.id, imageData: image())
        let expected = try await store.personAvatar(personID: person.id)
        let backupURL = temp.url.deletingLastPathComponent().appendingPathComponent("AvatarBackup-" + UUID().uuidString)
        let restoredURL = temp.url.deletingLastPathComponent().appendingPathComponent("AvatarRestored-" + UUID().uuidString)
        let backup = try await store.createBackup(at: backupURL)
        _ = try LibraryBackup.restore(backup, to: restoredURL)
        let restored = try await LibraryStore.openWithFamily(root: restoredURL, mode: .existing)
        expectEqual(try await restored.personAvatar(personID: person.id), expected)
        let folder = temp.url.appendingPathComponent("ImportLogs/PersonAvatars/" + person.id.uuidString)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data("corrupt temporary derivative".utf8).write(to: file)
        expectNil(try await store.personAvatar(personID: person.id))
        expectEqual(try await restored.personAvatar(personID: person.id), expected)
        expectNil(try await store.personAvatar(personID: UUID()))
    }
    func testSamePersonUUIDInDifferentLibrariesDoesNotShareAvatar() async throws {
        let a = try TemporaryDirectory(), b = try TemporaryDirectory()
        let left = try await LibraryStore.openWithFamily(root: a.url), right = try await LibraryStore.openWithFamily(root: b.url)
        let leftID = try await left.snapshot().people[0].id, rightID = try await right.snapshot().people[0].id
        expectEqual(leftID, rightID, "Existing seeded member UUIDs can occur in independent libraries")
        try await left.setPersonAvatar(personID: leftID, imageData: image())
        expectNotNil(try await left.personAvatar(personID: leftID)); expectNil(try await right.personAvatar(personID: rightID))
        try await right.setPersonAvatar(personID: rightID, imageData: image(), crop: PersonAvatarCrop(centerX: 0, zoom: 2))
        expectNotEqual(try await left.personAvatar(personID: leftID), try await right.personAvatar(personID: rightID))
    }
}
