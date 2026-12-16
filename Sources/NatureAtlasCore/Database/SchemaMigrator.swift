import Foundation

enum SchemaMigrator {
    static let currentVersion = 12

    static func migrate(_ database: SQLiteConnection, through targetVersion: Int = currentVersion) throws {
        let stored = try database.query("PRAGMA user_version").first?.integer("user_version") ?? 0
        guard stored >= 0, stored <= targetVersion, targetVersion <= currentVersion, targetVersion > 0 else {
            throw LibraryError.unsupportedSchemaVersion(Int(stored))
        }
        if stored > 0 {
            let versions = try database.query("SELECT version FROM schema_migrations ORDER BY version")
            guard try versions.map({ try $0.integer("version") }) == Array(1...stored) else {
                throw LibraryError.inconsistentMigrationHistory
            }
        }
        guard stored < targetVersion else { return }
        // Re-read under the write lock: two app processes may open the same local library.
        try database.transaction {
            let lockedVersion = try database.query("PRAGMA user_version").first!.integer("user_version")
            guard lockedVersion >= 0, lockedVersion <= targetVersion else { throw LibraryError.unsupportedSchemaVersion(Int(lockedVersion)) }
            if lockedVersion > 0 {
                let versions = try database.query("SELECT version FROM schema_migrations ORDER BY version")
                guard try versions.map({ try $0.integer("version") }) == Array(1...lockedVersion) else {
                    throw LibraryError.inconsistentMigrationHistory
                }
            }
            guard lockedVersion < targetVersion else { return }
            for version in (Int(lockedVersion) + 1)...targetVersion {
                switch version {
                case 1: try database.executeScript(versionOne)
                case 2: try database.executeScript(CoreSchema.versionTwo)
                case 3: try database.executeScript(PhotoImportSchema.versionThree)
                case 4: try database.executeScript(ObservationImportSchema.versionFour)
                case 5: try database.executeScript(PhotoEditingSchema.versionFive)
                case 6: try database.executeScript(ArchiveReviewSchema.versionSix)
                case 7: try database.executeScript(LifeDexSchema.versionSeven)
                case 8: try database.executeScript(TaxonomySyncSchema.versionEight)
                case 9: try database.executeScript(OriginalsSchema.versionNine)
                case 10: try database.executeScript(NonBirdSchema.versionTen)
                case 11: try database.executeScript(ReidentificationSchema.versionEleven)
                case 12: try database.executeScript(PhotoFolderSchema.versionTwelve)
                default: throw LibraryError.unsupportedSchemaVersion(version)
                }
                try database.execute("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)", [
                    .integer(Int64(version)), .text(RecordTimestamp.encode(Date()))
                ])
                try database.execute("PRAGMA user_version = \(version)")
            }
        }
    }

    private static let versionOne = """
    CREATE TABLE schema_migrations (
        version INTEGER PRIMARY KEY CHECK (version > 0),
        applied_at TEXT NOT NULL
    );
    CREATE TABLE library_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    CREATE TABLE persons (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        display_name TEXT NOT NULL CHECK (length(trim(display_name)) > 0),
        photographer_code TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(trim(photographer_code)) > 0),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT
    );
    CREATE TABLE camera_devices (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        display_name TEXT NOT NULL CHECK (length(trim(display_name)) > 0),
        manufacturer TEXT NOT NULL,
        model TEXT NOT NULL,
        code TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(trim(code)) > 0),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT
    );
    CREATE TABLE camera_aliases (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        camera_device_id TEXT NOT NULL REFERENCES camera_devices(id) ON DELETE RESTRICT,
        raw_make TEXT NOT NULL,
        raw_model TEXT NOT NULL,
        normalized_make TEXT NOT NULL,
        normalized_model TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT,
        UNIQUE (normalized_make, normalized_model)
    );
    CREATE INDEX camera_aliases_device_idx ON camera_aliases(camera_device_id);
    """
}
