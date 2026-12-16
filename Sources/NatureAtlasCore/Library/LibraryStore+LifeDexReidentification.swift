import Foundation

/// A sighting eBird re-identified: the species it first numbered (`fromTaxonID`, `keptNumber`) has no record left, and
/// the species it now names was given the newest number (`releasedNumber`) for that same record. Applied, the new
/// species takes the old number and the newest one is given back, so the numbers stay in the order species joined.
public struct LifeDexReidentification: Equatable, Sendable, Identifiable {
    public var id: UUID { keptEntryID }
    public let personID: UUID
    public let keptEntryID: UUID
    public let keptNumber: Int
    public let fromTaxonID: UUID
    public let releasedEntryID: UUID
    public let releasedNumber: Int
    public let toTaxonID: UUID
}

extension LibraryStore {
    /// The re-identifications that can be applied now, one per person at most (only the newest number is given back).
    public func lifeDexReidentifications() throws -> [LifeDexReidentification] {
        let db = try connection()
        return try db.readTransaction { try Self.reidentifications(db) }
    }

    static func reidentifications(_ db: SQLiteConnection) throws -> [LifeDexReidentification] {
        var found: [LifeDexReidentification] = []
        for profile in try db.query("SELECT person_id,next_number FROM lifedex_profiles ORDER BY person_id") {
            let person = try profile.uuid("person_id"), next = Int(try profile.integer("next_number"))
            let rows = try db.query("SELECT * FROM lifedex_entries WHERE person_id=? ORDER BY permanent_number", [.text(person.uuidString)])
            guard let newest = rows.last, Int(try newest.integer("permanent_number")) == next - 1 else { continue }
            let newestAward = try JSONDecoder().decode(LifeDexState.self, from: Data(newest.string("award_json").utf8))
            let newRecords = Set((newestAward.discovery?.evidence ?? []).map(\.recordID))
            guard !newRecords.isEmpty else { continue }
            let query = try LifeDexEvidenceQuery(database: db, personIDs: [person])
            // The newest species must still stand on that record, or there is nothing to carry over.
            guard query.state(personID: person, taxonID: try newest.uuid("taxon_id")).discovery != nil else { continue }
            for old in rows.dropLast() {
                let award = try JSONDecoder().decode(LifeDexState.self, from: Data(old.string("award_json").utf8))
                let oldRecords = Set((award.discovery?.evidence ?? []).map(\.recordID) + award.evidence.map(\.recordID))
                guard newRecords.isSubset(of: oldRecords), query.state(personID: person, taxonID: try old.uuid("taxon_id")).evidence.isEmpty else { continue }
                found.append(LifeDexReidentification(personID: person, keptEntryID: try old.uuid("id"), keptNumber: Int(try old.integer("permanent_number")),
                    fromTaxonID: try old.uuid("taxon_id"), releasedEntryID: try newest.uuid("id"), releasedNumber: next - 1, toTaxonID: try newest.uuid("taxon_id")))
                break
            }
        }
        return found
    }

    /// After a safety snapshot of the database, in one transaction: the old entry takes the new species and its award, the newest entry is
    /// removed and its number given back, and the correction is written to its own audit table. The ledger's guards
    /// are lifted only inside this transaction and restored before it commits.
    public func applyLifeDexReidentification(_ item: LifeDexReidentification, reason: String) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        try DataValidation.nonempty(reason, "reviewReason")
        let db = try connection()
        guard try db.readTransaction({ try Self.reidentifications(db) }).contains(item) else { throw LifeDexError.staleReidentification }
        let snapshot = try safetySnapshot("reidentification")
        try db.transaction {
            guard try Self.reidentifications(db).contains(item) else { throw LifeDexError.staleReidentification }
            guard let released = try db.query("SELECT * FROM lifedex_entries WHERE id=?", [.text(item.releasedEntryID.uuidString)]).first,
                  let kept = try db.query("SELECT * FROM lifedex_entries WHERE id=?", [.text(item.keptEntryID.uuidString)]).first else { throw LifeDexError.staleReidentification }
            let now = RecordTimestamp.encode(Date())
            let payload: [String: String] = ["keptAward": try kept.string("award_json"), "keptState": try kept.string("state_json"),
                                             "releasedAward": try released.string("award_json"), "releasedRun": try released.string("awarded_run_id"),
                                             "backup": snapshot.path]
            try db.execute("DROP TRIGGER lifedex_identity_immutable")
            try db.execute("DROP TRIGGER lifedex_entries_no_delete")
            try db.execute("DROP TRIGGER lifedex_profiles_no_rewind")
            try db.execute("DELETE FROM lifedex_entries WHERE id=?", [.text(item.releasedEntryID.uuidString)])
            try db.execute("UPDATE lifedex_entries SET taxon_id=?,award_json=?,state_json=?,updated_at=?,revision=revision+1 WHERE id=?", [
                .text(item.toTaxonID.uuidString), .text(try released.string("award_json")), .text(try released.string("state_json")), .text(now), .text(item.keptEntryID.uuidString)])
            try db.execute("UPDATE lifedex_profiles SET next_number=? WHERE person_id=?", [.integer(Int64(item.releasedNumber)), .text(item.personID.uuidString)])
            try db.executeScript(LifeDexSchema.guards)
            try db.executeScript(LifeDexSchema.rewindGuard)
            try db.execute("INSERT INTO lifedex_reidentifications(id,person_id,entry_id,permanent_number,from_taxon_id,to_taxon_id,released_number,reason,payload_json,recorded_at) VALUES (?,?,?,?,?,?,?,?,?,?)", [
                .text(UUID().uuidString), .text(item.personID.uuidString), .text(item.keptEntryID.uuidString), .integer(Int64(item.keptNumber)),
                .text(item.fromTaxonID.uuidString), .text(item.toTaxonID.uuidString), .integer(Int64(item.releasedNumber)), .text(reason),
                .text(try ImportCanonical.json(payload)), .text(now)])
        }
    }
}

