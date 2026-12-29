import Foundation

extension LibraryStore {
    public func statistics(_ filter: StatisticsFilter = StatisticsFilter()) throws -> StatisticsReport {
        try ReviewQuery.validate(filter)
        let db = try connection()
        return try db.readTransaction {
            let summary = try ReviewQuery.statistics(filter, database: db)
            let people = try ConfigurationRepository.people(db).map { person in
                try PersonStatistics(person: person, summary: ReviewQuery.statistics(StatisticsFilter(personID: person.id, year: filter.year), database: db))
            }
            let scope = ReviewQuery.observations(personID: filter.personID)
            let annual = try db.query("""
                SELECT substr(first_on,1,4) AS year,COUNT(*) AS n FROM (
                    SELECT MIN(o.observed_on) AS first_on FROM observations o JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
                    WHERE \(scope.sql) AND \(ReviewQuery.confirmedSpecies) GROUP BY o.taxon_id
                ) GROUP BY year ORDER BY year
                """, scope.values).map { row in
                    try AnnualSpeciesCount(year: Int(row.string("year")) ?? 0, newSpecies: Int(row.integer("n")))
                }.filter { filter.year == nil || $0.year == filter.year }
            let photos = ReviewQuery.personalPhotos(personID: filter.personID)
            let years = try db.query("""
                SELECT DISTINCT year FROM (
                    SELECT substr(o.observed_on,1,4) AS year FROM observations o WHERE \(scope.sql)
                    UNION SELECT substr(COALESCE(p.corrected_capture_local,p.capture_local),1,4) AS year FROM photos p
                        WHERE \(photos.sql) AND COALESCE(p.corrected_capture_local,p.capture_local) IS NOT NULL
                ) ORDER BY year DESC
                """, scope.values + photos.values).compactMap { Int(try $0.string("year")) }
            let groups = try ReviewQuery.groupCoverage(filter, database: db)
            let regions = try ReviewQuery.regionCoverage(ReviewQuery.observations(personID: filter.personID, year: filter.year), database: db)
            return StatisticsReport(summary: summary, people: people, observedGroups: groups.0, unclassifiedGroupRecords: groups.1, regions: regions.0, unassignedRegionRecords: regions.1, annualNewSpecies: annual, availableYears: years)
        }
    }

    public func lifeList(_ filter: StatisticsFilter = StatisticsFilter(), limit: Int = 200, offset: Int = 0) throws -> LifeListPage {
        try ReviewQuery.validate(filter)
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        return try db.readTransaction {
            let history = ReviewQuery.observations(personID: filter.personID)
            let period = ReviewQuery.observations(personID: filter.personID, year: filter.year)
            let prefix = """
            WITH history AS (
                SELECT o.taxon_id,MIN(o.observed_on) AS first_on,MAX(o.observed_on) AS last_on
                FROM observations o JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
                WHERE \(history.sql) AND \(ReviewQuery.confirmedSpecies) GROUP BY o.taxon_id
            ), period AS (
                SELECT o.taxon_id,COUNT(*) AS n FROM observations o JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
                WHERE \(period.sql) AND \(ReviewQuery.confirmedSpecies) GROUP BY o.taxon_id
            )
            """
            let join = " FROM taxa t JOIN history h ON h.taxon_id=t.id JOIN period p ON p.taxon_id=t.id"
            let values = history.values + period.values
            let total = try Int(db.query(prefix + " SELECT COUNT(*) AS n" + join, values).first!.integer("n"))
            let entries = try db.query(prefix + " SELECT t.*,h.first_on,h.last_on,p.n" + join + " ORDER BY h.first_on,lower(t.scientific_name),t.id LIMIT ? OFFSET ?", values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { row in
                try LifeListEntry(taxon: ArchiveRepository.decode(TaxonFields.self, row), firstObservedOn: row.string("first_on"), lastObservedOn: row.string("last_on"), periodObservationCount: Int(row.integer("n")))
            }
            return LifeListPage(entries: entries, total: total)
        }
    }
}

enum ReviewQuery {
    struct Scope { let sql: String; let values: [SQLiteValue] }
    static let confirmedSpecies = "o.identification_status='confirmed' AND t.rank='species' AND (o.count_kind!='exact' OR o.count_value>0)"

