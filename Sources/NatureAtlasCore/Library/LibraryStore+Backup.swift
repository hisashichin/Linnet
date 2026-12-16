import Darwin
import Foundation

extension LibraryStore {
    public func verifyLibrary(progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) throws -> LibraryVerification {
        let lock = try ManagedPhotoFiles(root: layout.root).acquireImportLock(); defer { Darwin.close(lock) }
        return try LibraryVerificationService.verify(database: connection(), files: SafeLibraryFiles(root: layout.root), folderFile: { try self.workFileURL($0) }, progress: progress)
    }

    /// With `allowsPhotoIssues`, photos already missing or damaged are listed in the backup instead of blocking it.
    /// A damaged database, broken references or unsafe files always block.
    public func createBackup(at target: URL, allowsPhotoIssues: Bool = false, progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) throws -> BackupInspection {
        try runBackup(at: target, allowsPhotoIssues: allowsPhotoIssues, progress: progress)
    }

    func runBackup(at target: URL, allowsPhotoIssues: Bool = false, progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil, fault: BackupFault? = nil) throws -> BackupInspection {
        let lock = try ManagedPhotoFiles(root: layout.root).acquireImportLock(); defer { Darwin.close(lock) }
        return try LibraryBackup.create(database: connection(), layout: layout, manifest: manifest, target: target, allowsPhotoIssues: allowsPhotoIssues, progress: progress, fault: fault)
    }
}

extension LibraryStore {
    /// How many safety snapshots stay of each sort, those from before an upgrade and those from everyday changes; older
    /// ones are removed as new ones are made.
    public static let safetySnapshotsKept = 5

    /// Before an automatic change to the archive (an eBird update, a chosen name, a re-identification): a copy of the
    /// database alone, which is all such a change writes (no photo is touched), in the library's Snapshots folder; only
    /// the newest five stay (upgrades counted apart). These were full backups with every work beside the library, never removed: each change
    /// added the library's whole size (four of them made 1.5 GB next to a 380 MB test library).
    @discardableResult
    func safetySnapshot(_ kind: String) throws -> URL {
        try Self.snapshotDatabase(connection(), root: layout.root, kind: kind)
    }

    /// Whether a file in the Snapshots folder is one the app made, of the same sort as a new one of this kind: named as
    /// below, and a plain file. A copy someone else put there is theirs, and a run of renamed species does not use up the
    /// copies from before an upgrade.
    private static func isSnapshot(_ file: URL, likeKind kind: String) -> Bool {
        let name = file.lastPathComponent, stamp = "00000000-000000-000-".count
        guard name.range(of: "^[0-9]{8}-[0-9]{6}-[0-9]{3}-[a-z0-9-]+\\.sqlite$", options: .regularExpression) != nil,
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
        return name.dropFirst(stamp).hasPrefix("before-v") == kind.hasPrefix("before-v")
    }

    /// The database copied into `root/Snapshots`, the newest five of its sort kept (see `safetySnapshot`).
    static func snapshotDatabase(_ database: SQLiteConnection, root: URL, kind: String) throws -> URL {
        let fileManager = FileManager.default
        let folder = root.appendingPathComponent("Snapshots", isDirectory: true)
        if fileManager.fileExists(atPath: folder.path) {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw LibraryError.unsafeLibraryDirectory(folder.path) }
        } else { try fileManager.createDirectory(at: folder, withIntermediateDirectories: false) }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = folder.appendingPathComponent(formatter.string(from: Date()) + "-" + kind + ".sqlite")
        guard fileManager.createFile(atPath: url.path, contents: nil) else { throw LibraryError.unsafeLibraryDirectory(url.path) }
        do { try database.snapshot(to: url) } catch { try? fileManager.removeItem(at: url); throw error }
        for suffix in ["-wal", "-shm", "-journal"] { try? fileManager.removeItem(atPath: url.path + suffix) }
        let kept = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { isSnapshot($0, likeKind: kind) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in kept.dropFirst(safetySnapshotsKept) { try? fileManager.removeItem(at: old) }
        return url
    }
}
