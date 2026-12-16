import Foundation

public struct LifeDexReviewRecord: Identifiable, Sendable {
    public var id: String { selection.kind.rawValue + "." + selection.recordID.uuidString }
    public let selection: LifeDexEvidenceSelection
    public let sourceFingerprint: String
    public let observation: Observation?
    public let photo: Photo?
    public let taxa: [Taxon]
    public let owners: [Person]
    public let location: Location?
    public let assessment: LifeDexEvidenceAssessment?
    public let issues: [LifeDexReviewItem]
    /// Delegated to the same Core eligibility query used by numbering, without approving provenance.
    public let canConfirmProvenance: Bool
}

extension LibraryStore {
    /// Presentation context for the existing review reasons. Never assesses or numbers evidence.
    public func lifeDexReviewRecords(personIDs: [UUID]) throws -> [LifeDexReviewRecord] {
        let db = try connection()
        return try db.readTransaction {
            let selected = Set(personIDs)
            guard !selected.isEmpty else { throw LifeDexError.invalidScope }
            let query = try LifeDexEvidenceQuery(database: db, personIDs: selected)
            let issues = Dictionary(grouping: query.reviews.filter { $0.recordID != nil && $0.evidenceKind != nil }, by: { $0.evidenceKind!.rawValue + "." + $0.recordID!.uuidString })
            let assessments = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM lifedex_evidence_assessments").map { row in
                let value = try LifeDexEvidenceQuery.assessment(row); return (value.kind.rawValue + "." + value.recordID.uuidString, value)
            })
            var records: [LifeDexReviewRecord] = []
            func location(_ id: UUID?) throws -> Location? {
                guard let id, let row = try db.query("SELECT * FROM locations WHERE id=? AND deleted_at IS NULL", [.text(id.uuidString)]).first else { return nil }
                return try ArchiveRepository.decode(LocationFields.self, row)
            }
            for row in try db.query("SELECT * FROM observations WHERE deleted_at IS NULL ORDER BY observed_on,id") {
                let observation = try ArchiveRepository.decode(ObservationFields.self, row), key = "observation." + observation.id.uuidString
                let owners = try db.query("SELECT person_id FROM observation_observers WHERE observation_id=? AND deleted_at IS NULL ORDER BY person_id", [.text(observation.id.uuidString)]).compactMap { try query.people[$0.uuid("person_id")] }
                guard owners.contains(where: { selected.contains($0.id) }) || issues[key] != nil else { continue }
                records.append(try LifeDexReviewRecord(selection: LifeDexEvidenceSelection(kind: .observation, recordID: observation.id), sourceFingerprint: LifeDexEvidenceQuery.sourceFingerprint(.observation, id: observation.id, database: db), observation: observation, photo: nil,
                    taxa: observation.fields.taxonID.flatMap { query.taxa[$0] }.map { [$0] } ?? [], owners: owners, location: location(observation.fields.locationID), assessment: assessments[key], issues: issues[key] ?? [], canConfirmProvenance: query.provenanceReviewable.contains(key)))
            }
            for photo in query.photos.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) where photo.fields.mediaRole == .personal {
                let key = "photo." + photo.id.uuidString, owners = photo.fields.photographerPersonID.flatMap { query.people[$0] }.map { [$0] } ?? []
                guard owners.contains(where: { selected.contains($0.id) }) || issues[key] != nil else { continue }
                let taxa = try db.query("SELECT taxon_id FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL ORDER BY taxon_id", [.text(photo.id.uuidString)]).compactMap { try query.taxa[$0.uuid("taxon_id")] }
                records.append(try LifeDexReviewRecord(selection: LifeDexEvidenceSelection(kind: .photo, recordID: photo.id), sourceFingerprint: LifeDexEvidenceQuery.sourceFingerprint(.photo, id: photo.id, database: db), observation: nil, photo: photo, taxa: taxa, owners: owners, location: location(photo.fields.locationID), assessment: assessments[key], issues: issues[key] ?? [], canConfirmProvenance: query.provenanceReviewable.contains(key)))
            }
            return records
        }
    }

    /// Explicit owner correction with an optimistic token; never infers provenance or moves numbers.
    public func correctLifeDexOwnership(_ selection: LifeDexEvidenceSelection, personIDs: [UUID], expectedFingerprint: String, reason: String) throws {
        try DataValidation.nonempty(reason, "reviewReason")
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        try db.transaction {
            guard try LifeDexEvidenceQuery.sourceFingerprint(selection.kind, id: selection.recordID, database: db) == expectedFingerprint else { throw LifeDexError.stalePreview }
            let ids = Set(personIDs), people = try ConfigurationRepository.people(db)
            guard !ids.isEmpty, ids.allSatisfy({ id in people.contains { $0.id == id && $0.isActive && !LifeDexEvidenceQuery.isTestLabel($0.displayName) } }), selection.kind != .photo || ids.count == 1 else { throw LifeDexError.invalidScope }
            let now = RecordTimestamp.encode(Date())
            let before: [UUID]
            switch selection.kind {
            case .observation:
                _ = try ArchiveRepository.record(ObservationFields.self, id: selection.recordID, in: db)
                let links = try db.query("SELECT * FROM observation_observers WHERE observation_id=?", [.text(selection.recordID.uuidString)]).map { try ArchiveRepository.decode(ObserverFields.self, $0) }
                before = links.filter { $0.metadata.deletedAt == nil }.map { $0.fields.personID }
                for link in links {
                    let shouldBeActive = ids.contains(link.fields.personID)
                    if shouldBeActive == (link.metadata.deletedAt == nil) { continue }
                    try db.execute("UPDATE observation_observers SET deleted_at=?,updated_at=?,revision=revision+1 WHERE id=?", [shouldBeActive ? .null : .text(now), .text(now), .text(link.id.uuidString)])
                }
                for id in ids where !links.contains(where: { $0.fields.personID == id }) {
                    _ = try ArchiveRepository.insert(ObserverFields(observationID: selection.recordID, personID: id), into: db, origin: manifest.originDeviceID)
                }
            case .photo:
                let photo = try ArchiveRepository.record(PhotoFields.self, id: selection.recordID, in: db)
                guard photo.fields.mediaRole == .personal else { throw AtlasDataError.invalidRelationship }
                before = photo.fields.photographerPersonID.map { [$0] } ?? []
                if Set(before) != ids {
                    var fields = photo.fields; fields.photographerPersonID = ids.first!
                    _ = try updateImportedFields(fields, id: photo.id, revision: photo.metadata.revision, database: db)
                }
            }
            if Set(before) == ids { return }
            struct Audit: Encodable { let operation: String; let selection: LifeDexEvidenceSelection; let before: [UUID]; let after: [UUID]; let reason: String; let originalFingerprint: String }
            let audit = Audit(operation: "ownershipCorrection", selection: selection, before: before.sorted { $0.uuidString < $1.uuidString }, after: ids.sorted { $0.uuidString < $1.uuidString }, reason: reason, originalFingerprint: expectedFingerprint)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try db.execute("INSERT INTO lifedex_events(id,kind,payload_json,recorded_at) VALUES (?,'assessment',?,?)", [.text(UUID().uuidString), .text(String(decoding: try encoder.encode(audit), as: UTF8.self)), .text(now)])
        }
    }
}
