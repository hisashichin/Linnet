import Foundation

enum ConfigurationRepository {
    static func seedIfNeeded(_ database: SQLiteConnection, manifest: LibraryManifest) throws {
        try database.transaction {
            if let row = try database.query("SELECT value FROM library_metadata WHERE key = 'library_id'").first {
                guard try row.string("value") == manifest.libraryID.uuidString else { throw LibraryError.libraryIdentityMismatch }
            } else {
                try database.execute("INSERT INTO library_metadata (key, value) VALUES ('library_id', ?)", [.text(manifest.libraryID.uuidString)])
            }
            // A new library starts empty: its members are named in the setup assistant and cameras are recognised from
            // photos. The mark is still written, so that an earlier version of the app, which gave every new library two
            // members and four cameras, adds nothing to it.
            guard try database.query("SELECT value FROM library_metadata WHERE key = 'defaults_seeded'").isEmpty else { return }
            try database.execute("INSERT INTO library_metadata (key, value) VALUES ('defaults_seeded', '1')")
        }
    }

    static func people(_ database: SQLiteConnection) throws -> [Person] {
        try database.query("SELECT * FROM persons WHERE deleted_at IS NULL ORDER BY display_name COLLATE NOCASE, id").map {
            try Person(id: $0.uuid("id"), displayName: $0.string("display_name"),
                       photographerCode: $0.string("photographer_code"), isActive: $0.integer("is_active") == 1,
                       metadata: $0.metadata())
        }
    }

    static func cameras(_ database: SQLiteConnection) throws -> [CameraDevice] {
        try database.query("SELECT * FROM camera_devices WHERE deleted_at IS NULL ORDER BY rowid").map {
            try CameraDevice(id: $0.uuid("id"), displayName: $0.string("display_name"),
                             manufacturer: $0.string("manufacturer"), model: $0.string("model"),
                             code: $0.string("code"), isActive: $0.integer("is_active") == 1, metadata: $0.metadata())
        }
    }

    static func aliases(_ database: SQLiteConnection) throws -> [CameraAlias] {
        try database.query("SELECT * FROM camera_aliases WHERE deleted_at IS NULL ORDER BY rowid").map {
            try CameraAlias(id: $0.uuid("id"), cameraDeviceID: $0.uuid("camera_device_id"),
                            rawMake: $0.string("raw_make"), rawModel: $0.string("raw_model"),
                            normalizedMake: $0.string("normalized_make"), normalizedModel: $0.string("normalized_model"),
                            metadata: $0.metadata())
        }
    }
}
