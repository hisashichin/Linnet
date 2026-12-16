import Foundation
import XCTest
@testable import NatureAtlasCore

final class ConfigurationEditingTests: XCTestCase, @unchecked Sendable {
    func testPersonCreationEditDeactivationAndReopenPreserveIdentity() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        let added = try await store.savePerson(PersonInput(displayName: "  [测试] 第三位人物  ", photographerCode: "qa3"))
        XCTAssertEqual(added.displayName, "[测试] 第三位人物")
        XCTAssertEqual(added.photographerCode, "QA3")
        var change = PersonInput(added)
        change.displayName = "[测试] 停用人物"; change.isActive = false
        let edited = try await store.savePerson(change, id: added.id, expectedRevision: added.metadata.revision)
        XCTAssertEqual(edited.id, added.id)
        XCTAssertEqual(edited.metadata.createdAt, added.metadata.createdAt)
        XCTAssertEqual(edited.metadata.originDeviceID, added.metadata.originDeviceID)
        XCTAssertEqual(edited.metadata.revision, 2)
        XCTAssertGreaterThanOrEqual(edited.metadata.updatedAt, added.metadata.updatedAt)
        try await store.close()
        let reopened = try await LibraryStore.openWithFamily(root: temporary.url)
        let snapshot = try await reopened.snapshot()
        XCTAssertEqual(snapshot.people.first { $0.id == added.id }, edited)
        XCTAssertEqual(snapshot.people.count, 3)
        try await reopened.close()
    }

    func testDuplicateCodeAndInvalidInputsLeaveConfigurationUnchanged() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        do {
            _ = try await store.savePerson(PersonInput(displayName: "[测试] 重复", photographerCode: "hc"))
            XCTFail("Duplicate code must fail")
        } catch AtlasDataError.duplicateIdentity { }
        for input in [PersonInput(displayName: " ", photographerCode: "NEW"), PersonInput(displayName: "Test", photographerCode: "../bad") ] {
            do { _ = try await store.savePerson(input); XCTFail("Invalid input must fail") }
            catch AtlasDataError.invalidField { }
        }
        let snapshot = try await store.snapshot()
        XCTAssertEqual(snapshot.people.count, 2)
        try await store.close()
    }

    func testStaleEditorCannotOverwriteAnotherConnection() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let first = try await LibraryStore.openWithFamily(root: temporary.url)
        let second = try await LibraryStore.openWithFamily(root: temporary.url)
        let before = try await first.snapshot().people[0]
        var input = PersonInput(before); input.displayName = "[测试] 已保存的新名称"
        let saved = try await first.savePerson(input, id: before.id, expectedRevision: before.metadata.revision)
        var stale = PersonInput(before); stale.displayName = "[测试] 过期的编辑"
        do {
            _ = try await second.savePerson(stale, id: before.id, expectedRevision: before.metadata.revision)
            XCTFail("Stale update must fail")
        } catch AtlasDataError.staleRevision { }
        let snapshot = try await second.snapshot()
        XCTAssertEqual(snapshot.people.first { $0.id == saved.id }, saved)
        try await first.close(); try await second.close()
    }

    func testCameraAndExplicitAliasCanBeAddedEditedAndDisabled() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        let camera = try await store.saveCamera(CameraDeviceInput(displayName: "[测试] 合成相机", manufacturer: "Fixture", model: "Model 1", code: "TESTCAM"))
        let alias = try await store.saveCameraAlias(CameraAliasInput(cameraDeviceID: camera.id, rawMake: "Fixture Inc.", rawModel: "Model-1"))
        let matched = try await store.camera(matchingMake: "FIXTURE INC", model: "model 1")
        XCTAssertEqual(matched?.id, camera.id)
        var changedAlias = CameraAliasInput(alias); changedAlias.rawModel = "MODEL 2"
        let editedAlias = try await store.saveCameraAlias(changedAlias, id: alias.id, expectedRevision: alias.metadata.revision)
        XCTAssertEqual(editedAlias.metadata.revision, 2)
        let oldMatch = try await store.camera(matchingMake: "Fixture Inc", model: "Model 1")
        XCTAssertNil(oldMatch)
        var disabled = CameraDeviceInput(camera); disabled.isActive = false
        _ = try await store.saveCamera(disabled, id: camera.id, expectedRevision: camera.metadata.revision)
        let inactiveMatch = try await store.camera(matchingMake: "Fixture Inc", model: "Model 2")
        XCTAssertNil(inactiveMatch)
        try await store.close()
    }

    func testAliasConflictDoesNotStealAnotherCameraIdentity() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        let snapshot = try await store.snapshot()
        let zf = try XCTUnwrap(snapshot.cameras.first { $0.code == "ZF" })
        do {
            _ = try await store.saveCameraAlias(CameraAliasInput(cameraDeviceID: zf.id, rawMake: "nikon corporation", rawModel: "NIKON Z8"))
            XCTFail("Conflicting normalized alias must fail")
        } catch AtlasDataError.duplicateIdentity { }
        let match = try await store.camera(matchingMake: "NIKON CORPORATION", model: "NIKON Z 8")
        XCTAssertEqual(match?.code, "Z8")
        try await store.close()
    }
}
