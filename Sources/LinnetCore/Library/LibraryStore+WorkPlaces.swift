import Foundation

/// What was said before of finished photos' outing or time, to put back.
public struct WorkPlacesUndo: Sendable {
    struct Change: Sendable { let photoID: UUID; let outing: OutingKey?; let time: String?; let offset: Int64? }
    let changes: [Change]
    public var count: Int { changes.count }
}

/// Which outing a finished photo is of, said by a person: one row each in `library_metadata`, as for the originals. Its time is
/// corrected in its own record, where 编辑照片 corrects it. The files stay as they are.
extension LibraryStore {
    private static let workPlacePrefix = "work.place.v1."

    func workPlaces(database db: SQLiteConnection) throws -> [UUID: OutingKey] {
        var result: [UUID: OutingKey] = [:]
        for row in try db.query("SELECT key,value FROM library_metadata WHERE key>=? AND key<?", [.text(Self.workPlacePrefix), .text("work.place.v1/")]) {
            guard let id = UUID(uuidString: String(try row.string("key").dropFirst(Self.workPlacePrefix.count))) else { continue }
            result[id] = try? JSONDecoder().decode(OutingKey.self, from: Data(row.string("value").utf8))
        }
        return result
    }
    private func setWorkPlace(_ id: UUID, _ outing: OutingKey?, database db: SQLiteConnection) throws {
        let key = SQLiteValue.text(Self.workPlacePrefix + id.uuidString)
        guard let outing else { try db.execute("DELETE FROM library_metadata WHERE key=?", [key]); return }
        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, .text(try ImportCanonical.json(outing))])
    }

    /// Says which outing finished photos are of, whatever their time and position.
    public func setWorkOuting(_ ids: [UUID], _ outing: OutingKey) throws -> WorkPlacesUndo { try changeWorks(ids.map { ($0, outing, nil) }) }
    /// Takes back which outing they were said to be of: they go where their own time and position put them.
    public func forgetWorkOuting(_ ids: [UUID]) throws -> WorkPlacesUndo { try changeWorks(ids.map { ($0, nil, nil) }) }
    /// The finished photos a person put into an outing.
    public func worksPlacedByHand() throws -> Set<UUID> { try Set(workPlaces(database: connection()).keys) }
    /// Says when finished photos were taken (nil: what the file says); which outing they are of follows from that.
    public func setWorkTimes(_ times: [(id: UUID, time: String?)]) throws -> WorkPlacesUndo { try changeWorks(times.map { ($0.id, nil, .some(($0.time, nil))) }) }
    public func undoWorkPlaces(_ undo: WorkPlacesUndo) throws { _ = try changeWorks(undo.changes.map { ($0.photoID, $0.outing, .some(($0.time, $0.offset))) }) }

    private func changeWorks(_ changes: [(id: UUID, outing: OutingKey?, time: (String?, Int64?)?)]) throws -> WorkPlacesUndo {
        let db = try connection()
        return try db.transaction {
            let known = try workPlaces(database: db)
            return WorkPlacesUndo(changes: try changes.map { change in
                let photo = try ArchiveRepository.record(PhotoFields.self, id: change.id, in: db)
                try setWorkPlace(change.id, change.outing, database: db)
                if let (time, offset) = change.time, photo.fields.correctedCaptureLocal != time || photo.fields.correctedOffsetMinutes != offset {
                    var fields = photo.fields; fields.correctedCaptureLocal = time; fields.correctedOffsetMinutes = offset
                    _ = try updateImportedFields(fields, id: photo.id, revision: photo.metadata.revision, database: db)
                }
                return .init(photoID: change.id, outing: known[change.id], time: photo.fields.correctedCaptureLocal, offset: photo.fields.correctedOffsetMinutes)
            })
        }
    }
}
