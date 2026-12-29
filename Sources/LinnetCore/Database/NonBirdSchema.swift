import Foundation

/// Additive V10: works marked as not birds (a sunset, a helicopter, footprints) leave the works to identify. One row per
/// marked work; no existing table is touched, and neither the work's file nor any original elsewhere changes.
enum NonBirdSchema {
    static let versionTen = """
    CREATE TABLE photo_non_birds (
        photo_id TEXT PRIMARY KEY NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
        marked_at TEXT NOT NULL
    );
    """
}
