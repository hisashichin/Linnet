enum PhotoImportSchema {
    static let versionThree = """
    CREATE TABLE photo_import_batches (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        status TEXT NOT NULL CHECK (status IN ('running','completed','cancelled','interrupted','needs_review','recovered')),
        naming_template TEXT NOT NULL,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT
    );
    CREATE TABLE photo_import_items (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        batch_id TEXT NOT NULL REFERENCES photo_import_batches(id) ON DELETE RESTRICT,
        reserved_photo_id TEXT NOT NULL CHECK (length(reserved_photo_id) = 36),
        photo_id TEXT REFERENCES photos(id) ON DELETE RESTRICT,
        original_filename TEXT NOT NULL, source_path TEXT NOT NULL,
        expected_sha256 TEXT NOT NULL CHECK (length(expected_sha256) = 64),
        staging_path TEXT NOT NULL UNIQUE, relative_path TEXT,
        fields_json TEXT,
        status TEXT NOT NULL CHECK (status IN ('planned','copying','staged','published','ready','duplicate','failed','cancelled','needs_review')),
        error_message TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT
    );
    CREATE INDEX photo_import_items_batch_idx ON photo_import_items(batch_id, created_at, id);
    CREATE INDEX photo_import_batches_status_idx ON photo_import_batches(status);
    """
}
