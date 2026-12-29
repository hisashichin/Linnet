import Foundation

extension ReviewQuery {
    static let validObservation = "(o.count_kind!='exact' OR o.count_value>0)"
    static let checklistIdentity = "CASE WHEN c.source='ebird' THEN 'ebird:'||c.submission_id ELSE 'checklist:'||c.id END"

    static func groupCoverage(_ filter: StatisticsFilter, database db: SQLiteConnection) throws -> ([ObservationGroupCount], Int) {
        let scope = observations(personID: filter.personID, year: filter.year)
        let key = "lower(replace(replace(replace(replace(j.key,' ',''),'_',''),'/',''),'-',''))"
        let rows = try db.query("""
            SELECT o.source,
                CASE WHEN o.identification_status='confirmed' THEN t.class_name END AS class_name,
                CASE WHEN o.identification_status='confirmed' THEN t.phylum END AS phylum,
                CASE WHEN o.identification_status='confirmed' THEN t.kingdom END AS kingdom,
                (SELECT j.value FROM json_each(o.raw_payload) j WHERE j.type='text' AND \(key)='iconictaxonname' LIMIT 1) AS iconic,
                COUNT(*) AS n
            FROM observations o LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
            WHERE \(scope.sql) AND \(validObservation) GROUP BY o.source,2,3,4,5
            """, scope.values)
        var counts: [ObservationGroup: Int] = [:]; var unknown = 0
        for row in rows {
            let group = try ObservationGroup.resolve(className: row.optionalString("class_name"), phylum: row.optionalString("phylum"),
                kingdom: row.optionalString("kingdom"), source: row.enumValue("source", as: DataSource.self), iconicName: row.optionalString("iconic"))
            let n = try Int(row.integer("n"))
            if let group { counts[group, default: 0] += n } else { unknown += n }
        }
        return (ObservationGroup.allCases.compactMap { group in counts[group].map { ObservationGroupCount(group: group, recordCount: $0) } }, unknown)
    }

    static func regionCoverage(_ scope: Scope, database db: SQLiteConnection, locationCondition: String = "1=1", extraValues: [SQLiteValue] = []) throws -> ([LocationRegionCoverage], Int) {
        let key = "lower(replace(replace(replace(replace(j.key,' ',''),'_',''),'/',''),'-',''))"
        let rows = try db.query("""
            WITH hints AS (
                SELECT o.source,
                    (SELECT j.value FROM json_each(o.raw_payload) j WHERE j.type='text'
                        AND \(key) IN ('countrycode','placecountrycode') ORDER BY j.key LIMIT 1) AS country,
                    CASE WHEN o.source='ebird' THEN
                        (SELECT j.value FROM json_each(o.raw_payload) j WHERE j.type='text'
                            AND \(key)='stateprovince' ORDER BY j.key LIMIT 1) END AS subdivision
                FROM observations o LEFT JOIN locations l ON l.id=o.location_id
                WHERE \(scope.sql) AND \(locationCondition) AND \(validObservation)
            ) SELECT source,country,subdivision,COUNT(*) AS n FROM hints GROUP BY source,country,subdivision
            """, scope.values + extraValues)
        var counts: [String: Int] = [:]; var unknown = 0
        for row in rows {
            let country = try row.optionalString("country")
            let code = try MapRegionCode.normalize(country ?? row.optionalString("subdivision"), source: row.enumValue("source", as: DataSource.self), isSubdivision: country == nil)
            let n = try Int(row.integer("n"))
            if let code { counts[code, default: 0] += n } else { unknown += n }
        }
        return (counts.map { LocationRegionCoverage(code: $0.key, observationCount: $0.value) }.sorted { $0.code < $1.code }, unknown)
    }

    static func checklistCount(_ filter: StatisticsFilter, database db: SQLiteConnection) throws -> Int {
        var clauses = ["c.deleted_at IS NULL"]; var values: [SQLiteValue] = []
        if let person = filter.personID {
            clauses.append("""
                (EXISTS(SELECT 1 FROM observations o CROSS JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL
                    WHERE o.checklist_id=c.id AND o.deleted_at IS NULL AND oo.person_id=?)
                OR (a.person_id=? AND NOT EXISTS(SELECT 1 FROM observations o WHERE o.checklist_id=c.id AND o.deleted_at IS NULL)))
                """)
            values += [.text(person.uuidString), .text(person.uuidString)]
        }
        if let year = filter.year { clauses.append("substr(c.observed_on,1,4)=?"); values.append(.text(String(format: "%04d", year))) }
        return try Int(db.query("SELECT COUNT(DISTINCT \(checklistIdentity)) AS n FROM checklists c JOIN source_accounts a ON a.id=c.source_account_id WHERE " + clauses.joined(separator: " AND "), values).first!.integer("n"))
    }
}

extension LibraryStore {
    public func overviewPhotos(personID: UUID? = nil, limit: Int = 5) throws -> [Photo] {
        let scope = ReviewQuery.personalPhotos(personID: personID)
        return try connection().query("""
            SELECT p.* FROM photos p WHERE \(scope.sql)
            ORDER BY CASE WHEN p.is_featured=1 THEN 0
                WHEN p.is_personal_representative=1 OR EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL AND pt.status='confirmed' AND pt.is_representative=1) THEN 1
                ELSE 2 END,
                CASE WHEN p.pixel_width>=p.pixel_height THEN 0 ELSE 1 END,
                COALESCE(p.corrected_capture_local,p.capture_local,p.created_at) DESC,p.created_at DESC,p.id LIMIT \(min(50, max(1, limit)))
            """, scope.values).map { try ArchiveRepository.decode(PhotoFields.self, $0) }
    }

