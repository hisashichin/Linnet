enum ObservationImportSchema {
    static let versionFour = """
    CREATE TABLE observation_import_batches (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36),
        source_account_id TEXT NOT NULL REFERENCES source_accounts(id) ON DELETE RESTRICT,
        filename TEXT NOT NULL, sha256 TEXT NOT NULL CHECK(length(sha256)=64), format TEXT NOT NULL,
        observer_ids_json TEXT NOT NULL CHECK(json_valid(observer_ids_json)), policy TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('running','completed','failed','cancelled')),
        inserted_count INTEGER NOT NULL DEFAULT 0, updated_count INTEGER NOT NULL DEFAULT 0,
        duplicate_count INTEGER NOT NULL DEFAULT 0, conflict_count INTEGER NOT NULL DEFAULT 0,
        message TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0), origin_device_id TEXT NOT NULL, deleted_at TEXT
    );
    CREATE TABLE observation_import_items (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36),
        batch_id TEXT NOT NULL REFERENCES observation_import_batches(id) ON DELETE RESTRICT,
        source_line INTEGER NOT NULL CHECK(source_line>0), source_record_id TEXT, source_item_key TEXT,
        observation_id TEXT REFERENCES observations(id) ON DELETE RESTRICT,
        status TEXT NOT NULL CHECK(status IN ('inserted','updated','duplicate','kept','conflict','failed','cancelled')),
        raw_payload TEXT NOT NULL CHECK(json_valid(raw_payload)), before_fields_json TEXT CHECK(before_fields_json IS NULL OR json_valid(before_fields_json)), message TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
        origin_device_id TEXT NOT NULL, deleted_at TEXT,
        UNIQUE(batch_id,source_line)
    );
    CREATE INDEX observation_import_items_batch_idx ON observation_import_items(batch_id,source_line);
    CREATE INDEX observation_import_items_record_idx ON observation_import_items(observation_id);
    CREATE INDEX observation_import_batches_account_idx ON observation_import_batches(source_account_id,created_at);
    CREATE INDEX pending_name_mapping_idx ON taxon_source_mappings(source,original_scientific_name,taxonomy_version) WHERE deleted_at IS NULL;
    """
}
