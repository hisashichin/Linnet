import Foundation

extension LibraryStore {
    public func photoDetail(id: UUID) throws -> PhotoDetail {
        let db = try connection()
        let photo = try ArchiveRepository.record(PhotoFields.self, id: id, in: db)
        let taxa = try db.query("SELECT pt.* FROM photo_taxa pt JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL WHERE pt.photo_id=? AND pt.deleted_at IS NULL ORDER BY t.scientific_name,t.id", [.text(id.uuidString)]).map { row in
            try IdentifiedPhotoTaxon(link: ArchiveRepository.decode(PhotoTaxonFields.self, row), taxon: ArchiveRepository.record(TaxonFields.self, id: row.uuid("taxon_id"), in: db))
        }
        let observations = try db.query("SELECT po.* FROM photo_observations po JOIN observations o ON o.id=po.observation_id AND o.deleted_at IS NULL WHERE po.photo_id=? AND po.deleted_at IS NULL ORDER BY o.observed_on DESC,o.id", [.text(id.uuidString)]).map { row in
            try LinkedPhotoObservation(link: ArchiveRepository.decode(PhotoObservationFields.self, row), observation: ArchiveRepository.record(ObservationFields.self, id: row.uuid("observation_id"), in: db))
        }
        var detail = try PhotoDetail(photo: photo, taxa: taxa, observations: observations, editToken: photoEditToken(photo, database: db))
        detail.isNonBird = try isMarkedNonBird(id, database: db)
        return detail
    }

    func isMarkedNonBird(_ photoID: UUID, database db: SQLiteConnection) throws -> Bool {
        try !db.query("SELECT 1 FROM photo_non_birds WHERE photo_id=?", [.text(photoID.uuidString)]).isEmpty
    }

