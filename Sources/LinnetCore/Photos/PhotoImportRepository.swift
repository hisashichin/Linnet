import Foundation

enum PhotoImportRepository {
    static func updateItem(_ id: UUID, status: String, message: String? = nil, photoID: UUID? = nil, in database: SQLiteConnection) throws {
        try database.execute("UPDATE photo_import_items SET status = ?, error_message = ?, photo_id = COALESCE(?,photo_id), updated_at = ?, revision = revision + 1 WHERE id = ?",
            [.text(status), .optional(message), .optional(photoID), .text(RecordTimestamp.encode(Date())), .text(id.uuidString)])
    }

    static func finishBatch(_ id: UUID, cancelled: Bool = false, recovered: Bool = false, in database: SQLiteConnection) throws {
        let remaining = try database.query("SELECT COUNT(*) AS count FROM photo_import_items WHERE batch_id = ? AND status IN ('planned','copying','staged','published','needs_review')", [.text(id.uuidString)]).first!.integer("count")
        let status = remaining > 0 ? "needs_review" : (cancelled ? "cancelled" : (recovered ? "recovered" : "completed"))
        try database.execute("UPDATE photo_import_batches SET status = ?, updated_at = ?, revision = revision + 1 WHERE id = ?",
            [.text(status), .text(RecordTimestamp.encode(Date())), .text(id.uuidString)])
    }

    /// With a member, each import counts only that member's photos (and photos whose photographer is not known), and
    /// imports with none of them are left out.
    static func batches(_ database: SQLiteConnection, personID: UUID? = nil) throws -> [PhotoImportBatch] {
        let person: SQLiteValue = personID.map { .text($0.uuidString) } ?? .null
        return try database.query("""
            SELECT b.id,b.status,b.created_at,COUNT(i.id) AS item_count,
                COALESCE(SUM(i.status='ready'),0) AS ready_count,COALESCE(SUM(i.status='duplicate'),0) AS duplicate_count,
                COALESCE(SUM(i.status IN ('failed','needs_review')),0) AS failed_count,COALESCE(SUM(i.status='cancelled'),0) AS cancelled_count
            FROM photo_import_batches b LEFT JOIN photo_import_items i ON i.batch_id=b.id
                AND (?1 IS NULL OR json_extract(i.fields_json,'$.photographerPersonID') IS NULL OR json_extract(i.fields_json,'$.photographerPersonID')=?1)
            WHERE b.deleted_at IS NULL GROUP BY b.id HAVING ?1 IS NULL OR COUNT(i.id)>0 ORDER BY b.created_at DESC,b.id DESC LIMIT 100
            """, [person]).map { row in
                try PhotoImportBatch(id: row.uuid("id"), status: row.string("status"), createdAt: row.string("created_at"),
                    itemCount: Int(row.integer("item_count")), readyCount: Int(row.integer("ready_count")),
                    duplicateCount: Int(row.integer("duplicate_count")), failedCount: Int(row.integer("failed_count")), cancelledCount: Int(row.integer("cancelled_count")))
            }
    }

    /// With a member, only that member's photos (and photos whose photographer is not known), as the import list counts them.
    static func items(_ batchID: UUID, personID: UUID? = nil, in database: SQLiteConnection) throws -> [PhotoImportItem] {
        try database.query("""
            SELECT i.*, COALESCE(i.photo_id, (SELECT p.id FROM photos p WHERE p.sha256 = i.expected_sha256 AND p.deleted_at IS NULL LIMIT 1)) AS shown_photo_id
            FROM photo_import_items i WHERE i.batch_id = ?1
                AND (?2 IS NULL OR json_extract(i.fields_json,'$.photographerPersonID') IS NULL OR json_extract(i.fields_json,'$.photographerPersonID')=?2)
            ORDER BY i.created_at,i.id
            """, [.text(batchID.uuidString), personID.map { .text($0.uuidString) } ?? .null]).map { row in
            var item = try PhotoImportItem(id: row.uuid("id"), originalFilename: row.string("original_filename"), relativePath: row.optionalString("relative_path"),
                status: row.string("status"), message: row.optionalString("error_message"))
            item.photoID = try row.optionalString("shown_photo_id").flatMap(UUID.init(uuidString:))
            return item
        }
    }

    static func exportLog(_ batchID: UUID, database: SQLiteConnection, files: ManagedPhotoFiles) throws {
        let rows = try database.query("SELECT * FROM photo_import_items WHERE batch_id = ? ORDER BY created_at,id", [.text(batchID.uuidString)])
        let items = try rows.map { row in
            try ["id": row.string("id"), "originalFilename": row.string("original_filename"), "sourcePath": row.string("source_path"),
                 "sha256": row.string("expected_sha256"), "status": row.string("status"), "relativePath": row.optionalString("relative_path") ?? "",
                 "message": row.optionalString("error_message") ?? ""]
        }
        let data = try JSONSerialization.data(withJSONObject: ["batchID": batchID.uuidString, "items": items], options: [.prettyPrinted, .sortedKeys])
        try files.writeNew(data, relative: "ImportLogs/\(batchID.uuidString)-\(UUID().uuidString).json")
    }
}
