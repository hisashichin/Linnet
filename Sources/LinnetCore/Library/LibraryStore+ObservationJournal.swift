import Foundation

extension LibraryStore {
    public func observationJournal(_ filter: ObservationJournalFilter = ObservationJournalFilter(), limit: Int = 200, offset: Int = 0) throws -> ObservationJournalPage {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        return try db.readTransaction {
            let query = try journalQuery(filter, database: db)
            let total = try Int(db.query("SELECT COUNT(*) AS n \(query.join) WHERE \(query.condition)", query.values).first!.integer("n"))
            let direction = filter.direction.sql
            // Unknown local dates/times sort last in either direction; UUID breaks all ties.
            let order = filter.sort == .observed
                ? "(\(JournalLocalDate.validSQL) IS NOT TRUE) ASC,o.observed_on \(direction),(o.observed_time IS NULL OR o.observed_time='') ASC,o.observed_time \(direction)"
                : "o.created_at \(direction)"
            let rows = try db.query("SELECT o.* \(query.join) WHERE \(query.condition) ORDER BY \(order),o.id ASC LIMIT ? OFFSET ?",
                                    query.values + [.integer(Int64(limit)), .integer(Int64(offset))])
            return ObservationJournalPage(entries: try journalEntries(rows, filter: filter, database: db), total: total)
        }
    }

    /// Aggregates raw local calendar days in one query, using exactly the list's predicate.
    public func observationCalendar(_ filter: ObservationJournalFilter = ObservationJournalFilter(), month: String) throws -> ObservationCalendarMonth {
        guard let interval = JournalLocalDate.monthInterval(month) else { throw AtlasDataError.invalidField("month") }
        let db = try connection()
        return try db.readTransaction {
            let q = try journalQuery(filter, database: db)
            let rows = try db.query("""
                SELECT o.observed_on AS day,COUNT(*) AS n,
                       COUNT(DISTINCT CASE WHEN o.identification_status='confirmed' AND t.rank='species' THEN t.id END) AS species,
                       COUNT(DISTINCT o.checklist_id) AS checklists
                \(q.join) WHERE \(q.condition) AND \(JournalLocalDate.validSQL)
                    AND o.observed_on>=? AND o.observed_on<? GROUP BY o.observed_on ORDER BY o.observed_on
                """, q.values + [.text(interval.start), .text(interval.end)])
            let bounds = try db.query("""
                SELECT MIN(CASE WHEN \(JournalLocalDate.validSQL) THEN o.observed_on END) AS first_day,
                       MAX(CASE WHEN \(JournalLocalDate.validSQL) THEN o.observed_on END) AS last_day,
                       COALESCE(SUM(CASE WHEN (\(JournalLocalDate.validSQL)) IS NOT TRUE THEN 1 ELSE 0 END),0) AS unknown
                \(q.join) WHERE \(q.condition)
                """, q.values).first!
            return try ObservationCalendarMonth(month: month, days: rows.map {
                try ObservationCalendarDay(date: $0.string("day"), observationCount: Int($0.integer("n")),
                                           speciesCount: Int($0.integer("species")), checklistCount: Int($0.integer("checklists")))
            }, unknownDateCount: Int(bounds.integer("unknown")), firstDate: bounds.optionalString("first_day"), lastDate: bounds.optionalString("last_day"))
        }
    }