    /// All selected photos commit together. Neither JPEG bytes nor source observations are edited.
    @discardableResult
    public func editPhotos(_ targets: [PhotoEditToken], edit: PhotoEdit) throws -> Int {
        guard !targets.isEmpty, targets.count <= 500, Set(targets.map(\.photoID)).count == targets.count else {
            throw PhotoEditingError.invalid("每批请选择 1–500 张不同照片。")
        }
        guard !edit.isEmpty, edit.taxa.count <= 100,
              Set(edit.taxa.map(\.taxonID)).count == edit.taxa.count,
              edit.addObservations.isDisjoint(with: edit.removeObservations),
              edit.addObservations.count + edit.removeObservations.count <= 500 else {
            throw PhotoEditingError.invalid("请选择修改内容；同一关联不能同时添加和移除。")
        }
        guard edit.title.applying(to: "").count <= 500, edit.description.applying(to: "").count <= 50_000 else {
            throw PhotoEditingError.invalid("标题限 500 字，描述限 50,000 字。")
        }
        if case .set(let value?) = edit.correctedCaptureLocal {
            guard (try? DataValidation.localTimestamp(value)) != nil else { throw PhotoEditingError.invalid("拍摄时间须为 yyyy-MM-ddTHH:mm:ss。") }
        }
        let db = try connection()
        return try DataValidation.translateConstraints {
            try db.transaction {
                // Validate the whole selection before writing, including relationship revisions.
                let photos = try targets.map { token -> Photo in
                    let photo = try ArchiveRepository.record(PhotoFields.self, id: token.photoID, in: db)
                    guard try photoEditToken(photo, database: db) == token else { throw PhotoEditingError.stale }
                    guard photo.fields.fileState == .ready else { throw PhotoEditingError.invalid("只能编辑已完成导入的照片。") }
                    if photo.fields.mediaRole == .externalReference && (edit.photographerID.isChanged || edit.personalRepresentative.applying(to: false) || !edit.addObservations.isEmpty) {
                        throw PhotoEditingError.invalid("所选包含外部参考图片，不能指定个人摄影师、个人代表作或观察证据。请调整选择后重试。")
                    }
                    return photo
                }
                if case .set(let id) = edit.photographerID {
                    guard try ConfigurationRepository.people(db).contains(where: { $0.id == id && $0.isActive }) else {
                        throw PhotoEditingError.invalid("请选择有效的摄影师。")
                    }
                }
                if case .set(let id?) = edit.cameraDeviceID {
                    guard try ConfigurationRepository.cameras(db).contains(where: { $0.id == id && $0.isActive }) else {
                        throw PhotoEditingError.invalid("请选择有效的设备。")
                    }
                }
                for change in edit.taxa { _ = try ArchiveRepository.record(TaxonFields.self, id: change.taxonID, in: db) }
                for id in edit.addObservations { _ = try ArchiveRepository.record(ObservationFields.self, id: id, in: db) }
                for photo in photos {
                    for change in edit.taxa {
                        switch change {
                        case .identify(let id, let status):
                            var fields = PhotoTaxonFields(photoID: photo.id, taxonID: id, status: status)
                            if status == .confirmed,
                               let existing = try db.query("SELECT is_representative FROM photo_taxa WHERE photo_id=? AND taxon_id=? AND deleted_at IS NULL", [.text(photo.id.uuidString), .text(id.uuidString)]).first {
                                fields.isRepresentative = try existing.integer("is_representative") == 1
                            }
                            _ = try revivePhotoLink(fields, keys: ["photo_id", "taxon_id"], database: db)
                        case .remove(let id):
                            try removePhotoLink(table: "photo_taxa", column: "taxon_id", photoID: photo.id, targetID: id, database: db)
                        }
                    }
                    for id in edit.removeObservations {
                        try removePhotoLink(table: "photo_observations", column: "observation_id", photoID: photo.id, targetID: id, database: db)
                    }
                    for id in edit.addObservations {
                        _ = try revivePhotoLink(PhotoObservationFields(photoID: photo.id, observationID: id), keys: ["photo_id", "observation_id"], database: db)
                    }
                    var fields = photo.fields
                    fields.rating = edit.rating.applying(to: fields.rating)
                    fields.isFeatured = edit.featured.applying(to: fields.isFeatured)
                    // A species given to it means it is a bird after all.
                    let identified = edit.taxa.contains { if case .identify = $0 { true } else { false } }
                    if identified || edit.nonBird == .set(false) {
                        try db.execute("DELETE FROM photo_non_birds WHERE photo_id=?", [.text(photo.id.uuidString)])
                    } else if edit.nonBird == .set(true) {
                        try db.execute("INSERT OR IGNORE INTO photo_non_birds (photo_id, marked_at) VALUES (?, ?)", [.text(photo.id.uuidString), .text(RecordTimestamp.encode(Date()))])
                    }
                    fields.isPersonalRepresentative = edit.personalRepresentative.applying(to: fields.isPersonalRepresentative)
                    fields.title = edit.title.applying(to: fields.title)
                    fields.description = edit.description.applying(to: fields.description)
                    if let photographer = fields.photographerPersonID { fields.photographerPersonID = edit.photographerID.applying(to: photographer) }
                    fields.correctedCaptureLocal = edit.correctedCaptureLocal.applying(to: fields.correctedCaptureLocal)
                    fields.correctedOffsetMinutes = edit.correctedOffsetMinutes.applying(to: fields.correctedOffsetMinutes)
                    if fields.correctedCaptureLocal == nil { fields.correctedOffsetMinutes = nil }
                    do { try DataValidation.offset(fields.correctedOffsetMinutes, timePresent: fields.correctedCaptureLocal != nil) }
                    catch { throw PhotoEditingError.invalid("时区偏移须为 −840 至 840 分钟。") }
                    fields.cameraDeviceID = edit.cameraDeviceID.applying(to: fields.cameraDeviceID)
                    fields.identificationStatus = try photoIdentificationStatus(photoID: photo.id, database: db)
                    _ = try updateImportedFields(fields, id: photo.id, revision: photo.metadata.revision, database: db)
                    // The mark taken back with nothing said instead: the work takes what was decided on its original meanwhile.
                    if edit.nonBird == .set(false), !identified { try inheritOriginalDecision(photoID: photo.id, database: db) }
                }
                return photos.count
            }
        }
    }

    /// Only a ready personal photo with a confirmed Taxon link may be a species cover.
    public func setSpeciesCover(taxonID: UUID, photoID: UUID?, expectedCoverStamp: String) throws {
        let db = try connection()
        try DataValidation.translateConstraints {
            try db.transaction {
                let taxon = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
                guard try speciesCoverStamp(taxonID: taxonID, database: db) == expectedCoverStamp else { throw PhotoEditingError.stale }
                var link: PhotoTaxon?
                if let photoID {
                    let photo = try ArchiveRepository.record(PhotoFields.self, id: photoID, in: db)
                    guard photo.fields.mediaRole == .personal, photo.fields.fileState == .ready,
                          let row = try db.query("SELECT * FROM photo_taxa WHERE photo_id=? AND taxon_id=? AND status='confirmed' AND deleted_at IS NULL", [.text(photoID.uuidString), .text(taxonID.uuidString)]).first else {
                        throw PhotoEditingError.invalid("封面须为已确认该物种的成片。")
                    }
                    link = try ArchiveRepository.decode(PhotoTaxonFields.self, row)
                }
                let current = try db.query("SELECT * FROM photo_taxa WHERE taxon_id=? AND is_representative=1 AND deleted_at IS NULL", [.text(taxonID.uuidString)])
                if let row = current.first, let photoID, try row.uuid("photo_id") == photoID { return }
                if current.isEmpty && photoID == nil { return }
                for row in current {
                    var fields = try PhotoTaxonFields(row: row); fields.isRepresentative = false
                    _ = try updateImportedFields(fields, id: row.uuid("id"), revision: row.integer("revision"), database: db)
                }
                if let link {
                    var fields = link.fields; fields.isRepresentative = true
                    _ = try updateImportedFields(fields, id: link.id, revision: link.metadata.revision, database: db)
                }
                // Include a monotonic revision in the stamp, including set → clear → set cycles.
                _ = try updateImportedFields(taxon.fields, id: taxon.id, revision: taxon.metadata.revision, database: db)
            }
        }
    }