    public func countedSpecies(_ filter: StatisticsFilter, photographed: Bool, limit: Int = 200, offset: Int = 0) throws -> [Taxon] {
        try ReviewQuery.validate(filter)
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let scope = photographed ? ReviewQuery.personalPhotos(personID: filter.personID, year: filter.year) : ReviewQuery.observations(personID: filter.personID, year: filter.year)
        let query = photographed
            ? "FROM photos p JOIN photo_taxa pt ON pt.photo_id=p.id AND pt.deleted_at IS NULL AND pt.status='confirmed' JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL AND t.rank='species' WHERE \(scope.sql)"
            : "FROM observations o JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL WHERE \(scope.sql) AND \(ReviewQuery.confirmedSpecies)"
        return try connection().query("SELECT DISTINCT t.* \(query) ORDER BY lower(t.scientific_name),t.id LIMIT ? OFFSET ?", scope.values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { try ArchiveRepository.decode(TaxonFields.self, $0) }
    }

    public func equivalentChecklistIDs(_ id: UUID) throws -> Set<UUID> {
        let db = try connection()
        return try Set(db.query("""
            SELECT c.id FROM checklists c JOIN checklists target ON target.id=?
            WHERE c.deleted_at IS NULL AND target.deleted_at IS NULL AND
                (c.id=target.id OR (c.source='ebird' AND target.source='ebird' AND c.submission_id=target.submission_id))
            """, [.text(id.uuidString)]).map { try $0.uuid("id") })
    }

    public func overviewActivities(personID: UUID? = nil, limit: Int = 5) throws -> [OverviewActivity] {
        guard (1...200).contains(limit) else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection(); let scope = ReviewQuery.observations(personID: personID)
        let prefix = """
            WITH scoped AS (
                SELECT o.*,COALESCE(c.observed_on,s.activity_date,o.observed_on) AS activity_date,
                    CASE WHEN c.id IS NOT NULL THEN c.observed_time
                        WHEN s.id IS NOT NULL THEN s.start_time ELSE o.observed_time END AS activity_time,
                    CASE WHEN c.id IS NOT NULL THEN \(ReviewQuery.checklistIdentity)
                    WHEN s.id IS NOT NULL THEN 'session:'||s.id
                    ELSE 'observation:'||o.id END AS activity_key
                FROM observations o LEFT JOIN checklists c ON c.id=o.checklist_id AND c.deleted_at IS NULL
                LEFT JOIN field_sessions s ON s.id=o.session_id AND s.deleted_at IS NULL
                WHERE \(scope.sql) AND \(ReviewQuery.validObservation)
            )
            """
        return try db.readTransaction {
            let rows = try db.query(prefix + """
                SELECT o.activity_key,MAX(o.activity_date) AS date,MAX(o.activity_time) AS time,MIN(o.id) AS observation_id,
                    MIN(o.checklist_id) AS checklist_id,MIN(o.session_id) AS session_id,COUNT(*) AS n,
                    COUNT(DISTINCT CASE WHEN \(ReviewQuery.confirmedSpecies) THEN t.id END) AS species,
                    SUM(o.identification_status!='confirmed' OR t.id IS NULL OR t.rank!='species') AS unresolved
                FROM scoped o LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
                GROUP BY o.activity_key ORDER BY date DESC,time DESC,o.activity_key LIMIT ?
                """, scope.values + [.integer(Int64(limit))])
            return try rows.map { row in
                let key = try row.string("activity_key"); let values = scope.values + [.text(key)]
                let places = try db.query(prefix + " SELECT DISTINCT l.name FROM scoped o JOIN locations l ON l.id=o.location_id AND l.deleted_at IS NULL WHERE o.activity_key=? ORDER BY l.name LIMIT 3", values).map { try $0.string("name") }
                let people = try db.query(prefix + " SELECT DISTINCT p.display_name FROM scoped o JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL JOIN persons p ON p.id=oo.person_id AND p.deleted_at IS NULL WHERE o.activity_key=? ORDER BY p.display_name", values).map { try $0.string("display_name") }
                let names = try db.query(prefix + " SELECT DISTINCT COALESCE(NULLIF(o.original_common_name,''),o.original_scientific_name,'\(L("未鉴定"))') AS name FROM scoped o WHERE o.activity_key=? ORDER BY name LIMIT 3", values).map { try $0.string("name") }
                return try OverviewActivity(id: key, date: row.string("date"), observedTime: row.optionalString("time"), checklistID: key.hasPrefix("ebird:") || key.hasPrefix("checklist:") ? row.optionalUUID("checklist_id") : nil,
                    sessionID: key.hasPrefix("session:") ? row.optionalUUID("session_id") : nil, observationID: row.uuid("observation_id"),
                    recordCount: Int(row.integer("n")), speciesCount: Int(row.integer("species")), unresolvedCount: Int(row.integer("unresolved")),
                    locationNames: places, observerNames: people, representativeNames: names)
            }
        }
    }
}
