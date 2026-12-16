import Foundation
import XCTest
@testable import NatureAtlasCore

final class LocationMapTests: XCTestCase, @unchecked Sendable {
    func testRegionCodesUseExplicitValidatedSourceMetadata() {
        XCTAssertEqual(MapRegionCode.normalize(" jp-19 ", source: .ebird, isSubdivision: true), "JP")
        XCTAssertEqual(MapRegionCode.normalize("TW-TPE", source: .ebird, isSubdivision: true), "TW")
        XCTAssertEqual(MapRegionCode.normalize(" ch ", source: .inaturalist, isSubdivision: false), "CH")
        XCTAssertNil(MapRegionCode.normalize("Japan", source: .ebird, isSubdivision: false))
        XCTAssertNil(MapRegionCode.normalize("ZZ-01", source: .ebird, isSubdivision: true))
        XCTAssertNil(MapRegionCode.normalize("US-CA", source: .manual, isSubdivision: true))
        XCTAssertNil(MapRegionCode.normalize("", source: .ebird, isSubdivision: true))
    }

    func testPanWrapsAndZoomKeepsCursorCoordinateStationary() {
        var camera = MapViewport()
        camera.focus(longitude: 179, latitude: 20, longitudeSpan: 40, latitudeSpan: 20, width: 800, height: 400)
        let before = camera.project(longitude: -179, latitude: 25, width: 800, height: 400)
        camera.magnify(by: 3, atX: before.x, y: before.y, width: 800, height: 400)
        let after = camera.project(longitude: -179, latitude: 25, width: 800, height: 400)
        XCTAssertEqual(before.x, after.x, accuracy: 0.000001); XCTAssertEqual(before.y, after.y, accuracy: 0.000001)
        let zoom = camera.zoom
        camera.magnify(by: .nan, atX: 0, y: 0, width: 800, height: 400)
        XCTAssertEqual(camera.zoom, zoom)
        camera.pan(x: 100000, y: 100000, width: 800, height: 400)
        XCTAssertTrue((-180..<180).contains(camera.longitude)); XCTAssertEqual(camera.latitude, 90)
        camera.magnify(by: 1e20, atX: 400, y: 200, width: 800, height: 400)
        XCTAssertEqual(camera.zoom, 2048)
        camera.magnify(by: 1e-30, atX: 400, y: 200, width: 800, height: 400)
        XCTAssertEqual(camera.zoom, 1)
    }

    func testBoundsFitAcrossDateLineAndProjectionPreservesAspectRatio() throws {
        let bounds = try XCTUnwrap(MapCoordinateBounds.enclosing([(179, 10), (-179, 12)]))
        XCTAssertEqual(bounds.longitudeSpan, 2); XCTAssertEqual(bounds.latitudeSpan, 2)
        XCTAssertEqual(abs(bounds.longitude), 180); XCTAssertEqual(bounds.latitude, 11)
        XCTAssertNil(MapCoordinateBounds.enclosing([]))
        XCTAssertEqual(MapCoordinateBounds.enclosing([(139, 35)])?.longitude, 139)
        let camera = MapViewport()
        let center = camera.project(longitude: 0, latitude: 0, width: 900, height: 300)
        let offset = camera.project(longitude: 10, latitude: 10, width: 900, height: 300)
        XCTAssertEqual(offset.x - center.x, center.y - offset.y, accuracy: 0.000001)
    }

    func testCoverageIncludesAllPagesAndUnlocatedRecordsWithoutMultiplyingObservers() async throws {
        try await withEditingFixture { f in
            let a = f.h.fields.photographerPersonID!, b = f.w.fields.photographerPersonID!
            let account = try await f.store.createSourceAccount(SourceAccountFields(personID: a, source: .ebird, username: "TEST FIXTURE map"))
            var locations: [UUID] = []
            for (index, code) in ["JP-19", "TH-10", "TW-TPE"].enumerated() {
                var place = LocationFields(name: "TEST FIXTURE \(index) 100% _")
                place.coordinatePrecision = index == 2 ? .withheld : .obscured
                if index != 2 { place.latitude = 35 + Double(index); place.longitude = 139 }
                let location = try await f.store.createLocation(place); locations.append(location.id)
                var observation = ObservationFields(observedOn: "2026-10-18"); observation.locationID = location.id
                observation.source = .ebird; observation.rawPayload = "{\"State/Province\":\"\(code)\"}"
                observation.sourceAccountID = account.id; observation.sourceRecordID = "S_MAP_\(index)"; observation.sourceItemKey = "TEST FIXTURE bird"
                observation.checklistID = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_MAP_\(index)", observedOn: "2026-10-18")).id
                _ = try await f.store.createObservation(observation, observerIDs: index == 0 ? [a, b] : [a])
            }
            var unlocated = ObservationFields(observedOn: "2026-10-18")
            unlocated.rawPayload = "{\"country_code\":\"SG\"}"
            _ = try await f.store.createObservation(unlocated, observerIDs: [a])
            let page = try await f.store.locationMap(limit: 1)
            let overview = try XCTUnwrap(page.overview)
            XCTAssertEqual(page.entries.count, 1); XCTAssertEqual(page.total, 3)
            XCTAssertEqual(overview.points.count, 2); XCTAssertEqual(page.locatedCount, 2)
            XCTAssertEqual(Set(overview.regions.map(\.code)), ["JP", "TH", "TW", "SG"])
            XCTAssertEqual(overview.regions.reduce(0) { $0 + $1.observationCount }, 4)
            XCTAssertEqual(overview.unassignedObservationCount, 1) // Pre-existing manual fixture.
            XCTAssertTrue(overview.points.allSatisfy { $0.precision == .obscured })
            let personal = try await f.store.locationMap(personID: b)
            XCTAssertEqual(personal.overview?.regions.map(\.code), ["JP"])
            XCTAssertEqual(personal.overview?.regions.first?.observationCount, 1)
            let search = try await f.store.locationMap(search: "1 100% _")
            XCTAssertEqual(search.overview?.regions.map(\.code), ["TH"])
            XCTAssertEqual(search.overview?.unassignedObservationCount, 0)
            let more = try await f.store.locationMap(limit: 1, offset: 1, includeOverview: false)
            XCTAssertNil(more.overview)
            let detail = try await f.store.locationMapEntry(id: locations[1], personID: a)
            XCTAssertEqual(detail?.observationCount, 1)
            assertCSVEqual(try await f.store.locationMapEntry(id: locations[1], personID: b)?.id, nil)
        }
    }

    func testImportedCSVHeaderVariantsAndUnknownRegionsRemainExplicit() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var rows: [[String: String]] = []
        for (index, code) in ["CN-11", "FR", "NOT A REGION"].enumerated() {
            var row = CSVFixture.row(name: "TEST FIXTURE \(index)", id: "S_MAP_\(index)")
            row["Location ID"] = "L_MAP_\(index)"; row["state_province"] = code
            rows.append(row)
        }
        let data = CSVFixture.encode(rows, headers: CSVFixture.headers.map { $0 == "State/Province" ? "state_province" : $0 })
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(data)))
        let before = try await f.store.observations()
        let page = try await f.store.locationMap(limit: 1)
        let overview = try XCTUnwrap(page.overview)
        XCTAssertEqual(overview.points.count, 3)
        XCTAssertEqual(Set(overview.regions.map(\.code)), ["CN", "FR"])
        XCTAssertEqual(overview.unassignedObservationCount, 1)
        assertCSVEqual(try await f.store.observations(), before)
        try await f.store.close()
    }
}