/// A number kept through a change of identification, as the ledger's audit has it.
public struct LifeDexCarryOver: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let personID: UUID
    public let number: Int
    public let from: Taxon
    public let to: Taxon
    public let recordedAt: String
}

extension LibraryStore {
    /// Before new species are numbered: one that stands on the very sighting an older species was numbered for, with
    /// nothing else left of that species, is the same entry under its right name and keeps the number (the rule of
    /// 2026-12-06, done by itself since 2026-12-16: waiting to be asked lost the number to the next new species).
    /// Anything less certain gets a number of its own: the old species still has a record or photo, or one waiting to
    /// be confirmed; the new one was first met elsewhere; the old one's records went to two species.
    /// A safety snapshot first, then one transaction; each is written to the audit, where `released_number` 0 says that
    /// no number was given back.
    func carryOverReidentifiedSpecies(personIDs: Set<UUID>) throws {
        let db = try connection()
        struct Carry { let entry: SQLiteRow; let person: UUID; let from: UUID; let to: UUID; let state: LifeDexState }
        func found() throws -> [Carry] {
            let query = try LifeDexEvidenceQuery(database: db, personIDs: personIDs)
            return try personIDs.sorted { $0.uuidString < $1.uuidString }.flatMap { person -> [Carry] in
                let rows = try db.query("SELECT * FROM lifedex_entries WHERE person_id=? ORDER BY permanent_number", [.text(person.uuidString)])
                let numbered = try Set(rows.map { try $0.uuid("taxon_id") })
                let new = query.states.filter { $0.key.personID == person && !numbered.contains($0.key.taxonID) && $0.value.canAllocateNumber }
                guard !new.isEmpty else { return [] }
                var pairs: [(row: SQLiteRow, from: UUID, to: UUID, state: LifeDexState)] = []
                for row in rows {
                    let from = try row.uuid("taxon_id")
                    guard query.state(personID: person, taxonID: from).evidence.isEmpty,
                          !query.reviews.contains(where: { $0.taxonID == from && $0.recordID != nil && ($0.personID == nil || $0.personID == person) }) else { continue }
                    let award = try JSONDecoder().decode(LifeDexState.self, from: Data(row.string("award_json").utf8))
                    let records = Set((award.discovery?.evidence ?? []).map(\.recordID) + award.evidence.map(\.recordID))
                    for (key, state) in new {
                        let stands = Set(state.discovery!.evidence.map(\.recordID))
                        if !stands.isEmpty, stands.isSubset(of: records) { pairs.append((row, from, key.taxonID, state)) }
                    }
                }
                return pairs.filter { pair in pairs.filter { $0.from == pair.from || $0.to == pair.to }.count == 1 }
                    .map { Carry(entry: $0.row, person: person, from: $0.from, to: $0.to, state: $0.state) }
            }
        }
        guard try !db.readTransaction(found).isEmpty else { return }
        let snapshot = try safetySnapshot("reidentification")
        try db.transaction {
            let now = RecordTimestamp.encode(Date()), encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let carries = try found()
            try db.execute("DROP TRIGGER lifedex_identity_immutable")
            for carry in carries {
                let id = try carry.entry.string("id"), payload: [String: String] = ["keptAward": try carry.entry.string("award_json"), "keptState": try carry.entry.string("state_json"), "backup": snapshot.path]
                // Its saved state stays the old one, so the admission that follows takes it up and records the run.
                try db.execute("UPDATE lifedex_entries SET taxon_id=?,award_json=?,updated_at=?,revision=revision+1 WHERE id=?",
                               [.text(carry.to.uuidString), .text(String(decoding: try encoder.encode(carry.state), as: UTF8.self)), .text(now), .text(id)])
                try db.execute("INSERT INTO lifedex_reidentifications(id,person_id,entry_id,permanent_number,from_taxon_id,to_taxon_id,released_number,reason,payload_json,recorded_at) VALUES (?,?,?,?,?,?,0,?,?,?)", [
                    .text(UUID().uuidString), .text(carry.person.uuidString), .text(id), .integer(try carry.entry.integer("permanent_number")), .text(carry.from.uuidString), .text(carry.to.uuidString),
                    .text("改鉴定后自动沿用原编号"), .text(try ImportCanonical.json(payload)), .text(now)])
            }
            try db.executeScript(LifeDexSchema.identityGuard)
        }
    }

    /// Every number kept so far, oldest first, or those kept since a moment (an import's start).
    public func lifeDexCarryOvers(since: Date? = nil) throws -> [LifeDexCarryOver] {
        let db = try connection()
        return try db.query("SELECT * FROM lifedex_reidentifications WHERE recorded_at>=? ORDER BY recorded_at,rowid", [.text(since.map(RecordTimestamp.encode) ?? "")]).map {
            try LifeDexCarryOver(id: $0.uuid("id"), personID: $0.uuid("person_id"), number: Int($0.integer("permanent_number")),
                                 from: ArchiveRepository.record(TaxonFields.self, id: $0.uuid("from_taxon_id"), in: db),
                                 to: ArchiveRepository.record(TaxonFields.self, id: $0.uuid("to_taxon_id"), in: db), recordedAt: $0.string("recorded_at"))
        }
    }
}
