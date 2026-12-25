import Foundation

/// Additive V11: when eBird changes a sighting's species, the new species may take the number the old one was given
/// for that same sighting. Each such correction is written here once and never changed.
enum ReidentificationSchema {
    static let versionEleven = """
    CREATE TABLE lifedex_reidentifications (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36), person_id TEXT NOT NULL, entry_id TEXT NOT NULL,
        permanent_number INTEGER NOT NULL, from_taxon_id TEXT NOT NULL, to_taxon_id TEXT NOT NULL,
        released_number INTEGER NOT NULL, reason TEXT NOT NULL CHECK(length(trim(reason))>0),
        payload_json TEXT NOT NULL CHECK(json_valid(payload_json)), recorded_at TEXT NOT NULL
    );
    CREATE TRIGGER lifedex_reidentifications_no_update BEFORE UPDATE ON lifedex_reidentifications
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    CREATE TRIGGER lifedex_reidentifications_no_delete BEFORE DELETE ON lifedex_reidentifications
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    """
}
