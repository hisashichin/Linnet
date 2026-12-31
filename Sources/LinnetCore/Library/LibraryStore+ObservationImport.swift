import CSQLite
import Foundation

/// A checklist an import brought, which is one outing, or changed.
public struct ImportedChecklist: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// yyyy-MM-dd
    public let date: String
    public let place: String
    public let isNew: Bool
}

extension LibraryStore {
    public func previewObservationImport(_ file: ObservationImportFile, accountID: UUID, observerIDs: [UUID],
                                         policy: ObservationChangePolicy = .keepExisting) throws -> ObservationImportPlan {
        try ObservationImportPlanner.plan(file, accountID: accountID, observerIDs: observerIDs, policy: policy, libraryID: manifest.libraryID, database: connection())
    }

    public func importObservations(_ plan: ObservationImportPlan,
                                   progress: (@Sendable (ObservationImportProgress) -> Void)? = nil) throws -> ObservationImportResult {
        try runObservationImport(plan, progress: progress, failAfter: nil)
    }

    /// One CSV is one atomic business transaction. An interrupted transaction leaves no partial observations.
    func runObservationImport(_ plan: ObservationImportPlan, progress: (@Sendable (ObservationImportProgress) -> Void)? = nil,
                              failAfter: Int?) throws -> ObservationImportResult {
        guard plan.libraryID == manifest.libraryID, plan.canImport else { throw ObservationImportError.stalePreview }
        if let url = plan.file.url {
            guard try ImportCanonical.hash(CSVReader.read(url)) == plan.file.sha256 else { throw ObservationImportError.sourceChanged }
        }
        let db = try connection(); let batchID = UUID()
        do {
            return try db.transaction {
                let refreshed = try previewObservationImport(plan.file, accountID: plan.accountID, observerIDs: plan.observerIDs, policy: plan.policy)
                guard plan.signature == refreshed.signature else { throw ObservationImportError.stalePreview }
                try Task.checkCancellation()
                try insertObservationBatch(plan, id: batchID, status: "running", message: nil, database: db)
                var inserted = 0, updated = 0, duplicates = 0, conflicts = 0
                var checklists: [String: UUID] = [:]
                for (index, pair) in zip(plan.file.rows, plan.rows).enumerated() {
                    try Task.checkCancellation()
                    let (row, preview) = pair
                    var observationID = preview.existingObservationID
                    var before: String?
                    let status: String
                    if preview.disposition == .new || (preview.disposition == .changed && plan.policy.writesChanges) {
                        var fields = row.observation!
                        let locationID = try row.location.map { try importLocation($0, database: db) }
                        fields.sourceAccountID = plan.accountID; fields.locationID = locationID
                        if var checklist = row.checklist {
                            if let cached = checklists[checklist.submissionID] { fields.checklistID = cached }
                            else {
                                checklist.sourceAccountID = plan.accountID; checklist.locationID = locationID
                                let saved: Checklist
                                if let id = preview.checklistID {
                                    let old = try ArchiveRepository.record(ChecklistFields.self, id: id, in: db)
                                    if old.fields.rawPayload != checklist.rawPayload {
                                        checklist.sessionID = old.fields.sessionID
                                        saved = try updateImportedFields(checklist, id: id, revision: old.metadata.revision, database: db)
                                    } else { saved = old }
                                } else { saved = try ArchiveRepository.insert(checklist, into: db, origin: manifest.originDeviceID) }
                                fields.checklistID = saved.id; checklists[checklist.submissionID] = saved.id
                            }
                        }
                        try registerPendingMapping(row, database: db)
                        if let id = observationID {
                            let reviving = preview.disposition == .new
                            if reviving { try reviveWithdrawn(id, database: db) }
                            let old = try ArchiveRepository.record(ObservationFields.self, id: id, in: db)
                            before = try ImportCanonical.json(old)
                            fields.sessionID = old.fields.sessionID
                            fields.taxonID = old.fields.taxonID; fields.identificationStatus = old.fields.identificationStatus
                            // A changed source identity never keeps the species that belonged to the old name.
                            if ObservationImportPlanner.identityChanged(old.fields, fields) {
                                fields.taxonID = preview.taxonID; fields.identificationStatus = preview.taxonID == nil ? .unidentified : .confirmed
                            }
                            if fields.taxonID == nil, let mapped = preview.taxonID { fields.taxonID = mapped; fields.identificationStatus = .confirmed }
                            _ = try updateImportedFields(fields, id: id, revision: old.metadata.revision, database: db)
                            if reviving { inserted += 1 } else { updated += 1 }
                            status = reviving ? "inserted" : "updated"
                        } else {
                            fields.taxonID = preview.taxonID; fields.identificationStatus = preview.taxonID == nil ? .unidentified : .confirmed
                            let saved = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
                            for personID in plan.observerIDs {
                                _ = try ArchiveRepository.insert(ObserverFields(observationID: saved.id, personID: personID), into: db, origin: manifest.originDeviceID)
                            }
                            observationID = saved.id; inserted += 1; status = "inserted"
                        }
                    } else if preview.disposition == .duplicate { duplicates += 1; status = "duplicate" }
                    else { conflicts += 1; status = preview.disposition == .changed ? "kept" : "conflict" }
                    try insertObservationLog(row, batchID: batchID, observationID: observationID, status: status, before: before, message: preview.message, database: db)
                    progress?(ObservationImportProgress(completed: index + 1, total: plan.rows.count))
                    if failAfter == index + 1 { throw ObservationImportError.invalid("[TEST FIXTURE] interrupted CSV transaction") }
                }
                try Task.checkCancellation()
                // Records this file renumbered into a newer release may settle a split held for review.
                try settleSplitsNamedBySource(database: db)
                var withdrawn = 0
                if plan.policy == .reconcileChecklists {
                    for item in plan.reconciliations where item.kind == .withdrawn {
                        try withdraw(item.observationID, revision: item.revision, reason: item.reason + L("（") + plan.file.filename + L("）"), bySource: true, database: db)
                        withdrawn += 1
                    }
                }
                try db.execute("UPDATE observation_import_batches SET status='completed',message=?,inserted_count=?,updated_count=?,duplicate_count=?,conflict_count=?,updated_at=?,revision=revision+1 WHERE id=?",
                    [.optional(withdrawn == 0 ? nil : L("按文件作废 \(withdrawn) 条，可在“设置 › 资料库”中恢复。")), .integer(Int64(inserted)), .integer(Int64(updated)), .integer(Int64(duplicates)), .integer(Int64(conflicts)), .text(RecordTimestamp.encode(Date())), .text(batchID.uuidString)])
                return ObservationImportResult(batchID: batchID, inserted: inserted, updated: updated, duplicates: duplicates, conflicts: conflicts, cancelled: false, withdrawn: withdrawn)
            }
        } catch ObservationImportError.stalePreview { throw ObservationImportError.stalePreview }
        catch {
            let cancelled = error is CancellationError, failure = Self.importFailure(error)
            // The business transaction has rolled back. Preserve an audit if storage is still writable.
            try? db.transaction {
                try insertObservationBatch(plan, id: batchID, status: cancelled ? "cancelled" : "failed", message: cancelled ? nil : failure.localizedDescription, database: db)
                for row in plan.file.rows {
                    try insertObservationLog(row, batchID: batchID, observationID: nil, status: cancelled ? "cancelled" : "failed", before: nil,
                                             message: cancelled ? L("已取消，未导入任何记录。") : failure.localizedDescription, database: db)
                }
            }
            if cancelled { return ObservationImportResult(batchID: batchID, inserted: 0, updated: 0, duplicates: 0, conflicts: 0, cancelled: true) }
            throw failure
        }
    }