    private func journalQuery(_ filter: ObservationJournalFilter, database db: SQLiteConnection) throws -> (join: String, condition: String, values: [SQLiteValue]) {
        if !filter.fromDate.isEmpty { try DataValidation.date(filter.fromDate) }
        if !filter.throughDate.isEmpty { try DataValidation.date(filter.throughDate) }
        guard filter.fromDate.isEmpty || filter.throughDate.isEmpty || filter.fromDate <= filter.throughDate else { throw ObservationImportError.invalid(L("开始日期不能晚于结束日期。")) }
        var clauses = ["o.deleted_at IS NULL"]; var values: [SQLiteValue] = []
        if let person = filter.personID {
            clauses.append("EXISTS(SELECT 1 FROM observation_observers oo WHERE oo.observation_id=o.id AND oo.person_id=? AND oo.deleted_at IS NULL)")
            values.append(.text(person.uuidString))
        }
        if filter.personID == nil, let members = filter.personIDs {
            clauses.append("EXISTS(SELECT 1 FROM observation_observers oo WHERE oo.observation_id=o.id AND oo.deleted_at IS NULL AND oo.person_id IN (SELECT value FROM json_each(?)))")
            values.append(.text(String(decoding: try JSONEncoder().encode(members.map(\.uuidString).sorted()), as: UTF8.self)))
        }
        if filter.lifeDexEvidenceOnly == true {
            let taxa = filter.taxonIDs.union(filter.taxonID.map { [$0] } ?? [])
            let ids = try speciesActivityRecordIDs(taxonIDs: taxa.isEmpty ? nil : taxa, personID: filter.personID, kind: .observation, database: db)
            clauses.append("o.id IN (SELECT value FROM json_each(?))")
            values.append(.text(String(decoding: try JSONEncoder().encode(ids.map(\.uuidString).sorted()), as: UTF8.self)))
        }
        if let checklist = filter.checklistID {
            let ids = try equivalentChecklistIDs(checklist).sorted { $0.uuidString < $1.uuidString }
            clauses.append(ids.isEmpty ? "0=1" : "o.checklist_id IN (" + ids.map { _ in "?" }.joined(separator: ",") + ")")
            values += ids.map { .text($0.uuidString) }
        }
        if let session = filter.sessionID { clauses.append("o.session_id=?"); values.append(.text(session.uuidString)) }
        if let source = filter.source { clauses.append("o.source=?"); values.append(.text(source.rawValue)) }
        if let taxonID = filter.taxonID { clauses.append("o.taxon_id=?"); values.append(.text(taxonID.uuidString)) }
        if let locationID = filter.locationID { clauses.append("o.location_id=?"); values.append(.text(locationID.uuidString)) }
        if let observationID = filter.observationID { clauses.append("o.id=?"); values.append(.text(observationID.uuidString)) }
        if filter.unconfirmedOnly { clauses.append("o.identification_status!='confirmed'") }
        if !filter.fromDate.isEmpty { clauses.append("o.observed_on>=?"); values.append(.text(filter.fromDate)) }
        if !filter.throughDate.isEmpty { clauses.append("o.observed_on<=?"); values.append(.text(filter.throughDate)) }
        BrowseQuery.selection("o.source", values: filter.sources.map(\.rawValue), clauses: &clauses, bindings: &values)
        BrowseQuery.selection("o.taxon_id", values: filter.taxonIDs.map(\.uuidString), clauses: &clauses, bindings: &values)
        BrowseQuery.selection("o.identification_status", values: filter.identificationStatuses.map(\.rawValue), clauses: &clauses, bindings: &values)
        BrowseQuery.taxonomy(filter.taxonomy, alias: "t", clauses: &clauses, bindings: &values)
        if !filter.groups.isEmpty {
            let grouped = try db.query("SELECT * FROM taxa WHERE deleted_at IS NULL").map { try ArchiveRepository.decode(TaxonFields.self, $0) }.compactMap { taxon -> (UUID, ObservationGroup)? in
                let l = taxon.fields.lineage
                guard let group = ObservationGroup.resolve(className: l.className, phylum: l.phylum, kingdom: l.kingdom, source: .manual, iconicName: nil) else { return nil }
                return (taxon.id, group)
            }
            let matching = grouped.filter { filter.groups.contains($0.1) }.map { $0.0.uuidString }.sorted()
            let allKnown = grouped.map { $0.0.uuidString }.sorted()
            let known = matching.isEmpty ? "0=1" : "(o.identification_status='confirmed' AND o.taxon_id IN (" + matching.map { _ in "?" }.joined(separator: ",") + "))"
            values += matching.map(SQLiteValue.text)
            // Source groups supplement pending/unknown taxonomy; they never override confirmed local ancestors.
            let unresolved = allKnown.isEmpty ? "1=1" : "(o.identification_status!='confirmed' OR o.taxon_id IS NULL OR o.taxon_id NOT IN (" + allKnown.map { _ in "?" }.joined(separator: ",") + "))"
            var sourceGroups: [String] = []
            if filter.groups.contains(.birds) { sourceGroups.append("o.source='ebird'") }
            let iconicNames: [String] = ["Aves", "Insecta", "Mammalia", "Reptilia", "Amphibia", "Actinopterygii", "Arachnida", "Mollusca", "Plantae", "Fungi"].filter {
                ObservationGroup.resolve(className: nil, phylum: nil, kingdom: nil, source: .inaturalist, iconicName: $0).map(filter.groups.contains) == true
            }
            if !iconicNames.isEmpty {
                let key = "lower(replace(replace(replace(replace(j.key,' ',''),'_',''),'/',''),'-',''))"
                sourceGroups.append("(o.source='inaturalist' AND EXISTS(SELECT 1 FROM json_each(o.raw_payload) j WHERE j.type='text' AND \(key)='iconictaxonname' AND lower(trim(j.value)) IN (" + iconicNames.map { _ in "?" }.joined(separator: ",") + ")))" )
            }
            if sourceGroups.isEmpty { clauses.append(known) }
            else {
                clauses.append("(" + known + " OR (" + unresolved + " AND (" + sourceGroups.joined(separator: " OR ") + ")))" )
                values += allKnown.map(SQLiteValue.text)
                values += iconicNames.map { .text($0.lowercased()) }
            }
        }
        if filter.mappableOnly { clauses += ["l.deleted_at IS NULL", "l.latitude IS NOT NULL", "l.longitude IS NOT NULL", "l.coordinate_precision!='withheld'"] }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            clauses.append("instr(lower(COALESCE(o.original_scientific_name,'')||' '||COALESCE(o.original_common_name,'')||' '||COALESCE(l.name,'')||' '||COALESCE(o.source_record_id,'')||' '||COALESCE(t.scientific_name,'')||' '||COALESCE(t.chinese_name,'')||' '||COALESCE(t.japanese_name,'')||' '||COALESCE(t.english_name,'')),lower(?))>0")
            values.append(.text(search))
        }
        let join = "FROM observations o LEFT JOIN locations l ON l.id=o.location_id AND l.deleted_at IS NULL LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL"
        return (join, clauses.joined(separator: " AND "), values)
    }

    private func journalEntries(_ rows: [SQLiteRow], filter: ObservationJournalFilter, database db: SQLiteConnection) throws -> [ObservationJournalEntry] {
        guard !rows.isEmpty else { return [] }
        func json(_ values: [String]) throws -> SQLiteValue { .text(String(decoding: try JSONEncoder().encode(values), as: UTF8.self)) }
        let observations = try rows.map { try ArchiveRepository.decode(ObservationFields.self, $0) }
        let ids = try json(observations.map { $0.id.uuidString })
        let people = try ConfigurationRepository.people(db)
        let observerRows = try db.query("SELECT observation_id,person_id FROM observation_observers WHERE deleted_at IS NULL AND observation_id IN (SELECT value FROM json_each(?))", [ids])
        var owners: [UUID: Set<UUID>] = [:]
        for row in observerRows { try owners[row.uuid("observation_id"), default: []].insert(row.uuid("person_id")) }
        func records<F: DatabaseFields>(_ type: F.Type, ids: [UUID]) throws -> [UUID: ArchiveRecord<F>] {
            guard !ids.isEmpty else { return [:] }
            return try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM \(F.table) WHERE deleted_at IS NULL AND id IN (SELECT value FROM json_each(?))", [json(ids.map(\.uuidString))]).map {
                let value = try ArchiveRepository.decode(F.self, $0); return (value.id, value)
            })
        }
        let locations = try records(LocationFields.self, ids: observations.compactMap { $0.fields.locationID })
        let accounts = try records(SourceAccountFields.self, ids: observations.compactMap { $0.fields.sourceAccountID })
        let taxa = try records(TaxonFields.self, ids: observations.compactMap { $0.fields.taxonID })
        // A species cover from another observation is never used as a journal thumbnail.
        let scope = filter.personID.map { Set([$0]) } ?? filter.personIDs
        let scopeClause = scope == nil ? "" : "AND p.photographer_person_id IN (SELECT value FROM json_each(?))"
        var bindings = [ids]
        if let scope { bindings.append(try json(scope.map(\.uuidString))) }
        let photos = try db.query("""
            SELECT po.observation_id,p.id AS photo_id FROM photo_observations po
            JOIN observations o ON o.id=po.observation_id AND o.deleted_at IS NULL AND o.identification_status='confirmed'
            JOIN photos p ON p.id=po.photo_id AND p.deleted_at IS NULL AND p.file_state='ready' AND p.media_role='personal' AND p.identification_status='confirmed'
            JOIN persons owner ON owner.id=p.photographer_person_id AND owner.is_active=1 AND owner.deleted_at IS NULL
            JOIN photo_taxa pt ON pt.photo_id=p.id AND pt.taxon_id=o.taxon_id AND pt.status='confirmed' AND pt.deleted_at IS NULL
            WHERE po.deleted_at IS NULL AND po.observation_id IN (SELECT value FROM json_each(?)) \(scopeClause)
            ORDER BY p.is_featured DESC,COALESCE(p.rating,0) DESC,p.id
            """, bindings)
        var thumbnails: [UUID: UUID] = [:]
        for row in photos { let id = try row.uuid("observation_id"); if thumbnails[id] == nil { thumbnails[id] = try row.uuid("photo_id") } }
        return observations.map { o in
            ObservationJournalEntry(observation: o, location: o.fields.locationID.flatMap { locations[$0] },
                observers: people.filter { owners[o.id, default: []].contains($0.id) }, account: o.fields.sourceAccountID.flatMap { accounts[$0] },
                taxon: o.fields.taxonID.flatMap { taxa[$0] }, thumbnailPhotoID: thumbnails[o.id])
        }
    }

    public func confirmTaxonMapping(id: UUID, expectedRevision: Int64, existingTaxonID: UUID? = nil, newTaxon: TaxonFields? = nil) throws {
        let db = try connection()
        try db.transaction {
            let mapping = try ArchiveRepository.record(TaxonMappingFields.self, id: id, in: db)
            guard mapping.metadata.revision == expectedRevision, mapping.fields.status != .confirmed,
                  (existingTaxonID == nil) != (newTaxon == nil) else { throw ObservationImportError.stalePreview }
            let taxon: Taxon
            if let existingTaxonID { taxon = try ArchiveRepository.record(TaxonFields.self, id: existingTaxonID, in: db) }
            else { taxon = try ArchiveRepository.insert(newTaxon!, into: db, origin: manifest.originDeviceID) }
            var fields = mapping.fields; fields.taxonID = taxon.id; fields.status = .confirmed
            _ = try updateImportedFields(fields, id: id, revision: expectedRevision, database: db)
            var condition = "source=? AND identification_status!='confirmed' AND deleted_at IS NULL"
            var values: [SQLiteValue] = [.text(fields.source.rawValue)]
            if let sourceID = fields.sourceTaxonID { condition += " AND original_taxon_id=?"; values.append(.text(sourceID)) }
            else { condition += " AND original_taxon_id IS NULL AND original_scientific_name=?"; values.append(.text(fields.originalScientificName)) }
            // Only rows imported under this exact taxonomy version are eligible. Legacy/manual rows remain untouched.
            let candidates = try db.query("SELECT o.* FROM observations o WHERE \(condition) AND EXISTS(SELECT 1 FROM observation_import_items i JOIN observation_import_batches b ON b.id=i.batch_id WHERE i.observation_id=o.id AND i.status IN ('inserted','updated'))", values)
            for row in candidates {
                var observation = try ObservationFields(row: row)
                let raw = (try? JSONDecoder().decode([String: String].self, from: Data(observation.rawPayload.utf8))) ?? [:]
                let version = raw.first(where: { CSVReader.normalizeHeader($0.key) == "taxonomyversion" })?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard version == fields.taxonomyVersion else { continue }
                observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
                _ = try updateImportedFields(observation, id: row.uuid("id"), revision: row.integer("revision"), database: db)
            }
        }
    }
}
