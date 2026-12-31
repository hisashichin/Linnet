import Foundation

/// Kept in library_metadata next to the soft-deleted record; the record itself keeps its UUID and links.
struct ObservationWithdrawal: Codable {
    static let prefix = "observation.withdrawn.v1."
    let reason: String
    let bySource: Bool
    let withdrawnAt: String
}

extension LibraryStore {
    /// The record stops counting as evidence. Issued numbers, photos and the record's history all stay.
    public func withdrawObservations(_ ids: [UUID], reason: String) throws {
        try DataValidation.nonempty(reason, "reason")
        guard !ids.isEmpty, !isImportingPhotos else { throw AtlasDataError.invalidField("observations") }
        let db = try connection()
        try db.transaction {
            for id in Set(ids) {
                let record = try ArchiveRepository.record(ObservationFields.self, id: id, in: db)
                try withdraw(id, revision: record.metadata.revision, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines), bySource: false, database: db)
            }
        }
    }

    public func restoreWithdrawnObservations(_ ids: [UUID]) throws {
        guard !ids.isEmpty, !isImportingPhotos else { throw AtlasDataError.invalidField("observations") }
        let db = try connection()
        try DataValidation.translateConstraints { try db.transaction { for id in Set(ids) { try reviveWithdrawn(id, database: db) } } }
    }

    /// All of them, newest first: what is not listed cannot be brought back.
    public func withdrawnObservations() throws -> [WithdrawnObservation] {
        try connection().query("""
            SELECT o.*,v.value AS withdrawal FROM observations o JOIN library_metadata v ON v.key=?||o.id
            WHERE o.deleted_at IS NOT NULL ORDER BY o.deleted_at DESC,o.id
            """, [.text(ObservationWithdrawal.prefix)]).map {
            let note = try JSONDecoder().decode(ObservationWithdrawal.self, from: Data($0.string("withdrawal").utf8))
            return try WithdrawnObservation(observation: ArchiveRepository.decode(ObservationFields.self, $0), reason: note.reason, bySource: note.bySource, withdrawnAt: note.withdrawnAt)
        }
    }

    public func withdrawnObservationCount() throws -> Int {
        try Int(connection().query("SELECT COUNT(*) AS n FROM observations o JOIN library_metadata v ON v.key=?||o.id WHERE o.deleted_at IS NOT NULL",
                                   [.text(ObservationWithdrawal.prefix)]).first!.integer("n"))
    }

    func withdraw(_ id: UUID, revision: Int64, reason: String, bySource: Bool, database db: SQLiteConnection) throws {
        let now = RecordTimestamp.encode(Date())
        try db.execute("UPDATE observations SET deleted_at=?,updated_at=?,revision=revision+1 WHERE id=? AND revision=? AND deleted_at IS NULL",
                       [.text(now), .text(now), .text(id.uuidString), .integer(revision)])
        guard db.changedRowCount == 1 else { throw ObservationImportError.stalePreview }
        try taxonomyMetadata(ObservationWithdrawal.prefix + id.uuidString,
                             value: ImportCanonical.json(ObservationWithdrawal(reason: reason, bySource: bySource, withdrawnAt: now)), database: db)
    }

    func reviveWithdrawn(_ id: UUID, database db: SQLiteConnection) throws {
        let key = ObservationWithdrawal.prefix + id.uuidString
        guard !(try db.query("SELECT key FROM library_metadata WHERE key=?", [.text(key)])).isEmpty else { throw AtlasDataError.recordNotFound }
        try db.execute("UPDATE observations SET deleted_at=NULL,updated_at=?,revision=revision+1 WHERE id=? AND deleted_at IS NOT NULL",
                       [.text(RecordTimestamp.encode(Date())), .text(id.uuidString)])
        guard db.changedRowCount == 1 else { throw ObservationImportError.stalePreview }
        try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(key)])
    }
}
