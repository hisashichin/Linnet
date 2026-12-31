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
        try nonBirdMark(photoID, database: db) != nil
    }
    /// When it was marked as not a bird; nil where it is not.
    func nonBirdMark(_ photoID: UUID, database db: SQLiteConnection) throws -> String? {
        try db.query("SELECT marked_at FROM photo_non_birds WHERE photo_id=?", [.text(photoID.uuidString)]).first?.string("marked_at")
    }
    func setNonBirdMark(_ photoID: UUID, at time: String?, database db: SQLiteConnection) throws {
        if let time { try db.execute("INSERT OR IGNORE INTO photo_non_birds (photo_id, marked_at) VALUES (?, ?)", [.text(photoID.uuidString), .text(time)]) }
        else { try db.execute("DELETE FROM photo_non_birds WHERE photo_id=?", [.text(photoID.uuidString)]) }
    }

    /// All selected photos commit together. Neither JPEG bytes nor source observations are edited.
    @discardableResult
    public func editPhotos(_ targets: [PhotoEditToken], edit: PhotoEdit) throws -> Int {
        guard !targets.isEmpty, targets.count <= 500, Set(targets.map(\.photoID)).count == targets.count else {
            throw PhotoEditingError.invalid(L("每批请选择 1–500 张不同照片。"))
        }
        guard !edit.isEmpty, edit.taxa.count <= 100,
              Set(edit.taxa.map(\.taxonID)).count == edit.taxa.count,
              edit.addObservations.isDisjoint(with: edit.removeObservations),
              edit.addObservations.count + edit.removeObservations.count <= 500 else {
            throw PhotoEditingError.invalid(L("请选择要修改的项目。"))
        }
        guard edit.title.applying(to: "").count <= 500, edit.description.applying(to: "").count <= 50_000 else {
            throw PhotoEditingError.invalid(L("标题限 500 字，描述限 50,000 字。"))
        }
        if case .set(let value?) = edit.correctedCaptureLocal {
            guard (try? DataValidation.localTimestamp(value)) != nil else { throw PhotoEditingError.invalid(L("拍摄时间须为 yyyy-MM-ddTHH:mm:ss。")) }
        }
        let db = try connection()
        return try DataValidation.translateConstraints {
            try db.transaction {
                // Validate the whole selection before writing, including relationship revisions.
                let photos = try targets.map { token -> Photo in
                    let photo = try ArchiveRepository.record(PhotoFields.self, id: token.photoID, in: db)
                    guard try photoEditToken(photo, database: db) == token else { throw PhotoEditingError.stale }
                    guard photo.fields.fileState == .ready else { throw PhotoEditingError.invalid(L("只能编辑已完成导入的照片。")) }
                    if photo.fields.mediaRole == .externalReference && (edit.photographerID.isChanged || edit.personalRepresentative.applying(to: false) || !edit.addObservations.isEmpty) {
                        throw PhotoEditingError.invalid(L("所选包含外部参考图片，不能更改成员或关联观察记录。"))
                    }
                    // A folder work is looked for in its photographer's works folder: given to another, its file is not found.
                    if case .set(let person) = edit.photographerID, photo.fields.storage == .folder, photo.fields.photographerPersonID != person {
                        throw PhotoEditingError.invalid(L("照片在成员的成片文件夹中，不能更改成员。"))
                    }
                    return photo
                }
                if case .set(let id) = edit.photographerID {
                    guard try ConfigurationRepository.people(db).contains(where: { $0.id == id && $0.isActive }) else {
                        throw PhotoEditingError.invalid(L("请选择成员。"))
                    }
                }
                if case .set(let id?) = edit.cameraDeviceID {
                    guard try ConfigurationRepository.cameras(db).contains(where: { $0.id == id && $0.isActive }) else {
                        throw PhotoEditingError.invalid(L("请选择相机。"))
                    }
                }
                for change in edit.taxa { _ = try ArchiveRepository.record(TaxonFields.self, id: change.taxonID, in: db) }
                for id in edit.addObservations { _ = try ArchiveRepository.record(ObservationFields.self, id: id, in: db) }
                for photo in photos {
                    if edit.replacesTaxa {
                        let named = Set(edit.taxa.map(\.taxonID))
                        for row in try db.query("SELECT taxon_id FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL", [.text(photo.id.uuidString)]) where try !named.contains(row.uuid("taxon_id")) {
                            try removePhotoLink(table: "photo_taxa", column: "taxon_id", photoID: photo.id, targetID: row.uuid("taxon_id"), database: db)
                        }
                    }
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
                        if !identified { try declineNonBirdMark(of: photo.id, database: db) }
                        try setNonBirdMark(photo.id, at: nil, database: db)
                    } else if edit.nonBird == .set(true) {
                        try setNonBirdMark(photo.id, at: RecordTimestamp.encode(Date()), database: db)
                    }
                    fields.isPersonalRepresentative = edit.personalRepresentative.applying(to: fields.isPersonalRepresentative)
                    fields.title = edit.title.applying(to: fields.title)
                    fields.description = edit.description.applying(to: fields.description)
                    if let photographer = fields.photographerPersonID { fields.photographerPersonID = edit.photographerID.applying(to: photographer) }
                    fields.correctedCaptureLocal = edit.correctedCaptureLocal.applying(to: fields.correctedCaptureLocal)
                    fields.correctedOffsetMinutes = edit.correctedOffsetMinutes.applying(to: fields.correctedOffsetMinutes)
                    if fields.correctedCaptureLocal == nil { fields.correctedOffsetMinutes = nil }
                    do { try DataValidation.offset(fields.correctedOffsetMinutes, timePresent: fields.correctedCaptureLocal != nil) }
                    catch { throw PhotoEditingError.invalid(L("时区偏移须为 −840 至 840 分钟。")) }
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

    /// Gives photos a species: in place of the ones they have, or beside them for a photo with several birds in it.
    public func identifyPhotos(_ targets: [PhotoEditToken], as taxonID: UUID, status: AssociationStatus = .confirmed, keepingOthers: Bool) throws -> PhotoIdentification {
        let db = try connection()
        var before: [UUID: PhotoIdentification.Before] = [:]
        for target in targets { before[target.photoID] = try .init(links: photoLinks(target.photoID, database: db), nonBirdAt: nonBirdMark(target.photoID, database: db)) }
        var edit = PhotoEdit(); edit.taxa = [.identify(taxonID, status)]; edit.replacesTaxa = !keepingOthers
        try editPhotos(targets, edit: edit)
        let tokens = try targets.map { try photoEditToken(ArchiveRepository.record(PhotoFields.self, id: $0.photoID, in: db), database: db) }
        return PhotoIdentification(tokens: tokens, before: before)
    }

    /// Names finished photos as the desk names originals: a species, or no bird, in place of what they have, or with `adding` beside
    /// it. All of them, or none; one that is said to be this already is left out. Taken back with `undoIdentification`.
    public func decideWorks(_ ids: [UUID], choice: OriginalChoice, adding: Bool = false) throws -> (done: PhotoIdentification, taxonID: UUID?) {
        let taxonID: UUID?
        switch choice {
        case .notBird: taxonID = nil
        case .taxon(let id):
            let taxon = try ArchiveRepository.record(TaxonFields.self, id: id, in: connection())
            guard taxon.fields.rank == .species, taxon.fields.status == .accepted else { throw OriginalDecisionError.ambiguousSpecies(taxon.fields.scientificName) }
            taxonID = id
        case .label(let label): taxonID = try birdTaxon(for: label)
        }
        let db = try connection()
        var targets: [PhotoEditToken] = [], before: [UUID: PhotoIdentification.Before] = [:]
        for id in ids where before[id] == nil {
            let links = try photoLinks(id, database: db), marked = try nonBirdMark(id, database: db)
            if let taxonID {
                let has = links.contains { $0.fields.taxonID == taxonID && $0.fields.status == .confirmed }
                if has, adding || links.count == 1 { continue }
            } else if marked != nil, links.isEmpty { continue }
            before[id] = .init(links: links, nonBirdAt: marked)
            targets.append(try photoEditToken(ArchiveRepository.record(PhotoFields.self, id: id, in: db), database: db))
        }
        var edit = PhotoEdit(); edit.replacesTaxa = !adding
        if let taxonID { edit.taxa = [.identify(taxonID, .confirmed)] } else { edit.nonBird = .set(true) }
        func identification(_ part: ArraySlice<PhotoEditToken>) throws -> PhotoIdentification {
            PhotoIdentification(tokens: try part.map { try photoEditToken(ArchiveRepository.record(PhotoFields.self, id: $0.photoID, in: db), database: db) }, before: before)
        }
        var written = 0
        do {
            while written < targets.count { let next = min(written + 500, targets.count); try editPhotos(Array(targets[written..<next]), edit: edit); written = next }
        } catch {
            if written > 0 { try? undoIdentification(identification(targets[..<written])) }
            throw error
        }
        return (try identification(targets[...]), taxonID)
    }

    /// Puts the species, the covers and the "not a bird" marks back as they were; all of it, or none when a photo changed since.
    public func undoIdentification(_ done: PhotoIdentification) throws {
        let db = try connection()
        try DataValidation.translateConstraints {
            try db.transaction {
                for token in done.tokens {
                    let photo = try ArchiveRepository.record(PhotoFields.self, id: token.photoID, in: db)
                    guard try photoEditToken(photo, database: db) == token, let before = done.before[token.photoID] else { throw PhotoEditingError.stale }
                    let kept = Set(before.links.map(\.fields.taxonID))
                    for link in try photoLinks(photo.id, database: db) where !kept.contains(link.fields.taxonID) {
                        try removePhotoLink(table: "photo_taxa", column: "taxon_id", photoID: photo.id, targetID: link.fields.taxonID, database: db)
                    }
                    for link in before.links {
                        var fields = link.fields
                        // Another photo may have been made the cover meanwhile: that one stays.
                        if fields.isRepresentative, try !db.query("SELECT 1 FROM photo_taxa WHERE taxon_id=? AND photo_id!=? AND is_representative=1 AND deleted_at IS NULL", [.text(fields.taxonID.uuidString), .text(photo.id.uuidString)]).isEmpty { fields.isRepresentative = false }
                        let back = try revivePhotoLink(fields, keys: ["photo_id", "taxon_id"], database: db)
                        try keepInheritance(link: link.id, was: link.metadata.revision, now: back.metadata.revision, database: db)
                    }
                    // With the time it had: one the work took from its original goes on following it.
                    try setNonBirdMark(photo.id, at: before.nonBirdAt, database: db)
                    var fields = photo.fields
                    fields.identificationStatus = try photoIdentificationStatus(photoID: photo.id, database: db)
                    _ = try updateImportedFields(fields, id: photo.id, revision: photo.metadata.revision, database: db)
                }
            }
        }
    }
    private func photoLinks(_ photoID: UUID, database db: SQLiteConnection) throws -> [PhotoTaxon] {
        try db.query("SELECT * FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL ORDER BY id", [.text(photoID.uuidString)]).map { try ArchiveRepository.decode(PhotoTaxonFields.self, $0) }
    }

    /// The photo marked as a species' cover, if any: one for the whole library, whoever took it.
    public func markedSpeciesCover(taxonID: UUID) throws -> UUID? {
        try connection().query("SELECT photo_id FROM photo_taxa WHERE taxon_id=? AND is_representative=1 AND deleted_at IS NULL", [.text(taxonID.uuidString)]).first?.uuid("photo_id")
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
                        throw PhotoEditingError.invalid(L("封面须为已确认该物种的成片。"))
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
