import Foundation

/// Additive V12: a work may stay in its photographer's works folder (成片文件夹) instead of being copied into the
/// library. `folder_path` is then its path inside that folder (the folder itself is set per person on each Mac), and
/// `folder_modified_ms` the file's modification time when last read, so a look through the folder reads again only
/// files that are new or changed.
enum PhotoFolderSchema {
    static let versionTwelve = """
    ALTER TABLE photos ADD COLUMN folder_path TEXT
        CHECK (folder_path IS NULL OR (length(folder_path) > 0 AND substr(folder_path,1,1) <> '/' AND instr('/'||folder_path||'/','/../') = 0));
    ALTER TABLE photos ADD COLUMN folder_modified_ms INTEGER;
    CREATE INDEX photos_folder_idx ON photos(photographer_person_id, folder_path) WHERE folder_path IS NOT NULL AND deleted_at IS NULL;
    """
}

/// The key a work kept in a folder has in `relative_path` (unique, and inside `Photos/` as the column requires), naming
/// no file: `Photos/@folder/<photo id>.jpg`.
public enum PhotoFolderKey {
    public static let prefix = "Photos/@folder/"
    public static func relativePath(_ id: UUID) -> String { prefix + id.uuidString + ".jpg" }
    public static func storedFilename(_ id: UUID) -> String { id.uuidString + ".jpg" }
}