    public func saveTaxon(_ fields: TaxonFields, id: UUID? = nil, expectedRevision: Int64? = nil) throws -> Taxon {
        let db = try connection()
        return try db.transaction {
            if let id {
                let current = try ArchiveRepository.record(TaxonFields.self, id: id, in: db)
                guard current.metadata.revision == expectedRevision else { throw PhotoEditingError.stale }
                for language in ["zh-Hans", "ja", "en"] where taxonomyName(current.fields, language: language) != taxonomyName(fields, language: language) {
                    try taxonomyMetadata("taxonomy.name.lock." + id.uuidString + "." + language, value: "manual", database: db)
                }
                return try updateImportedFields(fields, id: id, revision: current.metadata.revision, database: db)
            }
            return try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
        }
    }

    func speciesCoverStamp(taxonID: UUID, database db: SQLiteConnection) throws -> String {
        let taxon = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
        let links = try db.query("SELECT id,revision FROM photo_taxa WHERE taxon_id=? AND is_representative=1 AND deleted_at IS NULL ORDER BY id", [.text(taxonID.uuidString)]).map { try $0.string("id") + ":" + String($0.integer("revision")) }.joined(separator: "|")
        return String(taxon.metadata.revision) + "|" + links
    }

    private func photoEditToken(_ photo: Photo, database db: SQLiteConnection) throws -> PhotoEditToken {
        var parts: [String] = []
        for table in ["photo_taxa", "photo_observations"] {
            parts += try db.query("SELECT id,revision,deleted_at FROM \(table) WHERE photo_id=? ORDER BY id", [.text(photo.id.uuidString)]).map { try table + ":" + $0.string("id") + ":" + String($0.integer("revision")) + ":" + ($0.optionalString("deleted_at") ?? "") }
        }
        return PhotoEditToken(photoID: photo.id, revision: photo.metadata.revision, associationStamp: parts.joined(separator: "|"))
    }

    func photoIdentificationStatus(photoID: UUID, database db: SQLiteConnection) throws -> IdentificationStatus {
        let statuses = try db.query("SELECT status FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL", [.text(photoID.uuidString)]).map { try $0.string("status") }
        return statuses.contains("confirmed") ? .confirmed : statuses.isEmpty ? .unidentified : .candidate
    }

    /// Revive the same UUID rather than colliding with a soft-deleted composite identity.
    func revivePhotoLink<F: DatabaseFields>(_ fields: F, keys: [String], database db: SQLiteConnection) throws -> ArchiveRecord<F> {
        let condition = keys.map { "\($0)=?" }.joined(separator: " AND ")
        if let row = try db.query("SELECT * FROM \(F.table) WHERE \(condition)", keys.map { fields.databaseValues[$0]! }).first {
            let existing = try ArchiveRepository.decode(F.self, row)
            if existing.metadata.deletedAt == nil && existing.fields == fields { return existing }
            try fields.validate()
            return try DataValidation.translateConstraints {
                let keys = fields.databaseValues.keys.sorted()
                let assignments = keys.map { "\($0)=?" }.joined(separator: ",")
                try db.execute("UPDATE \(F.table) SET \(assignments),deleted_at=NULL,updated_at=?,revision=revision+1 WHERE id=? AND revision=?",
                    keys.map { fields.databaseValues[$0]! } + [.text(RecordTimestamp.encode(Date())), .text(existing.id.uuidString), .integer(existing.metadata.revision)])
                guard db.changedRowCount == 1 else { throw PhotoEditingError.stale }
                return try ArchiveRepository.record(F.self, id: existing.id, in: db)
            }
        } else { return try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID) }
    }

    private func removePhotoLink(table: String, column: String, photoID: UUID, targetID: UUID, database db: SQLiteConnection) throws {
        let timestamp = RecordTimestamp.encode(Date())
        let cover = table == "photo_taxa" ? ",is_representative=0" : ""
        try db.execute("UPDATE \(table) SET deleted_at=?,updated_at=?,revision=revision+1\(cover) WHERE photo_id=? AND \(column)=? AND deleted_at IS NULL", [.text(timestamp), .text(timestamp), .text(photoID.uuidString), .text(targetID.uuidString)])
    }
}
