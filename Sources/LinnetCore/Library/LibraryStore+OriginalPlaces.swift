import Foundation

/// The notes a change replaced, to put back.
public struct OriginalPlacesUndo: Sendable {
    public let personID: UUID
    let changes: [(photo: OriginalPhoto, from: OriginalPlaceNote?, to: OriginalPlaceNote?)]
    public var count: Int { changes.count }
    /// Whether any got another time, which its finished photos show too.
    public var changesTimes: Bool { changes.contains { $0.from?.capturedAt != $0.to?.capturedAt || $0.from?.offset != $0.to?.offset } }
}

extension LibraryStore {
    private static let placesPrefix = "original.place.v1."

    public func originalPlaces(personID: UUID) throws -> [OriginalNoteKey: OriginalPlaceNote] { try notes(Self.placesPrefix, personID: personID, as: OriginalPlaceNote.self) }

    /// Says when originals were taken, or which outing they are of (nil takes back what was said). A species already decided
    /// on one stays with it: decisions are kept by the time a photo was taken, so they move with it. The finished photos made
    /// from it show its corrected time too, and a RAW's is kept to be written into its .xmp (`pendingCaptureTimes`).
    @discardableResult
    public func setOriginalPlaces(_ notes: [(photo: OriginalPhoto, note: OriginalPlaceNote?)], personID: UUID) throws -> OriginalPlacesUndo {
        let db = try connection()
        correctedReads[personID] = nil; defer { correctedReads[personID] = nil }
        return try db.transaction {
            var changes: [(photo: OriginalPhoto, from: OriginalPlaceNote?, to: OriginalPlaceNote?)] = [], retimed: [(photo: OriginalPhoto, note: OriginalPlaceNote?, was: OriginalPlaceNote?)] = []
            for (photo, note) in notes {
                if let time = note?.capturedAt { guard time.count == 19, OutingPlacer.seconds(time) != nil, UnplacedPhotos.day(String(time.prefix(10))) != nil else { throw AtlasDataError.invalidField("capturedAt") } }
                let key = OriginalNoteKey(photo), before = try self.note(Self.placesPrefix, personID: personID, key, as: OriginalPlaceNote.self)
                var after = note
                if after?.capturedAt == nil { after?.offset = nil; after?.fraction = nil; after?.camera = nil }
                else { after?.fraction = photo.subsecond.map(OriginalIdentity.fraction).flatMap { $0.isEmpty ? nil : $0 }; after?.camera = ShotMatch.camera(photo.camera) }
                if after == OriginalPlaceNote() { after = nil }
                guard before != after else { continue }
                try setNote(Self.placesPrefix, personID: personID, key, after, database: db)
                func identity(_ note: OriginalPlaceNote?) -> OriginalIdentity? { (note?.capturedAt ?? photo.cameraTime).flatMap { OriginalIdentity(photo.corrected(to: $0)) } }
                if let old = identity(before), let new = identity(after), old != new {
                    try db.execute("UPDATE OR IGNORE originals SET captured_local=?,updated_at=?,revision=revision+1 WHERE person_id=? AND stem=? AND captured_local=? AND subsecond=?",
                                   [.text(new.capturedAt), .text(RecordTimestamp.encode(Date())), .text(personID.uuidString), .text(old.stem), .text(old.capturedAt), .text(old.subsecond)])
                }
                if before?.capturedAt != after?.capturedAt || before?.offset != after?.offset {
                    try keepPendingTime(photo, after, was: before, personID: personID, database: db)
                    retimed.append((photo, after, before))
                }
                changes.append((photo, before, after))
            }
            correctedReads[personID] = nil
            let have = try followOriginalTimes(retimed, personID: personID, database: db)
            // Exports that agree with them only now get the species decided on them.
            for (index, (photo, note, _)) in retimed.enumerated() where have.contains(index) {
                guard let identity = (note?.capturedAt ?? photo.cameraTime).flatMap({ OriginalIdentity(photo.corrected(to: $0)) }) else { continue }
                for row in try db.query("SELECT id FROM originals WHERE person_id=? AND stem=? AND captured_local=? AND subsecond=? AND deleted_at IS NULL",
                                        [.text(personID.uuidString), .text(photo.stem), .text(identity.capturedAt), .text(identity.subsecond)]) { _ = try syncInheritance(originalID: row.uuid("id"), database: db) }
            }
            return OriginalPlacesUndo(personID: personID, changes: changes)
        }
    }
    public func undoOriginalPlaces(_ undo: OriginalPlacesUndo) throws {
        try setOriginalPlaces(undo.changes.map { ($0.photo, $0.from) }, personID: undo.personID)
    }
}
