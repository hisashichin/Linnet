import Foundation

extension LibraryStore {
    public func taxonMapping(id: UUID) throws -> TaxonSourceMapping { try ArchiveRepository.record(TaxonMappingFields.self, id: id, in: connection()) }
    /// The name behind "记录的名称与物种不一致" of a species: one its records carry that is matched to another species, or to none;
    /// else one that is matched to it or reads as it does. The member's own records come first: a name that waits is only listed for
    /// whoever recorded it.
    public func mappingInQuestion(taxonID: UUID, personID: UUID? = nil) throws -> UUID? {
        let db = try connection()
        let carried = try db.query("""
            SELECT m.id FROM observations o JOIN taxon_source_mappings m ON m.source=o.source AND m.deleted_at IS NULL
                AND ((o.original_taxon_id IS NOT NULL AND m.source_taxon_id=o.original_taxon_id) OR (o.original_taxon_id IS NULL AND m.source_taxon_id IS NULL AND m.original_scientific_name=o.original_scientific_name))
            WHERE o.taxon_id=?1 AND o.deleted_at IS NULL AND (m.status!='confirmed' OR m.taxon_id IS NOT o.taxon_id)
            ORDER BY EXISTS(SELECT 1 FROM observation_observers oo WHERE oo.observation_id=o.id AND oo.person_id=?2 AND oo.deleted_at IS NULL) DESC,o.observed_on DESC,m.id LIMIT 1
            """, [.text(taxonID.uuidString), .optional(personID)])
        return try (carried.first ?? db.query("""
            SELECT m.id FROM taxon_source_mappings m LEFT JOIN taxa t ON t.id=?1
            WHERE m.deleted_at IS NULL AND (m.taxon_id=?1 OR m.original_scientific_name=t.scientific_name COLLATE NOCASE) ORDER BY m.taxon_id IS ?1,m.id LIMIT 1
            """, [.text(taxonID.uuidString)]).first)?.uuid("id")
    }
    public func inboxCounts(_ filter: InboxFilter = InboxFilter()) throws -> [InboxCount] {
        let db = try connection()
        return try db.readTransaction {
            let settled = try uncountedMappings(database: db)
            return try InboxCategory.allCases.map { category in
                let query = InboxQuery.make(category, filter: filter, settled: settled)
                let count = try Int(db.query("SELECT COUNT(*) AS n FROM (\(query.sql))", query.values).first!.integer("n"))
                return InboxCount(category: category, count: count)
            }
        }
    }

