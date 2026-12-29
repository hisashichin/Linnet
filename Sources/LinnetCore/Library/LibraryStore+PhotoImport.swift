import Darwin
import Foundation

enum ImportFault: Sendable { case afterIntent, afterStage, afterPublish, afterCommit, diskFull }
enum SimulatedImportCrash: Error { case interrupted }

extension LibraryStore {
    public func previewJPEGImport(_ drafts: [JPEGImportDraft], template: String = PhotoNaming.defaultTemplate) throws -> [JPEGImportPreview] {
        let db = try connection()
        let people = try ConfigurationRepository.people(db)
        let cameras = try ConfigurationRepository.cameras(db)
        let aliases = try ConfigurationRepository.aliases(db)
        let files = ManagedPhotoFiles(root: layout.root)
        var hashes = Set<String>(); var paths = Set<String>()
        // A camera not seen before is named the way importing will add it, so the planned file names already carry its code.
        var suggested: [String: String] = [:], taken = Set(cameras.map { $0.code.uppercased() })
        return drafts.map { draft in
            guard draft.included else { return JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: nil, duplicateInBatch: false, issue: nil) }
            do {
                if let row = try db.query("SELECT * FROM photos WHERE sha256 = ?", [.text(draft.source.sha256)]).first {
                    let id = try row.uuid("id"), state = try row.string("file_state")
                    let removed = try row.optionalString("deleted_at") != nil
                    if state != "pending", try removed ? isRemovedPhoto(id, database: db) : (state == "missing" || !hasOriginalBytes(row, files: files)) {
                        if !hashes.insert(draft.source.sha256).inserted { return JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: nil, duplicateInBatch: true, issue: nil) }
                        return JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: nil, duplicateInBatch: false, issue: nil, restoresPhotoID: id)
                    }
                    guard state == "ready", !removed else { throw PhotoImportError.unverifiedDuplicate }
                    try verifyDuplicate(row.uuid("id"), expectedHash: draft.source.sha256, files: files, database: db)
                    return try JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: row.uuid("id"), duplicateInBatch: false, issue: nil)
                }
                if hashes.contains(draft.source.sha256) { return JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: nil, duplicateInBatch: true, issue: nil) }
                let photographer = people.first { $0.id == draft.photographerID && $0.isActive }
                if draft.mediaRole == .personal && photographer == nil { throw PhotoImportError.missingPhotographer }
                let camera: CameraDevice?
                switch draft.cameraChoice {
                case .unknown: camera = nil
                case .device(let id):
                    guard let selected = cameras.first(where: { $0.id == id && $0.isActive }) else { throw PhotoImportError.unavailableSelection }
                    camera = selected
                case .automatic:
                    let alias = aliases.first { $0.normalizedMake == CameraIdentity.normalize(draft.source.metadata.make ?? "") && $0.normalizedModel == CameraIdentity.normalize(draft.source.metadata.model ?? "") }
                    camera = alias == nil ? Self.camera(matching: draft.source.metadata, in: cameras) : cameras.first { $0.id == alias?.cameraDeviceID && $0.isActive }
                }
                var cameraCode = camera?.code
                if cameraCode == nil, case .automatic = draft.cameraChoice, let key = Self.cameraKey(draft.source.metadata) {
                    if let code = suggested[key] { cameraCode = code }
                    else if let suggestion = CameraIdentity.suggestion(make: draft.source.metadata.make ?? "", model: draft.source.metadata.model ?? "", takenCodes: taken) {
                        suggested[key] = suggestion.code; taken.insert(suggestion.code); cameraCode = suggestion.code
                    }
                }
                let correction = draft.correctedCaptureLocal.trimmingCharacters(in: .whitespacesAndNewlines)
                do {
                    try DataValidation.localTimestamp(correction.isEmpty ? nil : correction)
                    try DataValidation.offset(draft.correctedOffsetMinutes, timePresent: !correction.isEmpty)
                } catch { throw PhotoImportError.invalidCorrection }
                let local = correction.isEmpty ? draft.source.metadata.captureLocal : correction
                let desired = try PhotoNaming.relativePath(template: template, captureLocal: local,
                    photographer: draft.mediaRole == .externalReference ? "REF" : photographer!.photographerCode,
                    camera: cameraCode ?? "UNK", originalFilename: draft.source.filename)
                var relative = desired; var suffix = 1
                while try paths.contains(relative.precomposedStringWithCanonicalMapping.lowercased()) || (db.query("SELECT id FROM photos WHERE relative_path = ?", [.text(relative)]).first != nil) || files.exists(relative) {
                    suffix += 1; relative = PhotoNaming.conflicted(desired, suffix: suffix)
                }
                var fields = PhotoFields(originalFilename: draft.source.filename, storedFilename: URL(fileURLWithPath: relative).lastPathComponent, relativePath: relative, sha256: draft.source.sha256)
                fields.fileState = .ready; fields.mediaRole = draft.mediaRole
                fields.photographerPersonID = draft.mediaRole == .personal ? photographer?.id : nil
                fields.cameraDeviceID = camera?.id
                fields.originalEXIFDateTime = draft.source.metadata.originalDateTime
                fields.captureLocal = draft.source.metadata.captureLocal; fields.utcOffsetMinutes = draft.source.metadata.utcOffsetMinutes
                fields.subsecond = draft.source.metadata.subsecond; fields.exifJSON = draft.source.metadata.rawJSON
                fields.correctedCaptureLocal = correction.isEmpty ? nil : correction; fields.correctedOffsetMinutes = draft.correctedOffsetMinutes
                fields.pixelWidth = draft.source.metadata.pixelWidth; fields.pixelHeight = draft.source.metadata.pixelHeight; fields.fileSize = draft.source.fileSize
                if draft.mediaRole == .externalReference {
                    fields.externalAuthor = draft.attribution.author.trimmingCharacters(in: .whitespacesAndNewlines)
                    fields.externalSourceURL = draft.attribution.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    fields.externalLicense = draft.attribution.license.trimmingCharacters(in: .whitespacesAndNewlines)
                    fields.externalLicenseURL = draft.attribution.licenseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try fields.validate() } catch { throw PhotoImportError.missingAttribution }
                } else { try fields.validate() }
                paths.insert(relative.precomposedStringWithCanonicalMapping.lowercased()); hashes.insert(draft.source.sha256)
                return JPEGImportPreview(id: draft.id, fields: fields, duplicatePhotoID: nil, duplicateInBatch: false, issue: nil)
            } catch { return JPEGImportPreview(id: draft.id, fields: nil, duplicatePhotoID: nil, duplicateInBatch: false, issue: error.localizedDescription) }
        }
    }

    public func importJPEGs(_ drafts: [JPEGImportDraft], template: String = PhotoNaming.defaultTemplate,
                           progress: (@Sendable (PhotoImportProgress) -> Void)? = nil) throws -> PhotoImportResult {
        try runJPEGImport(drafts, template: template, progress: progress, fault: nil)
    }

    func runJPEGImport(_ drafts: [JPEGImportDraft], template: String = PhotoNaming.defaultTemplate,
                       progress: (@Sendable (PhotoImportProgress) -> Void)? = nil, fault: ImportFault?) throws -> PhotoImportResult {
        guard !isImportingPhotos else { throw PhotoImportError.busy }
        let files = ManagedPhotoFiles(root: layout.root)
        let lock = try files.acquireImportLock(); defer { Darwin.close(lock) }
        isImportingPhotos = true; defer { isImportingPhotos = false }
        let db = try connection(); let batchID = UUID(); let timestamp = RecordTimestamp.encode(Date())
        let selected = drafts.filter(\.included)
        guard !selected.isEmpty, selected.count <= 10_000 else { throw AtlasDataError.invalidField("photos") }
        try registerCameras(for: selected, database: db)
        let previews = try previewJPEGImport(selected, template: template)
        struct Job { let draft: JPEGImportDraft; let preview: JPEGImportPreview; let id: UUID; let photoID: UUID; let stage: String }
        let jobs = zip(selected, previews).map { draft, preview in
            let id = UUID()
            return Job(draft: draft, preview: preview, id: id, photoID: UUID(), stage: "ImportLogs/Staging/\(batchID.uuidString)/\(id.uuidString).jpg")
        }
        try db.transaction {
            try db.execute("INSERT INTO photo_import_batches (id,status,naming_template,created_at,updated_at,origin_device_id) VALUES (?,'running',?,?,?,?)",
                [.text(batchID.uuidString), .text(template), .text(timestamp), .text(timestamp), .text(manifest.originDeviceID.uuidString)])
            for job in jobs {
                let encoded = try job.preview.fields.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
                try db.execute("""
                    INSERT INTO photo_import_items (id,batch_id,reserved_photo_id,original_filename,source_path,expected_sha256,staging_path,relative_path,fields_json,status,created_at,updated_at,origin_device_id)
                    VALUES (?,?,?,?,?,?,?,?,?,'planned',?,?,?)
                    """, [.text(job.id.uuidString), .text(batchID.uuidString), .text(job.photoID.uuidString), .text(job.draft.source.filename),
                           .text(job.draft.source.url.path), .text(job.draft.source.sha256), .text(job.stage), .optional(job.preview.fields?.relativePath),
                           .optional(encoded), .text(timestamp), .text(timestamp), .text(manifest.originDeviceID.uuidString)])
            }
        }
        if fault == .afterIntent { throw SimulatedImportCrash.interrupted }
        var imported = 0; var duplicates = 0; var failed = 0; var restored = 0; var cancelled = false
        for (index, job) in jobs.enumerated() {
            if Task.isCancelled { cancelled = true; break }
            progress?(PhotoImportProgress(completed: index, total: jobs.count, filename: job.draft.source.filename))
            var published = false
            var attemptedPath: String?
            do {
                if let issue = job.preview.issue { throw NSError(domain: "PhotoImportValidation", code: 1, userInfo: [NSLocalizedDescriptionKey: issue]) }
                if let duplicate = job.preview.duplicatePhotoID {
                    try verifyDuplicate(duplicate, expectedHash: job.draft.source.sha256, files: files, database: db)
                    try PhotoImportRepository.updateItem(job.id, status: "duplicate", photoID: duplicate, in: db)
                    duplicates += 1; continue
                }
                if job.preview.duplicateInBatch,
                   let row = try db.query("SELECT * FROM photos WHERE sha256 = ? AND file_state='ready' AND deleted_at IS NULL", [.text(job.draft.source.sha256)]).first {
                    let id = try row.uuid("id")
                    try verifyDuplicate(id, expectedHash: job.draft.source.sha256, files: files, database: db)
                    try PhotoImportRepository.updateItem(job.id, status: "duplicate", photoID: id, in: db)
                    duplicates += 1; continue
                }
                if let photoID = job.preview.restoresPhotoID {
                    try restoreOriginal(photoID, from: job.draft.source, stage: job.stage, files: files, database: db)
                    try PhotoImportRepository.updateItem(job.id, status: "ready", photoID: photoID, in: db)
                    restored += 1; continue
                }
                guard var fields = job.preview.fields else { throw PhotoImportError.unverifiedDuplicate }
                try PhotoImportRepository.updateItem(job.id, status: "copying", in: db)
                if fault == .diskFull { throw POSIXError(.ENOSPC) }
                try files.copyVerified(job.draft.source, to: job.stage)
                try PhotoImportRepository.updateItem(job.id, status: "staged", in: db)
                if fault == .afterStage { throw SimulatedImportCrash.interrupted }
                try Task.checkCancellation()
                // The persisted destination is committed before publication so a crash can recover it.
                let desired = fields.relativePath; var suffix = 1
                while true {
                    if try files.exists(fields.relativePath) || !db.query("SELECT id FROM photos WHERE relative_path=?", [.text(fields.relativePath)]).isEmpty {
                        suffix += 1; fields.relativePath = PhotoNaming.conflicted(desired, suffix: suffix)
                        fields.storedFilename = URL(fileURLWithPath: fields.relativePath).lastPathComponent
                    }
                    try persistIntent(job.id, fields: fields, database: db)
                    attemptedPath = fields.relativePath
                    do { try files.publish(stage: job.stage, destination: fields.relativePath); break }
                    catch let error as POSIXError where error.code == .EEXIST {
                        suffix += 1; fields.relativePath = PhotoNaming.conflicted(desired, suffix: suffix)
                        fields.storedFilename = URL(fileURLWithPath: fields.relativePath).lastPathComponent
                    }
                }
                published = true
                if fault == .afterPublish { throw SimulatedImportCrash.interrupted }
                try PhotoImportRepository.updateItem(job.id, status: "published", in: db)
                try commitImportedPhoto(fields, photoID: job.photoID, itemID: job.id, database: db)
                if fault == .afterCommit { throw SimulatedImportCrash.interrupted }
                imported += 1
                try? files.removeStage(job.stage)
                makeThumbnail(photoID: job.photoID, relative: fields.relativePath, files: files)
            } catch is SimulatedImportCrash { throw SimulatedImportCrash.interrupted }
            catch is CancellationError {
                if let attemptedPath, (try? files.sharesInode(job.stage, attemptedPath)) == true { published = true }
                cancelled = true
                if !published { try? files.removeStage(job.stage) }
                try PhotoImportRepository.updateItem(job.id, status: published ? "needs_review" : "cancelled", message: L("导入已取消。"), in: db)
                break
            } catch {
                if let attemptedPath, (try? files.sharesInode(job.stage, attemptedPath)) == true { published = true }
                if !published { try? files.removeStage(job.stage) }
                try PhotoImportRepository.updateItem(job.id, status: published ? "needs_review" : "failed", message: error.localizedDescription, in: db)
                failed += 1
            }
        }
        if cancelled {
            try db.execute("UPDATE photo_import_items SET status='cancelled',error_message='\(L("导入已取消。"))',updated_at=?,revision=revision+1 WHERE batch_id=? AND status='planned'",
                [.text(RecordTimestamp.encode(Date())), .text(batchID.uuidString)])
        }
        try PhotoImportRepository.finishBatch(batchID, cancelled: cancelled, in: db)
        try? PhotoImportRepository.exportLog(batchID, database: db, files: files)
        progress?(PhotoImportProgress(completed: imported + restored + duplicates + failed, total: jobs.count, filename: ""))
        return PhotoImportResult(batchID: batchID, imported: imported, duplicates: duplicates, failed: failed, cancelled: cancelled, restored: restored)
    }

    /// Cameras first seen in these photos join the library before they are planned: a camera, named and coded from the
    /// EXIF, and the EXIF make and model recorded as its identity, so later photos from it are recognised the same way. A
    /// camera already in the library with this make and model only gains the identity.
    func registerCameras(for drafts: [JPEGImportDraft], database db: SQLiteConnection) throws {
        // Each save is its own transaction; a camera left without its identity is still found by its make and model.
        var cameras = try ConfigurationRepository.cameras(db)
        var aliases = try ConfigurationRepository.aliases(db)
        for draft in drafts where draft.included {
            guard case .automatic = draft.cameraChoice, let key = Self.cameraKey(draft.source.metadata) else { continue }
            let make = draft.source.metadata.make ?? "", model = draft.source.metadata.model ?? ""
            if aliases.contains(where: { $0.normalizedMake + "|" + $0.normalizedModel == key }) { continue }
            let device: CameraDevice
            if let existing = Self.camera(matching: draft.source.metadata, in: cameras) { device = existing }
            else {
                guard let suggestion = CameraIdentity.suggestion(make: make, model: model, takenCodes: Set(cameras.map(\.code))) else { continue }
                device = try ConfigurationRepository.saveCamera(CameraDeviceInput(displayName: suggestion.displayName, manufacturer: make, model: model, code: suggestion.code),
                                                                id: nil, expectedRevision: nil, database: db, origin: manifest.originDeviceID)
                cameras.append(device)
            }
            aliases.append(try ConfigurationRepository.saveAlias(CameraAliasInput(cameraDeviceID: device.id, rawMake: make, rawModel: model),
                                                                 id: nil, expectedRevision: nil, database: db, origin: manifest.originDeviceID))
        }
    }
    /// The normalised make and model, when the EXIF has both.
    static func cameraKey(_ metadata: JPEGMetadata) -> String? {
        let make = CameraIdentity.normalize(metadata.make ?? ""), model = CameraIdentity.normalize(metadata.model ?? "")
        return make.isEmpty || model.isEmpty ? nil : make + "|" + model
    }
    /// An active camera whose own manufacturer and model are this EXIF's.
    static func camera(matching metadata: JPEGMetadata, in cameras: [CameraDevice]) -> CameraDevice? {
        guard let key = cameraKey(metadata) else { return nil }
        return cameras.first { $0.isActive && CameraIdentity.normalize($0.manufacturer) + "|" + CameraIdentity.normalize($0.model) == key }
    }

    private func hasOriginalBytes(_ row: SQLiteRow, files: ManagedPhotoFiles) throws -> Bool {
        let path = try row.string("relative_path")
        guard try files.exists(path) else { return false }
        return try JPEGInspector.digest(files.validatedURL(path)).hash == row.string("sha256")
    }

    /// Puts verified original bytes back under the existing record. UUID, links and edits stay as they are.
    private func restoreOriginal(_ photoID: UUID, from source: JPEGSource, stage: String, files: ManagedPhotoFiles, database db: SQLiteConnection) throws {
        guard let row = try db.query("SELECT * FROM photos WHERE id=?", [.text(photoID.uuidString)]).first,
              try row.string("sha256") == source.sha256 else { throw PhotoImportError.recoveryConflict }
        let path = try row.string("relative_path")
        if try !hasOriginalBytes(row, files: files) {
            try files.copyVerified(source, to: stage)
            if try files.exists(path) { try files.setAside(path) }
            try files.publish(stage: stage, destination: path)
            try? files.removeStage(stage)
        }
        try db.transaction {
            if try row.optionalString("deleted_at") != nil { try reviveRemovedPhoto(photoID, database: db) }
            if try row.string("file_state") != "ready" {
                try db.execute("UPDATE photos SET file_state='ready',updated_at=?,revision=revision+1 WHERE id=?", [.text(RecordTimestamp.encode(Date())), .text(photoID.uuidString)])
            }
        }
        makeThumbnail(photoID: photoID, relative: path, files: files)
    }

    private func persistIntent(_ id: UUID, fields: PhotoFields, database: SQLiteConnection) throws {
        let json = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
        try database.execute("UPDATE photo_import_items SET relative_path=?,fields_json=?,updated_at=?,revision=revision+1 WHERE id=?",
            [.text(fields.relativePath), .text(json), .text(RecordTimestamp.encode(Date())), .text(id.uuidString)])
    }

    func commitImportedPhoto(_ fields: PhotoFields, photoID: UUID, itemID: UUID, database: SQLiteConnection) throws {
        try database.transaction {
            _ = try ArchiveRepository.insert(fields, into: database, origin: manifest.originDeviceID, id: photoID)
            try inheritOriginalDecision(photoID: photoID, database: database)
            try PhotoImportRepository.updateItem(itemID, status: "ready", photoID: photoID, in: database)
        }
    }

    func verifyDuplicate(_ id: UUID, expectedHash: String, files: ManagedPhotoFiles, database: SQLiteConnection) throws {
        do {
            let photo = try ArchiveRepository.record(PhotoFields.self, id: id, in: database)
            guard photo.fields.fileState == .ready, photo.fields.sha256 == expectedHash,
                  try JPEGInspector.digest(files.validatedURL(photo.fields.relativePath)).hash == expectedHash else { throw PhotoImportError.unverifiedDuplicate }
        } catch { throw PhotoImportError.unverifiedDuplicate }
    }

    func makeThumbnail(photoID: UUID, relative: String, files: ManagedPhotoFiles) {
        do {
            let thumbnail = "Thumbnails/\(photoID.uuidString).jpg"
            if try files.exists(thumbnail) { return }
            let data = try JPEGInspector.previewJPEG(files.validatedURL(relative))
            try files.writeNew(data, relative: thumbnail)
        } catch { /* A regenerable cache failure never rolls back a verified original. */ }
    }

    public func photoImportBatches(personID: UUID? = nil) throws -> [PhotoImportBatch] { try PhotoImportRepository.batches(connection(), personID: personID) }
    public func photoRecoveryCount() throws -> Int {
        Int(try connection().query("SELECT COUNT(*) AS count FROM photo_import_batches WHERE status IN ('running','interrupted','needs_review') AND deleted_at IS NULL").first!.integer("count"))
    }
    public func photoImportItems(batchID: UUID, personID: UUID? = nil) throws -> [PhotoImportItem] { try PhotoImportRepository.items(batchID, personID: personID, in: connection()) }
    public func readyPhotos(personID: UUID? = nil, limit: Int = 200, offset: Int = 0) throws -> [Photo] {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let sql = "SELECT * FROM photos WHERE deleted_at IS NULL AND file_state='ready'" + (personID == nil ? "" : " AND media_role='personal' AND photographer_person_id=?") + " ORDER BY created_at DESC,id DESC LIMIT ? OFFSET ?"
        var values: [SQLiteValue] = personID.map { [.text($0.uuidString)] } ?? []
        values += [.integer(Int64(limit)), .integer(Int64(offset))]
        return try connection().query(sql, values).map { try ArchiveRepository.decode(PhotoFields.self, $0) }
    }

    /// The start of the photo's content hash, for naming what is kept of its picture: a work exported again in Lightroom keeps
    /// its ID, its name and its place, and only this tells its old picture from the new.
    public func photoContentKey(id: UUID) throws -> String {
        guard let row = try connection().query("SELECT sha256 FROM photos WHERE id=?", [.text(id.uuidString)]).first else { throw AtlasDataError.recordNotFound }
        return String(try row.string("sha256").prefix(12))
    }

    public func photoImageData(id: UUID, maxPixelSize: Int = 640) throws -> Data {
        let photo = try ArchiveRepository.record(PhotoFields.self, id: id, in: connection())
        let files = ManagedPhotoFiles(root: layout.root)
        // A work whose file cannot be found still shows its thumbnail, kept from when it was read.
        if maxPixelSize <= 640, photo.fields.fileState != .pending, let url = try? files.validatedURL("Thumbnails/\(id.uuidString).jpg"),
           let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000,
           let data = try? Data(contentsOf: url) { return data }
        guard photo.fields.fileState == .ready else { throw photo.fields.storage == .folder ? WorksFolderError.fileMissing : PhotoImportError.unverifiedDuplicate }
        let data = try JPEGInspector.previewJPEG(workFileURL(photo.fields), maxPixelSize: min(2400, max(64, maxPixelSize)))
        if maxPixelSize <= 640 { try? files.writeNew(data, relative: "Thumbnails/\(id.uuidString).jpg") }
        return data
    }

    public func originalPhotoURL(id: UUID) throws -> URL {
        let photo = try ArchiveRepository.record(PhotoFields.self, id: id, in: connection())
        return try workFileURL(photo.fields)
    }
}
