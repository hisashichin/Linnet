import Foundation

enum TaxonomySyncSchema {
    static let versionEight = """
    CREATE TABLE taxonomy_documents (
        id TEXT PRIMARY KEY NOT NULL, provider TEXT NOT NULL, external_id TEXT NOT NULL,
        taxonomy_version TEXT NOT NULL, fetched_at TEXT NOT NULL, expires_at TEXT NOT NULL,
        source_url TEXT NOT NULL, license TEXT NOT NULL, sha256 TEXT NOT NULL CHECK(length(sha256)=64),
        record_json TEXT NOT NULL CHECK(json_valid(record_json)),
        UNIQUE(provider,external_id,taxonomy_version,sha256)
    );
    CREATE INDEX taxonomy_cache_lookup ON taxonomy_documents(provider,external_id,taxonomy_version,fetched_at);
    CREATE TABLE taxonomy_bindings (
        taxon_id TEXT NOT NULL REFERENCES taxa(id) ON DELETE RESTRICT,
        provider TEXT NOT NULL, external_id TEXT NOT NULL, taxonomy_version TEXT NOT NULL,
        concept_id TEXT, document_id TEXT NOT NULL REFERENCES taxonomy_documents(id) ON DELETE RESTRICT,
        evidence_json TEXT NOT NULL CHECK(json_valid(evidence_json)), created_at TEXT NOT NULL,
        PRIMARY KEY(provider,external_id,taxonomy_version)
    );
    CREATE INDEX taxonomy_bindings_taxon ON taxonomy_bindings(taxon_id);
    CREATE TABLE taxonomy_sync_events (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36), kind TEXT NOT NULL,
        created_at TEXT NOT NULL, payload_json TEXT NOT NULL CHECK(json_valid(payload_json))
    );
    CREATE TABLE taxonomy_reviews (
        id TEXT PRIMARY KEY NOT NULL, taxon_id TEXT REFERENCES taxa(id) ON DELETE RESTRICT,
        provider TEXT NOT NULL, external_id TEXT NOT NULL, kind TEXT NOT NULL, reason TEXT NOT NULL,
        document_id TEXT NOT NULL REFERENCES taxonomy_documents(id) ON DELETE RESTRICT,
        blocks_identity INTEGER NOT NULL CHECK(blocks_identity IN (0,1)), created_at TEXT NOT NULL,
        UNIQUE(taxon_id,document_id,kind)
    );
    CREATE TRIGGER taxonomy_documents_no_update BEFORE UPDATE ON taxonomy_documents
    BEGIN SELECT RAISE(ABORT,'Scientific snapshots are immutable'); END;
    CREATE TRIGGER taxonomy_documents_no_delete BEFORE DELETE ON taxonomy_documents
    BEGIN SELECT RAISE(ABORT,'Scientific snapshots retain source history'); END;
    CREATE TRIGGER taxonomy_bindings_no_update BEFORE UPDATE ON taxonomy_bindings
    BEGIN SELECT RAISE(ABORT,'External identities are immutable'); END;
    CREATE TRIGGER taxonomy_bindings_no_delete BEFORE DELETE ON taxonomy_bindings
    BEGIN SELECT RAISE(ABORT,'External identities retain history'); END;
    CREATE TRIGGER taxonomy_sync_events_no_update BEFORE UPDATE ON taxonomy_sync_events
    BEGIN SELECT RAISE(ABORT,'Scientific audit is immutable'); END;
    CREATE TRIGGER taxonomy_sync_events_no_delete BEFORE DELETE ON taxonomy_sync_events
    BEGIN SELECT RAISE(ABORT,'Scientific audit is immutable'); END;
    CREATE TRIGGER taxonomy_reviews_no_update BEFORE UPDATE ON taxonomy_reviews
    BEGIN SELECT RAISE(ABORT,'Concept review requires explicit future adjudication'); END;
    CREATE TRIGGER taxonomy_reviews_no_delete BEFORE DELETE ON taxonomy_reviews
    BEGIN SELECT RAISE(ABORT,'Concept review history cannot be bypassed'); END;
    """
}
