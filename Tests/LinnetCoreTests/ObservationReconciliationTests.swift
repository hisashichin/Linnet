import XCTest
@testable import LinnetCore

final class ObservationReconciliationTests: XCTestCase, @unchecked Sendable {
    private func row(_ name: String, count: String, submission: String = "S1001", details: String = "") -> [String: String] {
        var row = CSVFixture.row(name: name); row["Submission ID"] = submission; row["Count"] = count; row["Observation Details"] = details; return row
    }
    private func file(_ rows: [[String: String]]) throws -> ObservationImportFile { try ObservationCSVImporter.parse(CSVFixture.data(rows)) }

    func testRenameKeepsRecordLinksAndDropsOldSpecies() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(file([row("Bubulcus ibis", count: "3"), row("Alcedo atthis", count: "1")])))
        let original = try await f.store.observations().first { $0.fields.originalScientificName == "Bubulcus ibis" }!
        let mapping = try await f.store.taxonMappings().first { $0.fields.originalScientificName == "Bubulcus ibis" }!
        var taxon = TaxonFields(scientificName: "Bubulcus ibis"); taxon.rank = .species; taxon.status = .accepted
        try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, newTaxon: taxon)

        let renamed = try file([row("Ardea ibis", count: "3"), row("Alcedo atthis", count: "1")])
        // Other policies stay conservative but already report what differs.
        let plain = try await f.plan(renamed, policy: .updateSource)
        XCTAssertEqual(plain.renameCount, 1); XCTAssertEqual(plain.newCount, 1)
        let plan = try await f.plan(renamed, policy: .reconcileChecklists)
        XCTAssertEqual(plan.renameCount, 1); XCTAssertEqual(plan.withdrawalCount, 0); XCTAssertEqual(plan.newCount, 0); XCTAssertEqual(plan.changedCount, 1)
        let result = try await f.store.importObservations(plan)
        XCTAssertEqual(result.updated, 1); XCTAssertEqual(result.withdrawn, 0)
        let after = try await f.store.observations()
        XCTAssertEqual(after.count, 2)
        let moved = after.first { $0.id == original.id }!
        XCTAssertEqual(moved.fields.originalScientificName, "Ardea ibis")
        XCTAssertNil(moved.fields.taxonID); XCTAssertEqual(moved.fields.identificationStatus, .unidentified)
        let again = try await f.plan(renamed, policy: .reconcileChecklists)
        XCTAssertEqual(again.duplicateCount, 2); XCTAssertTrue(again.reconciliations.isEmpty)
    }

    func testDeletedEntryIsWithdrawnOnlyWhenAskedAndComesBackAsSameRecord() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let full = try file([row("Alcedo atthis", count: "1"), row("Vulpes vulpes", count: "2")])
        _ = try await f.store.importObservations(f.plan(full))
        let fox = try await f.store.observations().first { $0.fields.originalScientificName == "Vulpes vulpes" }!
        let short = try file([row("Alcedo atthis", count: "1")])
        _ = try await f.store.importObservations(f.plan(short, policy: .updateSource))
        assertCSVEqual(try await f.store.observations().count, 2)
        let result = try await f.store.importObservations(f.plan(short, policy: .reconcileChecklists))
        XCTAssertEqual(result.withdrawn, 1)
        assertCSVEqual(try await f.store.observations().map(\.id).contains(fox.id), false)
        let listed = try await f.store.withdrawnObservations()
        XCTAssertEqual(listed.map(\.id), [fox.id]); XCTAssertTrue(listed[0].bySource)
        _ = try await f.store.importObservations(f.plan(full))
        assertCSVEqual(try await f.store.observations().map(\.id).contains(fox.id), true)
        assertCSVEqual(try await f.store.withdrawnObservations().count, 0)
    }

    /// A file that lacks years of checklists takes them all out at once, and every one of them can be brought back.
    func testHoweverManyAreWithdrawnAllAreListedAndCounted() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let result = try await f.store.importObservations(f.plan(file((1...520).map { row("Alcedo atthis", count: "1", submission: "S\(3000 + $0)") })))
        XCTAssertEqual(result.inserted, 520)
        var ids: [UUID] = []
        while true { let page = try await f.store.observations(limit: 500, offset: ids.count); ids += page.map(\.id); if page.count < 500 { break } }
        XCTAssertEqual(ids.count, 520)
        assertCSVEqual(try await f.store.withdrawnObservationCount(), 0)
        try await f.store.withdrawObservations(ids, reason: "TEST")
        assertCSVEqual(try await Set(f.store.withdrawnObservations().map(\.id)), Set(ids)); assertCSVEqual(try await f.store.withdrawnObservationCount(), 520)
        try await f.store.restoreWithdrawnObservations([ids[0]]); assertCSVEqual(try await f.store.withdrawnObservationCount(), 519)
    }

    func testAmbiguousRenameIsNeverGuessedAndAnUnlistedChecklistIsWithdrawn() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(file([
            row("Alcedo atthis", count: "1"), row("Vulpes vulpes", count: "1"), row("Bubulcus ibis", count: "1", submission: "S2002")])))
        // Two disappear and two appear with equal counts: no pairing. S2002 is absent from the download: withdrawn as a whole.
        let plan = try await f.plan(file([row("Ceyx erithaca", count: "1"), row("Nyctereutes procyonoides", count: "1")]), policy: .reconcileChecklists)
        XCTAssertEqual(plan.renameCount, 0); XCTAssertEqual(plan.withdrawalCount, 3); XCTAssertEqual(plan.newCount, 2)
        XCTAssertEqual(plan.reconciliations.first { $0.submissionID == "S2002" }?.reason, "文件中已无此清单")
    }

    func testChecklistsMissingFromTheDownloadAreWithdrawnEvenWhenMany() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let rows = (0..<20).map { row("Alcedo atthis", count: "1", submission: "S\(5000 + $0)") }
        _ = try await f.store.importObservations(f.plan(file(rows)))
        // Lists merged on eBird: more than half disappear. The download is still the whole account, so they are withdrawn
        // once the person confirms (the check asks before any withdrawal; nothing makes this file look like the wrong one).
        let merged = try await f.plan(file(Array(rows.prefix(8))), policy: .reconcileChecklists)
        XCTAssertEqual(merged.withdrawalCount, 12); XCTAssertEqual(merged.missingChecklistCount, 12)
        XCTAssertNil(merged.doubt); XCTAssertTrue(merged.needsConfirmation); XCTAssertEqual(merged.withdrawalsApplied, 12)
        let kept = try await f.plan(file(Array(rows.prefix(8))), policy: .keepExisting)
        XCTAssertEqual(kept.withdrawalCount, 12, "reported for review under any policy")
        let result = try await f.store.importObservations(merged)
        XCTAssertEqual(result.withdrawn, 12)
        let remaining = try await f.store.observations()
        XCTAssertEqual(remaining.count, 8)
        // Withdrawals stay restorable, and a list that comes back in a later download returns as the same record.
        assertCSVEqual(try await f.store.importObservations(f.plan(file(rows), policy: .reconcileChecklists)).inserted, 12)
        let back = try await f.store.observations()
        XCTAssertEqual(back.count, 20)
    }

    func testManualWithdrawalSurvivesReimportAndCanBeRestored() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let source = try file([row("Alcedo atthis", count: "1"), row("Vulpes vulpes", count: "2")])
        _ = try await f.store.importObservations(f.plan(source))
        let target = try await f.store.observations().first { $0.fields.originalScientificName == "Vulpes vulpes" }!
        do { try await f.store.withdrawObservations([target.id], reason: " "); XCTFail() } catch { }
        try await f.store.withdrawObservations([target.id], reason: "误录")
        let plan = try await f.plan(source, policy: .reconcileChecklists)
        XCTAssertEqual(plan.conflictCount, 1); XCTAssertEqual(plan.newCount, 0)
        _ = try await f.store.importObservations(plan)
        assertCSVEqual(try await f.store.observations().count, 1)
        try await f.store.restoreWithdrawnObservations([target.id])
        assertCSVEqual(try await f.store.observations().count, 2)
        assertCSVEqual(try await f.plan(source).duplicateCount, 2)
    }

    func testChangedChecklistFieldsNoLongerDeadlockWhenAnEntryWasRemoved() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(file([row("Alcedo atthis", count: "1"), row("Vulpes vulpes", count: "2")])))
        var kept = row("Alcedo atthis", count: "1"); kept["Date"] = "2026-10-19"
        let stuck = try await f.plan(file([kept]), policy: .updateSource)
        XCTAssertEqual(stuck.conflictCount, 1)
        let plan = try await f.plan(file([kept]), policy: .reconcileChecklists)
        XCTAssertEqual(plan.conflictCount, 0); XCTAssertEqual(plan.withdrawalCount, 1)
        _ = try await f.store.importObservations(plan)
        let after = try await f.store.observations()
        XCTAssertEqual(after.map(\.fields.observedOn), ["2026-10-19"])
    }

    private func dated(_ name: String, submission: String, date: String) -> [String: String] {
        var row = row(name, count: "1", submission: submission); row["Date"] = date; return row
    }

    /// Another member's download, imported while this member is shown: nothing it lists is in the account, so the check
    /// asks first (its withdrawals and its new species' permanent numbers), and only importing anyway writes it.
    func testAnotherMembersDownloadIsAskedAboutBeforeItWithdrawsAnything() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let mine = (0..<30).map { dated("Alcedo atthis", submission: "S\(1000 + $0)", date: "2026-10-18") }
        let first = try await f.plan(file(mine), policy: .reconcileChecklists)
        XCTAssertNil(first.doubt, "an account with nothing yet: a first import is not doubtful"); XCTAssertFalse(first.needsConfirmation)
        _ = try await f.store.importObservations(first)
        let theirs = try await f.plan(file((0..<5).map { dated("Ardea alba", submission: "S\(9000 + $0)", date: "2026-11-02") }), policy: .reconcileChecklists)
        XCTAssertEqual(theirs.comparison.storedChecklists, 30); XCTAssertEqual(theirs.comparison.sharedChecklists, 0)
        XCTAssertEqual(theirs.doubt, .noSharedChecklist(stored: 30)); XCTAssertTrue(theirs.needsConfirmation)
        XCTAssertEqual(theirs.withdrawalsApplied, 30)
        // Under 保留已有记录 nothing is withdrawn, but the file would still put another person's records in this account.
        let kept = try await f.plan(file((0..<5).map { dated("Ardea alba", submission: "S\(9000 + $0)", date: "2026-11-02") }), policy: .keepExisting)
        XCTAssertEqual(kept.withdrawalsApplied, 0); XCTAssertTrue(kept.needsConfirmation)
    }

    /// An older download (it ends before the account's latest checklist) is asked about; the latest download is not, and
    /// asks only when it withdraws something.
    func testAnOlderDownloadIsAskedAboutAndTheLatestOnlyWhenItWithdraws() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let all = [dated("Alcedo atthis", submission: "S1", date: "2026-11-18"), dated("Ardea alba", submission: "S2", date: "2026-11-19"),
                   dated("Egretta garzetta", submission: "S3", date: "2026-12-02")]
        _ = try await f.store.importObservations(f.plan(file(all)))
        let older = try await f.plan(file(Array(all.prefix(2))), policy: .reconcileChecklists)
        XCTAssertEqual(older.doubt, .olderFile(fileLatest: "2026-11-19", storedLatest: "2026-12-02"))
        XCTAssertEqual(older.newCount + older.changedCount, 0); XCTAssertEqual(older.withdrawalsApplied, 1)
        let same = try await f.plan(file(all), policy: .reconcileChecklists)
        XCTAssertNil(same.doubt); XCTAssertFalse(same.needsConfirmation)
        let newer = try await f.plan(file(all + [dated("Corvus corone", submission: "S4", date: "2026-12-09")]), policy: .reconcileChecklists)
        XCTAssertNil(newer.doubt); XCTAssertFalse(newer.needsConfirmation, "new checklists only: nothing to ask")
        let deleted = try await f.plan(file([all[0], all[2]]), policy: .reconcileChecklists)
        XCTAssertNil(deleted.doubt); XCTAssertTrue(deleted.needsConfirmation, "a checklist deleted on eBird: asked once")
    }

    func testReidentifiedINaturalistRecordDoesNotKeepOldSpecies() {
        var old = ObservationFields(observedOn: "2026-10-18"); old.originalScientificName = "Alcedo atthis"; old.originalTaxonID = "1"
        var new = old; XCTAssertFalse(ObservationImportPlanner.identityChanged(old, new))
        new.originalScientificName = "Ceyx erithaca"; XCTAssertTrue(ObservationImportPlanner.identityChanged(old, new))
    }
}