    /// Why nothing was written, and what to do, in words that need no knowing of the library's workings: they stay in its record.
    static func importFailure(_ error: Error) -> ObservationImportError {
        if let known = error as? ObservationImportError { return known }
        return switch (error as? SQLiteFailure).map({ $0.code & 0xff }) {
        case SQLITE_FULL: .invalid(L("磁盘空间不足，请腾出空间后重新导入。"))
        case SQLITE_READONLY, SQLITE_IOERR, SQLITE_CANTOPEN: .invalid(L("资料库所在的磁盘无法写入，请检查磁盘后重新导入。"))
        default: .invalid(L("写入资料库时出错，请重新导入。"))
        }
    }

    private func importLocation(_ fields: LocationFields, database db: SQLiteConnection) throws -> UUID {
        let keys = fields.databaseValues.keys.sorted()
        let whereClause = keys.map { "\($0) IS ?" }.joined(separator: " AND ")
        if let existing = try db.query("SELECT id FROM locations WHERE \(whereClause) AND deleted_at IS NULL LIMIT 1", keys.map { fields.databaseValues[$0]! }).first { return try existing.uuid("id") }
        return try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID).id
    }

    private func registerPendingMapping(_ row: CSVObservationRow, database db: SQLiteConnection) throws {
        guard let fields = row.observation, let name = fields.originalScientificName else { return }
        if try ObservationImportPlanner.mapping(for: row, database: db) != nil { return }
        // An ID/name disagreement leaves the new observation unidentified. Keep the
        // existing external identity for review rather than inserting a conflicting mapping.
        let existing = try db.query("SELECT id FROM taxon_source_mappings WHERE source=? AND source_taxon_id IS ? AND taxonomy_version=? AND (source_taxon_id IS NOT NULL OR original_scientific_name=?) AND deleted_at IS NULL LIMIT 1",
            [.text(fields.source.rawValue), .optional(fields.originalTaxonID), .text(row.taxonomyVersion), .text(name)])
        if !existing.isEmpty { return }
        var mapping = TaxonMappingFields(source: fields.source, originalScientificName: name)
        mapping.sourceTaxonID = fields.originalTaxonID; mapping.originalCommonName = fields.originalCommonName; mapping.taxonomyVersion = row.taxonomyVersion
        let cached = try TaxonomyOfflineMatcher.match(row, database: db)
        if let cached { mapping.taxonID = cached.taxonID; mapping.status = .confirmed }
        let saved = try ArchiveRepository.insert(mapping, into: db, origin: manifest.originDeviceID)
        if let cached { try taxonomyMetadata("taxonomy.mapping.v2." + saved.id.uuidString, value: cached.documentID, database: db) }
    }

    func updateImportedFields<F: DatabaseFields>(_ fields: F, id: UUID, revision: Int64, database db: SQLiteConnection) throws -> ArchiveRecord<F> {
        try fields.validate()
        let keys = fields.databaseValues.keys.sorted()
        try db.execute("UPDATE \(F.table) SET \(keys.map { "\($0)=?" }.joined(separator: ",")),updated_at=?,revision=revision+1 WHERE id=? AND revision=? AND deleted_at IS NULL",
                       keys.map { fields.databaseValues[$0]! } + [.text(RecordTimestamp.encode(Date())), .text(id.uuidString), .integer(revision)])
        guard db.changedRowCount == 1 else { throw ObservationImportError.stalePreview }
        return try ArchiveRepository.record(F.self, id: id, in: db)
    }

    private func insertObservationBatch(_ plan: ObservationImportPlan, id: UUID, status: String, message: String?, database db: SQLiteConnection) throws {
        let timestamp = RecordTimestamp.encode(Date())
        try db.execute("""
            INSERT INTO observation_import_batches(id,source_account_id,filename,sha256,format,observer_ids_json,policy,status,message,created_at,updated_at,origin_device_id)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(id.uuidString), .text(plan.accountID.uuidString), .text(plan.file.filename), .text(plan.file.sha256), .text(plan.file.format.rawValue),
                   .text(try ImportCanonical.json(plan.observerIDs)), .text(plan.policy.rawValue), .text(status), .optional(message), .text(timestamp), .text(timestamp), .text(manifest.originDeviceID.uuidString)])
    }

    private func insertObservationLog(_ row: CSVObservationRow, batchID: UUID, observationID: UUID?, status: String, before: String?, message: String?, database db: SQLiteConnection) throws {
        let timestamp = RecordTimestamp.encode(Date())
        try db.execute("""
            INSERT INTO observation_import_items(id,batch_id,source_line,source_record_id,source_item_key,observation_id,status,raw_payload,before_fields_json,message,created_at,updated_at,origin_device_id)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(UUID().uuidString), .text(batchID.uuidString), .integer(Int64(row.line)), .optional(row.observation?.sourceRecordID),
                   .optional(row.observation?.sourceItemKey), .optional(observationID), .text(status), .text(try ImportCanonical.json(row.raw)), .optional(before), .optional(message),
                   .text(timestamp), .text(timestamp), .text(manifest.originDeviceID.uuidString)])
    }

    /// With a member, only the imports made with that member's source accounts.
    public func observationImportBatches(limit: Int = 100, personID: UUID? = nil) throws -> [ObservationImportBatch] {
        guard (1...500).contains(limit) else { throw AtlasDataError.invalidField("pagination") }
        let person: SQLiteValue = personID.map { .text($0.uuidString) } ?? .null
        return try connection().query("""
            SELECT b.* FROM observation_import_batches b LEFT JOIN source_accounts a ON a.id=b.source_account_id
            WHERE b.deleted_at IS NULL AND (?1 IS NULL OR a.person_id=?1) ORDER BY b.created_at DESC,b.id DESC LIMIT ?2
            """, [person, .integer(Int64(limit))]).map {
            try ObservationImportBatch(id: $0.uuid("id"), filename: $0.string("filename"), format: $0.string("format"), status: $0.string("status"), createdAt: $0.string("created_at"),
                inserted: Int($0.integer("inserted_count")), updated: Int($0.integer("updated_count")), duplicates: Int($0.integer("duplicate_count")), conflicts: Int($0.integer("conflict_count")), message: $0.optionalString("message"), sourceAccountID: $0.optionalUUID("source_account_id"), policy: $0.string("policy"))
        }
    }

    /// The checklists each import brought or changed, for a person's imports, the latest day first: one is new to the import
    /// that has it first, and changed by any later one.
    public func importedChecklists(personID: UUID? = nil) throws -> [UUID: [ImportedChecklist]] {
        let person: SQLiteValue = personID.map { .text($0.uuidString) } ?? .null
        var seen = Set<UUID>(), found: [UUID: [ImportedChecklist]] = [:]
        for row in try connection().query("""
            SELECT b.id AS batch,o.checklist_id AS checklist,c.observed_on AS day,l.name AS place
            FROM observation_import_batches b LEFT JOIN source_accounts a ON a.id=b.source_account_id
            JOIN observation_import_items i ON i.batch_id=b.id AND i.status IN ('inserted','updated')
            JOIN observations o ON o.id=i.observation_id JOIN checklists c ON c.id=o.checklist_id LEFT JOIN locations l ON l.id=c.location_id
            WHERE b.deleted_at IS NULL AND (?1 IS NULL OR a.person_id=?1)
            GROUP BY b.id,o.checklist_id ORDER BY b.created_at,b.id,c.observed_on DESC,c.observed_time DESC
            """, [person]) {
            let batch = try row.uuid("batch"), checklist = try row.uuid("checklist")
            try found[batch, default: []].append(ImportedChecklist(id: checklist, date: row.string("day"), place: row.optionalString("place") ?? "", isNew: seen.insert(checklist).inserted))
        }
        return found
    }

    public func observationImportLog(batchID: UUID, limit: Int = 500, offset: Int = 0) throws -> [ObservationImportLogItem] {
        guard (1...1000).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        return try connection().query("SELECT * FROM observation_import_items WHERE batch_id=? ORDER BY source_line LIMIT ? OFFSET ?", [.text(batchID.uuidString), .integer(Int64(limit)), .integer(Int64(offset))]).map {
            var item = try ObservationImportLogItem(id: $0.uuid("id"), line: Int($0.integer("source_line")), sourceRecordID: $0.optionalString("source_record_id"), status: $0.string("status"), message: $0.optionalString("message"))
            if let raw = try? JSONDecoder().decode([String: String].self, from: Data($0.string("raw_payload").utf8)) {
                let line = CSVSourceLine(raw)
                item.commonName = line.commonName; item.scientificName = line.scientificName; item.count = line.count; item.observedOn = line.observedOn; item.location = line.location
            }
            return item
        }
    }
}
