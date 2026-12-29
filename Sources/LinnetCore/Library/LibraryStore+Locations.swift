import Foundation

extension LibraryStore {
    public func locationMap(personID: UUID? = nil, search: String = "", limit: Int = 200, offset: Int = 0, includeOverview: Bool = true) throws -> LocationMapPage {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection(); let scope = ReviewQuery.observations(personID: personID)
        let prefix = """
        WITH entries AS (
            SELECT l.*,COUNT(*) AS observation_count,
                COUNT(DISTINCT CASE WHEN \(ReviewQuery.confirmedSpecies) THEN o.taxon_id END) AS species_count,
                MIN(o.observed_on) AS first_on,MAX(o.observed_on) AS last_on
            FROM locations l JOIN observations o ON o.location_id=l.id LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
            WHERE l.deleted_at IS NULL AND \(scope.sql) GROUP BY l.id
        )
        """
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let condition = term.isEmpty ? "1=1" : "instr(lower(e.name),lower(?))>0"
        let values = scope.values + (term.isEmpty ? [] : [.text(term)])
        return try db.readTransaction {
            let counts = try db.query(prefix + " SELECT COUNT(*) AS n,COALESCE(SUM(e.latitude IS NOT NULL AND e.longitude IS NOT NULL AND e.coordinate_precision!='withheld'),0) AS located FROM entries e WHERE \(condition)", values).first!
            let entries = try db.query(prefix + " SELECT e.* FROM entries e WHERE \(condition) ORDER BY e.last_on DESC,e.name,e.id LIMIT ? OFFSET ?", values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { row in
                try LocationMapEntry(location: ArchiveRepository.decode(LocationFields.self, row), observationCount: Int(row.integer("observation_count")),
                    confirmedSpeciesCount: Int(row.integer("species_count")), firstObservedOn: row.optionalString("first_on"), lastObservedOn: row.optionalString("last_on"))
            }
            let missing = try db.query("SELECT COUNT(*) AS n FROM observations o WHERE \(scope.sql) AND NOT EXISTS(SELECT 1 FROM locations l WHERE l.id=o.location_id AND l.deleted_at IS NULL)", scope.values).first!.integer("n")
            let overview = try includeOverview ? mapOverview(db, scope: scope, term: term) : nil
            return try LocationMapPage(entries: entries, total: Int(counts.integer("n")), locatedCount: Int(counts.integer("located")), observationsWithoutLocation: Int(missing), overview: overview)
        }
    }

    /// A marker can belong to a list page that has not been loaded yet.
    public func locationMapEntry(id: UUID, personID: UUID? = nil) throws -> LocationMapEntry? {
        let db = try connection(); let scope = ReviewQuery.observations(personID: personID)
        guard let row = try db.query("""
            SELECT l.*,COUNT(*) AS observation_count,
                COUNT(DISTINCT CASE WHEN \(ReviewQuery.confirmedSpecies) THEN o.taxon_id END) AS species_count,
                MIN(o.observed_on) AS first_on,MAX(o.observed_on) AS last_on
            FROM locations l JOIN observations o ON o.location_id=l.id LEFT JOIN taxa t ON t.id=o.taxon_id AND t.deleted_at IS NULL
            WHERE l.id=? AND l.deleted_at IS NULL AND \(scope.sql) GROUP BY l.id
            """, [.text(id.uuidString)] + scope.values).first else { return nil }
        return try LocationMapEntry(location: ArchiveRepository.decode(LocationFields.self, row), observationCount: Int(row.integer("observation_count")),
            confirmedSpeciesCount: Int(row.integer("species_count")), firstObservedOn: row.optionalString("first_on"), lastObservedOn: row.optionalString("last_on"))
    }

    private func mapOverview(_ db: SQLiteConnection, scope: ReviewQuery.Scope, term: String) throws -> LocationMapOverview {
        let condition = term.isEmpty ? "1=1" : "l.deleted_at IS NULL AND instr(lower(l.name),lower(?))>0"
        let values = scope.values + (term.isEmpty ? [] : [.text(term)])
        let points = try db.query("""
            SELECT l.id,l.name,l.latitude,l.longitude,l.coordinate_precision,COUNT(*) AS n
            FROM observations o JOIN locations l ON l.id=o.location_id
            WHERE \(scope.sql) AND \(condition) AND l.deleted_at IS NULL
                AND l.latitude IS NOT NULL AND l.longitude IS NOT NULL AND l.coordinate_precision!='withheld'
            GROUP BY l.id ORDER BY l.id
            """, values).map { row in
                try LocationMapPoint(id: row.uuid("id"), name: row.string("name"), latitude: row.optionalDouble("latitude")!,
                    longitude: row.optionalDouble("longitude")!, precision: row.enumValue("coordinate_precision", as: CoordinatePrecision.self),
                    observationCount: Int(row.integer("n")))
            }
        let coverage = try ReviewQuery.regionCoverage(scope, database: db, locationCondition: condition, extraValues: term.isEmpty ? [] : [.text(term)])
        return LocationMapOverview(points: points, regions: coverage.0, unassignedObservationCount: coverage.1)
    }
}
