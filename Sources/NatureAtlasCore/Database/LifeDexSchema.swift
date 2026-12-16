import Foundation

/// Additive, empty-on-migration ledger. Opening a library never initializes a person's LifeDex.
enum LifeDexSchema {
    static let identityGuard = """
    CREATE TRIGGER lifedex_identity_immutable BEFORE UPDATE ON lifedex_entries
    WHEN NEW.id!=OLD.id OR NEW.person_id!=OLD.person_id OR NEW.taxon_id!=OLD.taxon_id
        OR NEW.permanent_number!=OLD.permanent_number OR NEW.awarded_run_id!=OLD.awarded_run_id
        OR NEW.award_json!=OLD.award_json OR NEW.created_at!=OLD.created_at
    BEGIN SELECT RAISE(ABORT,'LifeDex permanent identity is immutable'); END;
    """
    /// The guards a re-identification lifts for its one transaction and puts back at once (see
    /// `LibraryStore.applyLifeDexReidentification`): entries keep their number, species and award; none is deleted.
    static let guards = """
    \(identityGuard)
    CREATE TRIGGER lifedex_entries_no_delete BEFORE DELETE ON lifedex_entries
    BEGIN SELECT RAISE(ABORT,'LifeDex numbers cannot be deleted or reused'); END;
    """
    /// The sequence never runs backwards; a re-identification gives back only the newest number.
    static let rewindGuard = """
    CREATE TRIGGER lifedex_profiles_no_rewind BEFORE UPDATE ON lifedex_profiles
    WHEN NEW.person_id!=OLD.person_id OR NEW.next_number<OLD.next_number
        OR NEW.initialized_at!=OLD.initialized_at OR NEW.policy_version!=OLD.policy_version
    BEGIN SELECT RAISE(ABORT,'LifeDex sequence cannot be rewound'); END;
    """
    static let versionSeven = """
    CREATE TABLE lifedex_profiles (
        person_id TEXT PRIMARY KEY NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
        next_number INTEGER NOT NULL DEFAULT 1 CHECK(typeof(next_number)='integer' AND next_number>0),
        initialized_at TEXT NOT NULL, policy_version TEXT NOT NULL
    );
    CREATE TABLE lifedex_runs (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36), library_id TEXT NOT NULL, input_fingerprint TEXT NOT NULL,
        policy_version TEXT NOT NULL, plan_json TEXT NOT NULL CHECK(json_valid(plan_json)),
        receipt_json TEXT NOT NULL CHECK(json_valid(receipt_json)), applied_at TEXT NOT NULL
    );
    CREATE TABLE lifedex_entries (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36), person_id TEXT NOT NULL REFERENCES lifedex_profiles(person_id) ON DELETE RESTRICT,
        taxon_id TEXT NOT NULL REFERENCES taxa(id) ON DELETE RESTRICT,
        permanent_number INTEGER NOT NULL CHECK(typeof(permanent_number)='integer' AND permanent_number>0),
        awarded_run_id TEXT NOT NULL REFERENCES lifedex_runs(id) ON DELETE RESTRICT,
        award_json TEXT NOT NULL CHECK(json_valid(award_json)), state_json TEXT NOT NULL CHECK(json_valid(state_json)),
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
        UNIQUE(person_id,taxon_id), UNIQUE(person_id,permanent_number)
    );
    CREATE TABLE lifedex_evidence_assessments (
        kind TEXT NOT NULL CHECK(kind IN ('observation','photo')), record_id TEXT NOT NULL,
        disposition TEXT NOT NULL CHECK(disposition IN ('verified','excludedTest','needsReview')),
        source_fingerprint TEXT NOT NULL, reason TEXT NOT NULL CHECK(length(trim(reason))>0),
        assessed_at TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>0),
        PRIMARY KEY(kind,record_id)
    );
    CREATE TABLE lifedex_events (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36), kind TEXT NOT NULL CHECK(kind IN ('assessment','split','merge')),
        payload_json TEXT NOT NULL CHECK(json_valid(payload_json)), recorded_at TEXT NOT NULL
    );
    CREATE TRIGGER lifedex_number_next BEFORE INSERT ON lifedex_entries
    WHEN NEW.permanent_number!=(SELECT next_number FROM lifedex_profiles WHERE person_id=NEW.person_id)
    BEGIN SELECT RAISE(ABORT,'LifeDex sequence is not contiguous'); END;
    CREATE TRIGGER lifedex_number_advance AFTER INSERT ON lifedex_entries
    BEGIN UPDATE lifedex_profiles SET next_number=next_number+1 WHERE person_id=NEW.person_id; END;
    \(guards)
    CREATE TRIGGER lifedex_profiles_no_delete BEFORE DELETE ON lifedex_profiles
    BEGIN SELECT RAISE(ABORT,'LifeDex profiles retain number history'); END;
    \(rewindGuard)
    CREATE TRIGGER lifedex_runs_no_update BEFORE UPDATE ON lifedex_runs
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    CREATE TRIGGER lifedex_runs_no_delete BEFORE DELETE ON lifedex_runs
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    CREATE TRIGGER lifedex_events_no_update BEFORE UPDATE ON lifedex_events
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    CREATE TRIGGER lifedex_events_no_delete BEFORE DELETE ON lifedex_events
    BEGIN SELECT RAISE(ABORT,'LifeDex audit is immutable'); END;
    """
}
