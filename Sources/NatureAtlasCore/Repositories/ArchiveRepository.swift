import Foundation

/// Only source-controlled field mappings conform; SQL structure is never user input.
protocol DatabaseFields: Codable, Equatable, Sendable {
    static var table: String { get }
    var databaseValues: [String: SQLiteValue] { get }
    func validate() throws
    init(row: SQLiteRow) throws
}

enum ArchiveRepository {
    static func insert<F: DatabaseFields>(_ fields: F, into database: SQLiteConnection, origin: UUID, id: UUID = UUID()) throws -> ArchiveRecord<F> {
        try fields.validate()
        return try DataValidation.translateConstraints {
            let timestamp = RecordTimestamp.encode(Date())
            var values = fields.databaseValues
            values["id"] = .text(id.uuidString)
            values["created_at"] = .text(timestamp)
            values["updated_at"] = .text(timestamp)
            values["origin_device_id"] = .text(origin.uuidString)
            let keys = values.keys.sorted()
            let placeholders = keys.map { _ in "?" }.joined(separator: ",")
            try database.execute("INSERT INTO \(F.table) (\(keys.joined(separator: ","))) VALUES (\(placeholders))", keys.map { values[$0]! })
            return try record(F.self, id: id, in: database)
        }
    }

    static func record<F: DatabaseFields>(_ type: F.Type, id: UUID, in database: SQLiteConnection) throws -> ArchiveRecord<F> {
        guard let row = try database.query("SELECT * FROM \(F.table) WHERE id = ? AND deleted_at IS NULL", [.text(id.uuidString)]).first else {
            throw AtlasDataError.recordNotFound
        }
        return try decode(type, row)
    }

    static func list<F: DatabaseFields>(_ type: F.Type, in database: SQLiteConnection, limit: Int = 500, offset: Int = 0) throws -> [ArchiveRecord<F>] {
        guard (1...10_000).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        return try database.query("SELECT * FROM \(F.table) WHERE deleted_at IS NULL ORDER BY created_at,id LIMIT ? OFFSET ?", [.integer(Int64(limit)), .integer(Int64(offset))]).map { try decode(type, $0) }
    }

    static func decode<F: DatabaseFields>(_ type: F.Type, _ row: SQLiteRow) throws -> ArchiveRecord<F> {
        try ArchiveRecord(id: row.uuid("id"), fields: F(row: row), metadata: row.metadata())
    }

    static func inventory(_ database: SQLiteConnection) throws -> ArchiveInventory {
        func count(_ table: String) throws -> Int {
            Int(try database.query("SELECT COUNT(*) AS count FROM \(table) WHERE deleted_at IS NULL").first!.integer("count"))
        }
        return try ArchiveInventory(sourceAccounts: count("source_accounts"), taxa: count("taxa"), locations: count("locations"),
                                    fieldSessions: count("field_sessions"), checklists: count("checklists"), observations: count("observations"), photoRecords: count("photos"))
    }

    static func observationSummary(_ database: SQLiteConnection, personID: UUID?) throws -> ObservationSummary {
        var sql = """
            SELECT COUNT(*) AS record_count,
                COUNT(DISTINCT CASE WHEN o.identification_status = 'confirmed' AND t.rank = 'species'
                    AND (o.count_kind != 'exact' OR o.count_value > 0) THEN o.taxon_id END) AS species_count,
                COALESCE(SUM(CASE WHEN o.count_kind = 'exact' THEN o.count_value ELSE 0 END),0) AS known_subtotal,
                COALESCE(SUM(o.count_kind = 'unknown'),0) AS unknown_records,
                COALESCE(SUM(o.count_kind = 'not_recorded'),0) AS unrecorded_records
            FROM observations o LEFT JOIN taxa t ON t.id = o.taxon_id AND t.deleted_at IS NULL WHERE o.deleted_at IS NULL
            """
        var bindings: [SQLiteValue] = []
        if let personID {
            sql += " AND EXISTS (SELECT 1 FROM observation_observers oo WHERE oo.observation_id = o.id AND oo.person_id = ? AND oo.deleted_at IS NULL)"
            bindings.append(.text(personID.uuidString))
        }
        let row = try database.query(sql, bindings).first!
        return try ObservationSummary(recordCount: Int(row.integer("record_count")), observedSpeciesCount: Int(row.integer("species_count")),
                                      knownCountSubtotal: row.integer("known_subtotal"), unknownCountRecords: Int(row.integer("unknown_records")),
                                      unrecordedCountRecords: Int(row.integer("unrecorded_records")))
    }
}