    static func validate(_ filter: StatisticsFilter) throws {
        guard filter.year.map({ (1...9999).contains($0) }) ?? true else { throw AtlasDataError.invalidField("date") }
    }
    static func observations(personID: UUID?, year: Int? = nil) -> Scope {
        var clauses = ["o.deleted_at IS NULL"]; var values: [SQLiteValue] = []
        if let personID {
            clauses.append("EXISTS(SELECT 1 FROM observation_observers oo WHERE oo.observation_id=o.id AND oo.person_id=? AND oo.deleted_at IS NULL)")
            values.append(.text(personID.uuidString))
        }
        if let year { clauses.append("substr(o.observed_on,1,4)=?"); values.append(.text(String(format: "%04d", year))) }
        return Scope(sql: clauses.joined(separator: " AND "), values: values)
    }
    static func personalPhotos(personID: UUID?, year: Int? = nil) -> Scope {
        var clauses = ["p.deleted_at IS NULL", "p.file_state='ready'", "p.media_role='personal'"]; var values: [SQLiteValue] = []
        if let personID { clauses.append("p.photographer_person_id=?"); values.append(.text(personID.uuidString)) }
        if let year { clauses.append("substr(COALESCE(p.corrected_capture_local,p.capture_local),1,4)=?"); values.append(.text(String(format: "%04d", year))) }
        return Scope(sql: clauses.joined(separator: " AND "), values: values)
    }
    static func statistics(_ filter: StatisticsFilter, database db: SQLiteConnection) throws -> ArchiveStatistics {
        let observed = observations(personID: filter.personID, year: filter.year)
        let photo = personalPhotos(personID: filter.personID, year: filter.year)
        let undated = personalPhotos(personID: filter.personID)
        let row = try db.query("""
            SELECT COUNT(*) AS records,COUNT(DISTINCT CASE WHEN \(confirmedSpecies) THEN o.taxon_id END) AS species,
                COALESCE(SUM(o.session_id IS NULL),0) AS ungrouped,COUNT(DISTINCT o.checklist_id) AS checklists,
                COALESCE(SUM(o.identification_status!='confirmed' OR t.id IS NULL OR t.rank!='species'),0) AS unresolved,
                COALESCE(SUM(o.count_kind='exact'),0) AS exact_records,COALESCE(SUM(o.count_kind='unknown'),0) AS unknown_records,
                COALESCE(SUM(o.count_kind='not_recorded'),0) AS unrecorded_records
            FROM observations o LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL WHERE \(observed.sql)
            """, observed.values).first!
        // Do not overflow SQLite SUM or silently round large individual counts.
        var subtotal: Int64 = 0; var overflow = false; var lastID = ""
        while true {
            let rows = try db.query("SELECT o.id,o.count_value FROM observations o WHERE \(observed.sql) AND o.count_kind='exact' AND o.id>? ORDER BY o.id LIMIT 1000", observed.values + [.text(lastID)])
            for item in rows { let sum = subtotal.addingReportingOverflow(try item.integer("count_value")); subtotal = sum.partialValue; overflow = overflow || sum.overflow }
            guard rows.count == 1000, let last = rows.last else { break }; lastID = try last.string("id")
        }
        let photoRow = try db.query("SELECT COUNT(*) AS n,COALESCE(SUM(p.is_featured),0) AS featured FROM photos p WHERE \(photo.sql)", photo.values).first!
        let photoSpecies = try db.query("""
            SELECT COUNT(DISTINCT pt.taxon_id) AS n FROM photos p JOIN photo_taxa pt ON pt.photo_id=p.id AND pt.deleted_at IS NULL AND pt.status='confirmed'
                JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL AND t.rank='species' WHERE \(photo.sql)
            """, photo.values).first!.integer("n")
        let undatedCount = try db.query("SELECT COUNT(*) AS n FROM photos p WHERE \(undated.sql) AND COALESCE(p.corrected_capture_local,p.capture_local) IS NULL", undated.values).first!.integer("n")
        var eventClauses = ["s.deleted_at IS NULL"]; var eventValues: [SQLiteValue] = []
        if let personID = filter.personID {
            eventClauses.append("(EXISTS(SELECT 1 FROM session_participants sp WHERE sp.session_id=s.id AND sp.person_id=? AND sp.deleted_at IS NULL) OR EXISTS(SELECT 1 FROM observations o CROSS JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL WHERE o.session_id=s.id AND o.deleted_at IS NULL AND oo.person_id=?))")
            eventValues += [.text(personID.uuidString), .text(personID.uuidString)]
        }
        if let year = filter.year { eventClauses.append("substr(s.activity_date,1,4)=?"); eventValues.append(.text(String(format: "%04d", year))) }
        let events = try db.query("SELECT COUNT(*) AS n FROM field_sessions s WHERE " + eventClauses.joined(separator: " AND "), eventValues).first!.integer("n")
        return try ArchiveStatistics(observationRecords: Int(row.integer("records")), observedSpecies: Int(row.integer("species")), photographedSpecies: Int(photoSpecies),
            personalPhotos: Int(photoRow.integer("n")), featuredPhotos: Int(photoRow.integer("featured")), undatedPersonalPhotos: Int(undatedCount),
            registeredEvents: Int(events), ungroupedObservationRecords: Int(row.integer("ungrouped")), checklistRecords: checklistCount(filter, database: db),
            unresolvedObservationRecords: Int(row.integer("unresolved")), exactCountRecords: Int(row.integer("exact_records")), knownCountSubtotal: overflow ? nil : subtotal,
            unknownCountRecords: Int(row.integer("unknown_records")), unrecordedCountRecords: Int(row.integer("unrecorded_records")))
    }
}
