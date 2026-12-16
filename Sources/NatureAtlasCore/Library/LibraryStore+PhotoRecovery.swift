import Darwin
import Foundation

extension LibraryStore {
    /// Replays only persisted, verified staged bytes. It never guesses at or rewrites a source file.
    public func recoverPhotoImports() throws -> Int {
        guard !isImportingPhotos else { throw PhotoImportError.busy }
        let files = ManagedPhotoFiles(root: layout.root)
        let lock = try files.acquireImportLock(); defer { Darwin.close(lock) }
        isImportingPhotos = true; defer { isImportingPhotos = false }
        let db = try connection()
        let batches = try db.query("SELECT id FROM photo_import_batches WHERE status IN ('running','interrupted','needs_review') AND deleted_at IS NULL ORDER BY created_at,id").map { try $0.uuid("id") }
        var recovered = 0
        for batch in batches {
            try db.execute("UPDATE photo_import_batches SET status='interrupted',updated_at=?,revision=revision+1 WHERE id=?",
                [.text(RecordTimestamp.encode(Date())), .text(batch.uuidString)])
            let rows = try db.query("SELECT * FROM photo_import_items WHERE batch_id=? ORDER BY created_at,id", [.text(batch.uuidString)])
            for row in rows {
                let id = try row.uuid("id"); let status = try row.string("status")
                guard !["duplicate", "failed", "cancelled"].contains(status) else { continue }
                do {
                    if try row.optionalString("fields_json") == nil {
                        let hash = try row.string("expected_sha256")
                        if let duplicate = try db.query("SELECT id FROM photos WHERE sha256=? AND file_state='ready' AND deleted_at IS NULL", [.text(hash)]).first {
                            let photoID = try duplicate.uuid("id")
                            if (try? verifyDuplicate(photoID, expectedHash: hash, files: files, database: db)) != nil {
                                try PhotoImportRepository.updateItem(id, status: "duplicate", photoID: photoID, in: db)
                            } else { try PhotoImportRepository.updateItem(id, status: "failed", message: "此照片的原文件仍缺失或损坏，请重新选择原文件导入。", in: db) }
                        } else {
                            try PhotoImportRepository.updateItem(id, status: "failed", message: "本项尚未通过导入预览，请重新选择并检查归属。", in: db)
                        }
                        continue
                    }
                    let photoID = try row.uuid("reserved_photo_id")
                    let stage = "ImportLogs/Staging/\(batch.uuidString)/\(id.uuidString).jpg"
                    guard try row.string("staging_path") == stage,
                          let json = try row.optionalString("fields_json"), let data = json.data(using: .utf8) else { throw PhotoImportError.recoveryConflict }
                    let fields = try JSONDecoder().decode(PhotoFields.self, from: data)
                    try fields.validate()
                    guard fields.fileState == .ready, fields.sha256 == (try row.string("expected_sha256")),
                          fields.relativePath == (try row.optionalString("relative_path")), fields.originalFilename == (try row.string("original_filename")) else { throw PhotoImportError.recoveryConflict }
                    if let existing = try db.query("SELECT * FROM photos WHERE id=?", [.text(photoID.uuidString)]).first {
                        let photo = try ArchiveRepository.decode(PhotoFields.self, existing)
                        // A committed photo may already have been annotated while a batch awaited recovery.
                        // Validate immutable imported bytes and their identity without reverting later edits.
                        guard photo.metadata.deletedAt == nil, photo.fields.fileState == .ready,
                              photo.fields.sha256 == fields.sha256, photo.fields.relativePath == fields.relativePath,
                              photo.fields.originalFilename == fields.originalFilename,
                              photo.fields.storedFilename == fields.storedFilename,
                              photo.fields.fileSize == fields.fileSize else { throw PhotoImportError.recoveryConflict }
                        try verifyDuplicate(photoID, expectedHash: fields.sha256, files: files, database: db)
                        if try files.exists(stage) {
                            guard try files.sharesInode(stage, fields.relativePath) else { throw PhotoImportError.recoveryConflict }
                            try files.removeStage(stage)
                        }
                        try PhotoImportRepository.updateItem(id, status: "ready", photoID: photoID, in: db)
                        makeThumbnail(photoID: photoID, relative: fields.relativePath, files: files)
                        continue
                    }
                    guard try files.exists(stage) else {
                        if try files.exists(fields.relativePath) { throw PhotoImportError.recoveryConflict }
                        try PhotoImportRepository.updateItem(id, status: "failed", message: "复制尚未完成，请重新选择原文件；来源文件未被修改。", in: db)
                        continue
                    }
                    let source = try JPEGInspector.inspect(files.validatedURL(stage))
                    guard source.sha256 == fields.sha256, source.fileSize == fields.fileSize else { throw PhotoImportError.recoveryConflict }
                    if try files.exists(fields.relativePath) {
                        guard try files.sharesInode(stage, fields.relativePath) else { throw PhotoImportError.recoveryConflict }
                    } else { try files.publish(stage: stage, destination: fields.relativePath) }
                    try commitImportedPhoto(fields, photoID: photoID, itemID: id, database: db)
                    recovered += 1
                    try? files.removeStage(stage)
                    makeThumbnail(photoID: photoID, relative: fields.relativePath, files: files)
                } catch {
                    try PhotoImportRepository.updateItem(id, status: "needs_review", message: error.localizedDescription, in: db)
                }
            }
            try PhotoImportRepository.finishBatch(batch, recovered: true, in: db)
            try? PhotoImportRepository.exportLog(batch, database: db, files: files)
        }
        return recovered
    }
}
