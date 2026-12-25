import Foundation

enum LibraryVerificationService {
    /// `folderFile` finds a work kept in its photographer's works folder; given (the live library's full check), such works are
    /// read there and compared like the others; without it (a backup or a restored copy, which hold only the library's own
    /// files) they are left out. So is a work removed in the app: no scan follows its file any more, which is the person's to
    /// edit or delete, and nothing would ever settle what was said of it.
    static func verify(database db: SQLiteConnection, files: SafeLibraryFiles, folderFile: ((PhotoFields) throws -> URL)? = nil,
                       progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) throws -> LibraryVerification {
        let messages = try db.query("PRAGMA integrity_check").map { try $0.string("integrity_check") }
        let foreignKeys = try db.query("PRAGMA foreign_key_check").count
        let version = try Int(db.query("PRAGMA user_version").first!.integer("user_version"))
        guard (1...SchemaMigrator.currentVersion).contains(version) else { throw LibraryError.unsupportedSchemaVersion(version) }
        let history = try db.query("SELECT version FROM schema_migrations ORDER BY version").map { try $0.integer("version") }
        guard history == Array(1...Int64(version)) else { throw LibraryError.inconsistentMigrationHistory }
        guard version >= 2 else {
            return LibraryVerification(checkedAt: Date(), databaseMessages: messages, foreignKeyErrors: foreignKeys,
                checkedPhotos: 0, checkedBytes: 0, pendingPhotos: 0, issueCount: 0, issues: [], unregisteredPhotoFiles: try files.payloadFiles().filter { $0.hasPrefix("Photos/") }.count, photoIssues: [])
        }
        let total = try Int(db.query("SELECT COUNT(*) AS n FROM photos").first!.integer("n"))
        var checked = 0; var pending = 0; var bytes: Int64 = 0; var issueCount = 0
        var issues: [LibraryFileIssue] = []; var photoIssues: [LibraryFileIssue] = []; var registered = Set<String>(); var offset = 0
        func issue(_ id: UUID?, _ path: String, _ reason: String, kind: LibraryFileIssue.Kind = .unsafe) {
            issueCount += 1
            let item = LibraryFileIssue(kind: kind, photoID: id, relativePath: path, reason: reason)
            if kind != .unsafe { photoIssues.append(item) }
            if issues.count < 200 { issues.append(item) }
        }
        while true {
            let rows = try db.query("SELECT * FROM photos ORDER BY id LIMIT 500 OFFSET ?", [.integer(Int64(offset))])
            for row in rows {
                try Task.checkCancellation()
                offset += 1
                let id = try row.uuid("id"); let path = try row.string("relative_path"); registered.insert(path)
                do {
                    let fields = try PhotoFields(row: row); try fields.validate()
                    if fields.fileState == .pending {
                        pending += 1; progress?(LibraryOperationProgress(stage: L("校验照片"), completed: offset, total: total, filename: path)); continue
                    }
                    let digest: (sha256: String, byteCount: Int64)
                    if fields.folderPath != nil {
                        guard let folderFile, try row.optionalString("deleted_at") == nil else { progress?(LibraryOperationProgress(stage: L("校验照片"), completed: offset, total: total, filename: path)); continue }
                        let shown = fields.folderPath ?? path
                        do {
                            let found = try JPEGInspector.digest(folderFile(fields)); digest = (found.hash, found.size)
                        } catch WorksFolderError.folderUnavailable { issue(id, shown, L("成片文件夹未设置或无法访问"), kind: .missing); continue }
                        catch WorksFolderError.fileMissing { issue(id, shown, L("成片文件夹中找不到"), kind: .missing); continue }
                    } else {
                        let found = try files.digest(path); digest = (found.sha256, found.byteCount)
                    }
                    guard digest.sha256 == fields.sha256, fields.fileSize == nil || fields.fileSize == digest.byteCount else {
                        issue(id, path, L("文件内容与导入时不同"), kind: .damaged); continue
                    }
                    if fields.fileState == .missing { issue(id, path, L("文件已存在，但记录仍标为缺失"), kind: .missing) }
                    checked += 1; bytes += digest.byteCount
                } catch is CancellationError { throw CancellationError() }
                catch let error as POSIXError where error.code == .ENOENT { issue(id, path, L("文件缺失"), kind: .missing) }
                catch { issue(id, path, L("文件缺失或无法读取：") + error.localizedDescription) }
                progress?(LibraryOperationProgress(stage: L("校验照片"), completed: offset, total: total, filename: path))
            }
            // OFFSET is advanced per record, including pending metadata-only records.
            if rows.count < 500 { break }
        }
        let physical = try files.payloadFiles().filter { $0.hasPrefix("Photos/") }
        let unregistered = physical.filter { !registered.contains($0) }.count
        let invalidCovers = try db.query("""
            SELECT pt.photo_id,p.relative_path FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id
            WHERE pt.deleted_at IS NULL AND pt.is_representative=1 AND (pt.status!='confirmed' OR p.media_role!='personal' OR p.file_state!='ready' OR p.deleted_at IS NOT NULL)
            """)
        for row in invalidCovers { issue(try row.uuid("photo_id"), try row.string("relative_path"), L("物种封面不是该物种已确认的成片")) }
        return LibraryVerification(checkedAt: Date(), databaseMessages: messages, foreignKeyErrors: foreignKeys, checkedPhotos: checked,
            checkedBytes: bytes, pendingPhotos: pending, issueCount: issueCount, issues: issues, unregisteredPhotoFiles: unregistered, photoIssues: photoIssues)
    }
}
