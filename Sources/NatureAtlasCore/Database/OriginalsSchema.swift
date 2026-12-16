import Foundation

/// Additive V9: what a person decided about originals that stay outside the library. No existing table is touched.
enum OriginalsSchema {
    static let versionNine = """
    CREATE TABLE originals (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT,
        person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
        stem TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(stem)) > 0),
        captured_local TEXT NOT NULL CHECK (length(captured_local) = 19),
        subsecond TEXT NOT NULL DEFAULT '',
        camera TEXT NOT NULL DEFAULT '', last_path TEXT NOT NULL DEFAULT '',
        file_size INTEGER NOT NULL DEFAULT 0 CHECK (file_size >= 0),
        UNIQUE(person_id, stem, captured_local, subsecond)
    );
    CREATE INDEX originals_day_idx ON originals(person_id, captured_local);
    CREATE TABLE original_identifications (
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT,
        original_id TEXT NOT NULL REFERENCES originals(id) ON DELETE RESTRICT,
        kind TEXT NOT NULL CHECK (kind IN ('species','not_bird')),
        taxon_id TEXT REFERENCES taxa(id) ON DELETE RESTRICT,
        batch_id TEXT NOT NULL CHECK (length(batch_id) = 36),
        superseded_by TEXT,
        suggested_code TEXT, suggested_score REAL, model TEXT NOT NULL DEFAULT '',
        CHECK ((kind = 'species') = (taxon_id IS NOT NULL)),
        CHECK (superseded_by IS NULL OR deleted_at IS NOT NULL)
    );
    CREATE UNIQUE INDEX original_identification_active_idx ON original_identifications(original_id, COALESCE(taxon_id, '')) WHERE deleted_at IS NULL;
    CREATE INDEX original_identification_taxon_idx ON original_identifications(taxon_id) WHERE deleted_at IS NULL;
    CREATE INDEX original_identification_batch_idx ON original_identifications(batch_id);
    """
}
