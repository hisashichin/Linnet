import Foundation

/// Remembers exactly which links a removal detached, so restoring is lossless.
private struct PhotoRemoval: Codable {
    static let prefix = "photo.removed.v1."
    struct Link: Codable { let table: String; let id: UUID; let wasCover: Bool }
    let reason: String
    let removedAt: String
    let links: [Link]
}

public struct RemovedPhoto: Identifiable, Sendable {
    public var id: UUID { photo.id }
    public let photo: Photo
    public let reason: String
    public let removedAt: String
}

extension LibraryStore {
    /// Takes photos out of the archive. The JPEG stays inside the library and issued numbers are untouched.
    @discardableResult
    public func removePhotos(_ targets: [PhotoEditToken], reason: String) throws -> Int {
        try DataValidation.nonempty(reason, "reason")
        guard !targets.isEmpty, targets.count <= 500, !isImportingPhotos else { throw PhotoEditingError.invalid(L("每批请选择 1–500 张照片。")) }
        let db = try connection()
        return try db.transaction {
            for target in targets {
                guard try photoDetail(id: target.photoID).editToken == target else { throw PhotoEditingError.stale }
                let now = RecordTimestamp.encode(Date()), id = SQLiteValue.text(target.photoID.uuidString)
                var links: [PhotoRemoval.Link] = []
                for table in ["photo_taxa", "photo_observations", "photo_sessions"] {
                    let isTaxon = table == "photo_taxa"
                    for row in try db.query("SELECT * FROM \(table) WHERE photo_id=? AND deleted_at IS NULL", [id]) {
                        links.append(.init(table: table, id: try row.uuid("id"), wasCover: try isTaxon && row.integer("is_representative") == 1))
                    }
                    try db.execute("UPDATE \(table) SET deleted_at=?,updated_at=?,revision=revision+1\(isTaxon ? ",is_representative=0" : "") WHERE photo_id=? AND deleted_at IS NULL", [.text(now), .text(now), id])
                }
                try db.execute("UPDATE photos SET deleted_at=?,updated_at=?,revision=revision+1 WHERE id=? AND revision=? AND deleted_at IS NULL", [.text(now), .text(now), id, .integer(target.revision)])
                guard db.changedRowCount == 1 else { throw PhotoEditingError.stale }
                let note = PhotoRemoval(reason: reason.trimmingCharacters(in: .whitespacesAndNewlines), removedAt: now, links: links)
                try taxonomyMetadata(PhotoRemoval.prefix + target.photoID.uuidString, value: ImportCanonical.json(note), database: db)
            }
            return targets.count
        }
    }

    /// All of them, newest first: what is not listed cannot be brought back.
    public func removedPhotos() throws -> [RemovedPhoto] {
        try connection().query("""
            SELECT p.*,v.value AS removal FROM photos p JOIN library_metadata v ON v.key=?||p.id
            WHERE p.deleted_at IS NOT NULL ORDER BY p.deleted_at DESC,p.id
            """, [.text(PhotoRemoval.prefix)]).map {
            let note = try JSONDecoder().decode(PhotoRemoval.self, from: Data($0.string("removal").utf8))
            return try RemovedPhoto(photo: ArchiveRepository.decode(PhotoFields.self, $0), reason: note.reason, removedAt: note.removedAt)
        }
    }

    public func removedPhotoCount() throws -> Int {
        try Int(connection().query("SELECT COUNT(*) AS n FROM photos p JOIN library_metadata v ON v.key=?||p.id WHERE p.deleted_at IS NOT NULL",
                                   [.text(PhotoRemoval.prefix)]).first!.integer("n"))
    }

    /// A small picture of a removed photo for 已作废与已移除: the thumbnail kept in the library, else one made from its
    /// file when that is still there. Only reads; a photo that was not removed is refused.
    public func removedPhotoThumbnail(id: UUID, maxPixelSize: Int = 160) throws -> Data {
        let db = try connection()
        guard try isRemovedPhoto(id, database: db),
              let row = try db.query("SELECT * FROM photos WHERE id=? AND deleted_at IS NOT NULL", [.text(id.uuidString)]).first else { throw AtlasDataError.recordNotFound }
        let photo = try ArchiveRepository.decode(PhotoFields.self, row)
        let files = ManagedPhotoFiles(root: layout.root)
        if let url = try? files.validatedURL("Thumbnails/\(id.uuidString).jpg"), let data = try? Data(contentsOf: url) { return data }
        let file = try workFileURL(photo.fields)
        guard FileManager.default.fileExists(atPath: file.path) else { throw photo.fields.storage == .folder ? WorksFolderError.fileMissing : AtlasDataError.recordNotFound }
        return try JPEGInspector.previewJPEG(file, maxPixelSize: min(640, max(64, maxPixelSize)))
    }

    public func restoreRemovedPhotos(_ ids: [UUID]) throws {
        guard !ids.isEmpty, !isImportingPhotos else { throw AtlasDataError.invalidField("photos") }
        let db = try connection()
        try DataValidation.translateConstraints { try db.transaction { for id in Set(ids) { try reviveRemovedPhoto(id, database: db) } } }
    }

    func isRemovedPhoto(_ id: UUID, database db: SQLiteConnection) throws -> Bool {
        try !db.query("SELECT key FROM library_metadata WHERE key=?", [.text(PhotoRemoval.prefix + id.uuidString)]).isEmpty
    }

    func reviveRemovedPhoto(_ id: UUID, database db: SQLiteConnection) throws {
        let key = PhotoRemoval.prefix + id.uuidString
        guard let row = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first else { throw AtlasDataError.recordNotFound }
        let note = try JSONDecoder().decode(PhotoRemoval.self, from: Data(row.string("value").utf8)), now = RecordTimestamp.encode(Date())
        try db.execute("UPDATE photos SET deleted_at=NULL,updated_at=?,revision=revision+1 WHERE id=? AND deleted_at IS NOT NULL", [.text(now), .text(id.uuidString)])
        guard db.changedRowCount == 1 else { throw PhotoEditingError.stale }
        for link in note.links where ["photo_taxa", "photo_observations", "photo_sessions"].contains(link.table) {
            // A cover chosen since then wins; the restored photo does not displace it.
            let cover = link.wasCover ? ",is_representative=CASE WHEN EXISTS(SELECT 1 FROM photo_taxa x WHERE x.taxon_id=photo_taxa.taxon_id AND x.is_representative=1 AND x.deleted_at IS NULL) THEN 0 ELSE 1 END" : ""
            try db.execute("UPDATE \(link.table) SET deleted_at=NULL,updated_at=?,revision=revision+1\(cover) WHERE id=? AND photo_id=?", [.text(now), .text(link.id.uuidString), .text(id.uuidString)])
        }
        try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(key)])
    }
}