    public func inbox(_ category: InboxCategory, filter: InboxFilter = InboxFilter(), limit: Int = 200, offset: Int = 0) throws -> InboxPage {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        return try db.readTransaction {
            let query = InboxQuery.make(category, filter: filter, settled: category == .pendingMappings ? try uncountedMappings(database: db) : [:])
            let total = try Int(db.query("SELECT COUNT(*) AS n FROM (\(query.sql))", query.values).first!.integer("n"))
            let entries = try db.query("SELECT * FROM (\(query.sql)) ORDER BY sort_date DESC,id LIMIT ? OFFSET ?", query.values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { row in
                var entry = try InboxEntry(id: row.string("id"), title: row.string("title"), detail: row.string("detail"), photoID: row.optionalUUID("photo_id"),
                    observationID: row.optionalUUID("observation_id"), mappingID: row.optionalUUID("mapping_id"),
                    photoImportBatchID: row.optionalUUID("photo_batch_id"), observationImportBatchID: row.optionalUUID("observation_batch_id"))
                if category == .sourceConflicts, let raw = try? JSONDecoder().decode([String: String].self, from: Data(row.string("raw_payload").utf8)) { entry.source = CSVSourceLine(raw) }
                return entry
            }
            return InboxPage(entries: entries, total: total)
        }
    }

    /// Read-only suggestions. A shared wall-clock date never confirms identity or evidence.
    public func observationCandidates(photoID: UUID, limit: Int = 50) throws -> [ObservationMatchCandidate] {
        guard (1...100).contains(limit) else { throw AtlasDataError.invalidField("pagination") }
        let photo = try ArchiveRepository.record(PhotoFields.self, id: photoID, in: connection())
        guard photo.fields.mediaRole == .personal, photo.fields.fileState == .ready,
              let timestamp = photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal else { return [] }
        let date = String(timestamp.prefix(10)); try DataValidation.date(date)
        var filter = ObservationJournalFilter(); filter.fromDate = date; filter.throughDate = date
        let entries = try observationJournal(filter, limit: limit).entries
        let linked = try Set(connection().query("SELECT observation_id FROM photo_observations WHERE photo_id=? AND deleted_at IS NULL", [.text(photoID.uuidString)]).map { try $0.uuid("observation_id") })
        return try entries.filter { !linked.contains($0.id) }.map { entry in
            var reasons = [L("日期相同：") + date]
            if let id = photo.fields.locationID, id == entry.location?.id { reasons.append(L("地点相同")) }
            if let id = entry.observation.fields.taxonID,
               try !connection().query("SELECT id FROM photo_taxa WHERE photo_id=? AND taxon_id=? AND status='confirmed' AND deleted_at IS NULL", [.text(photoID.uuidString), .text(id.uuidString)]).isEmpty { reasons.append(L("物种相同")) }
            return ObservationMatchCandidate(entry: entry, reasons: reasons)
        }
    }
}

enum InboxQuery {
    struct Query { let sql: String; let values: [SQLiteValue] }
    /// A later import of the same account that went through is what the library holds now: what an earlier one left differing, or
    /// failed to bring, is no longer asked about.
    private static let notSettledSince = " AND NOT EXISTS(SELECT 1 FROM observation_import_batches later WHERE later.source_account_id=b.source_account_id AND later.status='completed' AND later.deleted_at IS NULL AND later.created_at>b.created_at)"
    // Every variant returns one consistent, typed navigation target.
    /// `settled`: names eBird counts as no species, which nobody has to decide.
    static func make(_ category: InboxCategory, filter: InboxFilter, settled: [UUID: EBirdUncountedName] = [:]) -> Query {
        var values: [SQLiteValue] = []
        let emptyTargets = "NULL AS observation_id,NULL AS mapping_id,NULL AS photo_batch_id,NULL AS observation_batch_id"
        switch category {
        case .unassociatedPhotos, .unidentifiedPhotos, .candidatePhotos, .missingDates, .missingDevices, .unlinkedObservations, .observationCandidates:
            var clauses = ["p.deleted_at IS NULL", "p.file_state='ready'"]
            if let personID = filter.personID { clauses += ["p.media_role='personal'", "p.photographer_person_id=?"]; values.append(.text(personID.uuidString)) }
            else if !filter.includeExternalReferences { clauses.append("p.media_role='personal'") }
            switch category {
            case .unassociatedPhotos:
                clauses.append("NOT EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL) AND NOT EXISTS(SELECT 1 FROM photo_observations po WHERE po.photo_id=p.id AND po.deleted_at IS NULL) AND NOT EXISTS(SELECT 1 FROM photo_sessions ps WHERE ps.photo_id=p.id AND ps.deleted_at IS NULL)")
            case .unidentifiedPhotos:
                clauses.append("NOT EXISTS(SELECT 1 FROM photo_non_birds nb WHERE nb.photo_id=p.id) AND NOT EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL)")
            case .candidatePhotos: clauses.append("EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.status='candidate' AND pt.deleted_at IS NULL)")
            case .missingDates: clauses.append("COALESCE(p.corrected_capture_local,p.capture_local) IS NULL")
            case .missingDevices: clauses.append("p.camera_device_id IS NULL")
            case .unlinkedObservations, .observationCandidates:
                clauses += ["p.media_role='personal'", "NOT EXISTS(SELECT 1 FROM photo_observations po WHERE po.photo_id=p.id AND po.deleted_at IS NULL)"]
                if category == .observationCandidates { clauses.append("COALESCE(p.corrected_capture_local,p.capture_local) IS NOT NULL AND EXISTS(SELECT 1 FROM observations o WHERE o.deleted_at IS NULL AND o.observed_on=substr(COALESCE(p.corrected_capture_local,p.capture_local),1,10))") }
            default: break
            }
            return Query(sql: "SELECT p.id,COALESCE(NULLIF(p.title,''),p.original_filename) AS title,p.original_filename||' · '||CASE WHEN p.media_role='personal' THEN '\(L("成片"))' ELSE '\(L("外部参考"))' END AS detail,p.created_at AS sort_date,p.id AS photo_id,\(emptyTargets) FROM photos p WHERE " + clauses.joined(separator: " AND "), values: values)
        case .unconfirmedObservations:
            let scope = ReviewQuery.observations(personID: filter.personID)
            return Query(sql: """
                SELECT o.id,COALESCE(o.original_common_name,o.original_scientific_name,'\(L("未鉴定"))') AS title,
                    o.observed_on||' · '||o.source AS detail,o.observed_on AS sort_date,NULL AS photo_id,o.id AS observation_id,
                    NULL AS mapping_id,NULL AS photo_batch_id,NULL AS observation_batch_id
                FROM observations o WHERE \(scope.sql) AND o.identification_status!='confirmed'
                """, values: scope.values)
        case .pendingMappings:
            var clauses = ["m.deleted_at IS NULL", "m.status='pending'"]
            if !settled.isEmpty {
                clauses.append("m.id NOT IN (" + settled.map { _ in "?" }.joined(separator: ",") + ")")
                values += settled.keys.map { .text($0.uuidString) }
            }
            if let personID = filter.personID {
                clauses.append("EXISTS(SELECT 1 FROM observations o JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL WHERE o.deleted_at IS NULL AND oo.person_id=? AND o.source=m.source AND ((m.source_taxon_id IS NOT NULL AND o.original_taxon_id=m.source_taxon_id) OR (m.source_taxon_id IS NULL AND o.original_taxon_id IS NULL AND o.original_scientific_name=m.original_scientific_name)))")
                values.append(.text(personID.uuidString))
            }
            return Query(sql: "SELECT m.id,m.original_scientific_name AS title,m.source||' · '||COALESCE(m.original_common_name,'')||' · '||m.taxonomy_version AS detail,m.created_at AS sort_date,NULL AS photo_id,NULL AS observation_id,m.id AS mapping_id,NULL AS photo_batch_id,NULL AS observation_batch_id FROM taxon_source_mappings m WHERE " + clauses.joined(separator: " AND "), values: values)
        case .sourceConflicts:
            let scope = filter.personID == nil ? "" : " AND instr(b.observer_ids_json,?)>0"
            if let id = filter.personID { values.append(.text(id.uuidString)) }
            return Query(sql: """
                SELECT i.id,COALESCE(i.source_record_id,'\(L("未命名"))') AS title,
                    i.status||' · '||COALESCE(i.message,'') AS detail,i.created_at AS sort_date,
                    NULL AS photo_id,NULL AS observation_id,NULL AS mapping_id,NULL AS photo_batch_id,b.id AS observation_batch_id,i.raw_payload
                FROM observation_import_items i JOIN observation_import_batches b ON b.id=i.batch_id
                WHERE i.deleted_at IS NULL AND b.deleted_at IS NULL AND i.status IN ('kept','conflict')\(scope)\(notSettledSince)
                """, values: values)
        case .importIssues:
            let photoScope: String
            let csvScope: String
            if let id = filter.personID {
                photoScope = " AND CASE WHEN json_valid(i.fields_json) THEN json_extract(i.fields_json,'$.photographerPersonID') END=?"; csvScope = " AND instr(b.observer_ids_json,?)>0"
                values += [.text(id.uuidString), .text(id.uuidString)]
            } else { photoScope = ""; csvScope = "" }
            return Query(sql: """
                SELECT i.id,i.original_filename AS title,'JPEG · '||i.status||' · '||COALESCE(i.error_message,'') AS detail,i.created_at AS sort_date,
                    i.photo_id,NULL AS observation_id,NULL AS mapping_id,i.batch_id AS photo_batch_id,NULL AS observation_batch_id
                FROM photo_import_items i WHERE i.deleted_at IS NULL AND i.status IN ('failed','needs_review','planned','copying','staged','published')\(photoScope)
                UNION ALL
                SELECT b.id,b.filename AS title,'CSV · '||b.status||' · '||COALESCE(b.message,'') AS detail,b.created_at AS sort_date,
                    NULL AS photo_id,NULL AS observation_id,NULL AS mapping_id,NULL AS photo_batch_id,b.id AS observation_batch_id
                FROM observation_import_batches b WHERE b.deleted_at IS NULL AND b.status IN ('failed','running')\(csvScope)\(notSettledSince)
                """, values: values)
        }
    }
}
