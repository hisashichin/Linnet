import Darwin
import Foundation

public enum WorksFolderError: Error, LocalizedError, Equatable, Sendable {
    /// The photographer has no works folder on this Mac, or it is not reachable (a drive not connected).
    case folderUnavailable
    /// The file is not where the record says (moved, renamed or deleted outside the app).
    case fileMissing
    /// The path would leave the works folder.
    case outsideFolder
    public var errorDescription: String? {
        switch self {
        case .folderUnavailable: L("成片文件夹未设置或当前无法访问。")
        case .fileMissing: L("成片文件夹中没有此照片。")
        case .outsideFolder: L("照片路径不在成片文件夹内。")
        }
    }
}

extension LibraryStore {
    /// Each person's works folder on this Mac (a person without one is left out). Set at opening and whenever it changes.
    public func setWorksFolders(_ folders: [UUID: URL]) {
        let folders = folders.mapValues { $0.standardizedFileURL }
        for person in Set(folders.keys).union(worksFolders.keys) where folders[person]?.path != worksFolders[person]?.path { worksFolderChanges[person, default: 0] += 1 }
        worksFolders = folders
    }

    /// The file of a work: inside the library for a work kept there, or in its photographer's works folder. A folder work
    /// is only read here; the path stays inside the folder (no `..`, no link leading out of it).
    func workFileURL(_ fields: PhotoFields) throws -> URL {
        guard let path = fields.folderPath else { return try ManagedPhotoFiles(root: layout.root).validatedURL(fields.relativePath) }
        guard let person = fields.photographerPersonID, let folder = worksFolders[person] else { throw WorksFolderError.folderUnavailable }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw WorksFolderError.folderUnavailable }
        let url = folder.appendingPathComponent(path).standardizedFileURL
        let base = folder.resolvingSymlinksInPath().path, resolved = url.resolvingSymlinksInPath().path
        guard resolved.hasPrefix(base.hasSuffix("/") ? base : base + "/") else { throw WorksFolderError.outsideFolder }
        var fileIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &fileIsDirectory), !fileIsDirectory.boolValue else { throw WorksFolderError.fileMissing }
        return url
    }
}

/// What one look through a person's works folder changed.
public struct WorksFolderScan: Sendable, Equatable {
    /// New works: files not yet in the library.
    public var added = 0
    /// Works whose file turned up at another place in the folder (moved or renamed outside the app), found by content.
    public var relinked = 0
    /// Works copied into the library before, now read from the folder instead (same content); the library's copies are
    /// left where they are, for the person to put in the Trash.
    public var adopted = 0
    /// Works whose file was replaced at the same place (exported again): what is shown of them has to be read anew.
    public var updatedIDs: [UUID] = []
    public var updated: Int { updatedIDs.count }
    /// Works whose file is not in the folder any more.
    public var missing = 0
    /// Works not found this time but not marked: so many went at once (a drive not connected, files moved to the cloud,
    /// the folder emptied) that the person is asked first (`WorksFolderScanner.holdsMissing`). Marked by a scan given
    /// these works (`markingMissing`).
    public var held: [UUID] = []
    /// Files the folder keeps only in iCloud for now (Optimize Mac Storage leaves a hidden `.name.icloud` in their place):
    /// still there, only not readable until downloaded, so never counted as not found.
    public var inCloud = 0
    /// Files in the folder that were left out: not a readable JPEG, or the same content as another work.
    public var skipped: [String] = []
    /// Subfolders that could not be read this time, relative to the folder with a slash at the end: nothing is known of
    /// the works in them, so they are left as they were.
    public var unread: [String] = []
    public var files = 0
    public init() {}
}

/// A folder file's size and modification time: unchanged, it is not read again.
struct WorksFolderStamp: Sendable, Equatable { let size: Int64; let modifiedMs: Int64 }

/// A file in the works folder, read off the library's actor (hashing a large folder takes a while).
struct WorksFolderFile: Sendable {
    let path: String
    let size: Int64
    let modifiedMs: Int64
    /// Read when the file is not known, or its size changed.
    var source: JPEGSource?
    var problem: String?
}

/// The picture formats a work may be in: what Lightroom exports (JPEG, TIFF, PNG, JPEG XL, AVIF) and HEIC, all read by
/// macOS itself. DNG is left to the originals, where it already belongs, so a works folder holding one is not ambiguous.
public enum WorkFormats {
    public static let extensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "png", "jxl", "avif", "heic", "heif"]
    public static let typeIdentifiers: Set<String> = ["public.jpeg", "public.tiff", "public.png", "public.jpeg-xl", "public.avif", "public.heic", "public.heif"]
    /// The names said to people, in this order.
    public static let names = L("JPEG、TIFF、PNG、JPEG XL、AVIF、HEIC")
}

enum WorksFolderScanner {
    static var extensions: Set<String> { WorkFormats.extensions }

    typealias Listed = (path: String, size: Int64, modifiedMs: Int64, url: URL)

    /// Every JPEG under the folder (hidden files and packages left out), as paths relative to it, in Unicode NFC, and the
    /// subfolders that could not be read, each with a slash at the end.
    static func list(_ folder: URL) throws -> (files: [Listed], unread: [String]) {
        final class Failures: @unchecked Sendable { var urls: [URL] = [] }
        let failures = Failures()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                          errorHandler: { url, _ in failures.urls.append(url); return true }) else { throw WorksFolderError.folderUnavailable }
        let base = folder.standardizedFileURL.path.hasSuffix("/") ? folder.standardizedFileURL.path : folder.standardizedFileURL.path + "/"
        var found: [Listed] = []
        for case let url as URL in walker {
            guard extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(base) else { continue }
            let modified = Int64(((values.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded())
            found.append((String(full.dropFirst(base.count)).precomposedStringWithCanonicalMapping, Int64(values.fileSize ?? 0), modified, url))
        }
        let unread = failures.urls.map { $0.standardizedFileURL.path + "/" }
        // The folder itself cannot be read: nothing at all is known.
        guard !unread.contains(base) else { throw WorksFolderError.folderUnavailable }
        return (found.sorted { $0.path < $1.path }, unread.filter { $0.hasPrefix(base) }.map { String($0.dropFirst(base.count)).precomposedStringWithCanonicalMapping }.sorted())
    }

    /// The works iCloud keeps only in the cloud for now: `.DSC_1.jpg.icloud` stands for `DSC_1.jpg` in the same folder.
    /// Paths relative to the folder, in Unicode NFC, like `list`.
    static func cloudPlaceholders(_ folder: URL) -> Set<String> {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) else { return [] }
        let base = folder.standardizedFileURL.path.hasSuffix("/") ? folder.standardizedFileURL.path : folder.standardizedFileURL.path + "/"
        var found = Set<String>()
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard name.hasPrefix(".") else { continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { walker.skipDescendants(); continue }
            guard name.lowercased().hasSuffix(".icloud"), name.count > ".icloud".count + 1 else { continue }
            let inner = String(name.dropFirst().dropLast(".icloud".count))
            guard extensions.contains((inner as NSString).pathExtension.lowercased()) else { continue }
            // Standardized from the placeholder, which exists (a path to a file that does not exist keeps /private).
            let placeholder = url.standardizedFileURL.path
            guard placeholder.hasPrefix(base) else { continue }
            let full = (placeholder as NSString).deletingLastPathComponent + "/" + inner
            found.insert(String(full.dropFirst(base.count)).precomposedStringWithCanonicalMapping)
        }
        return found
    }

    /// Whether a look through a works folder holds back from marking works not found and asks first: when every file
    /// is gone, or when at least 20 works and more than half of those still found last time would go at once. Deleting
    /// a few exports is everyday work; losing most of the folder at once is far more often a drive not connected, files
    /// sent to the cloud or the wrong folder.
    static let massMissingMinimum = 20
    static func holdsMissing(marking: Int, standing: Int, present: Int) -> Bool {
        guard marking > 0 else { return false }
        if present == 0 { return true }
        return marking >= massMissingMinimum && marking * 2 > standing
    }

    /// Reads the files the library does not know yet (or whose size changed); the rest are only listed.
    static func read(_ folder: URL, known: [String: WorksFolderStamp], progress: (@Sendable (LibraryOperationProgress) -> Void)?) throws -> (files: [WorksFolderFile], unread: [String]) {
        let (listed, unread) = try list(folder)
        var result: [WorksFolderFile] = []; result.reserveCapacity(listed.count)
        for (index, item) in listed.enumerated() {
            try Task.checkCancellation()
            var file = WorksFolderFile(path: item.path, size: item.size, modifiedMs: item.modifiedMs)
            if known[item.path] != WorksFolderStamp(size: item.size, modifiedMs: item.modifiedMs) {
                progress?(LibraryOperationProgress(stage: L("读取成片文件夹"), completed: index + 1, total: listed.count, filename: item.path))
                do { file.source = try JPEGInspector.inspect(item.url) } catch { file.problem = error.localizedDescription }
            }
            result.append(file)
        }
        return (result, unread)
    }

    /// Whether a file standing where a work's was is another shot, rather than the same one exported again. It is when the
    /// two name different moments: another part of the second, or another time. The same part of a second at another time,
    /// with both naming the same camera, is the same shot with the camera's clock put right. A file naming no time says
    /// nothing.
    static func isAnotherShot(_ now: JPEGMetadata, than was: (time: String?, subsecond: String?, model: String?)) -> Bool {
        guard let before = was.time, let after = now.originalDateTime else { return false }
        let old = OriginalIdentity.fraction(was.subsecond ?? ""), new = OriginalIdentity.fraction(now.subsecond ?? "")
        if !old.isEmpty, !new.isEmpty, old != new { return true }
        if before == after { return false }
        if old.isEmpty || new.isEmpty { return true }
        guard let camera = was.model, let other = now.model else { return true }
        return camera != other
    }
}

extension LibraryStore {
    /// Looks through a person's works folder and brings the library in line with it: new JPEGs become works (their
    /// outing follows from time and place as for any work, and a species decided on their original is carried over);
    /// a work whose file moved is found again by its content; a work copied into the library before is read from the
    /// folder from now on; a file replaced at the same place is read again, or is a new work when it is another shot; a
    /// work whose file is gone is marked missing (a species cover stays as it is, so the cover is not lost while a drive
    /// is away). The folder is only read.
    /// `markingMissing`: works held back by an earlier look that the person saw and marks as not found; any others gone
    /// since then are held, to be asked about themselves.
    public func scanWorksFolder(personID: UUID, markingMissing approved: Set<UUID> = [], progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) async throws -> WorksFolderScan {
        guard let folder = worksFolders[personID] else { throw WorksFolderError.folderUnavailable }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw WorksFolderError.folderUnavailable }
        let library = layout.root.standardizedFileURL.path + "/"
        guard !(folder.path + "/").hasPrefix(library), !library.hasPrefix(folder.path + "/") else { throw WorksFolderError.outsideFolder }
        let chosen = worksFolderChanges[personID]
        var known: [String: WorksFolderStamp] = [:]
        // A work not found may have left its place to another: the one standing there is the one known by it.
        for row in try connection().query("SELECT folder_path,file_size,folder_modified_ms FROM photos WHERE folder_path IS NOT NULL AND deleted_at IS NULL AND photographer_person_id=? ORDER BY file_state='ready'", [.text(personID.uuidString)]) {
            known[try row.string("folder_path").precomposedStringWithCanonicalMapping] =
                WorksFolderStamp(size: (try? row.integer("file_size")) ?? -1, modifiedMs: (try? row.integer("folder_modified_ms")) ?? -1)
        }
        // Reading happens away from the library, so the app keeps working meanwhile; what it found is applied after.
        let reading = Task.detached(priority: .utility) {
            let (files, unread) = try WorksFolderScanner.read(folder, known: known, progress: progress)
            return (files, unread, WorksFolderScanner.cloudPlaceholders(folder))
        }
        let (files, unread, inCloud) = try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() }
        // Reading takes a while, and the library answers others meanwhile. What was read says something of the folder it was
        // read from only: with another chosen since (and perhaps the first again), or the look called off, nothing is changed.
        try Task.checkCancellation()
        guard worksFolderChanges[personID] == chosen else { throw CancellationError() }
        return try applyWorksScan(files, inCloud: inCloud, unread: unread, personID: personID, approved: approved)
    }

    private func applyWorksScan(_ files: [WorksFolderFile], inCloud: Set<String>, unread: [String], personID: UUID, approved: Set<UUID>) throws -> WorksFolderScan {
        let db = try connection()
        var scan = WorksFolderScan(); scan.files = files.count; scan.inCloud = inCloud.count; scan.unread = unread
        struct Known { let id: UUID; let stamp: WorksFolderStamp; let state: String; let cover: Bool }
        var known: [String: Known] = [:]
        let now = RecordTimestamp.encode(Date())
        func update(_ id: UUID, _ sql: String, _ values: [SQLiteValue]) throws {
            try db.execute("UPDATE photos SET \(sql),updated_at=?,revision=revision+1 WHERE id=?", values + [.text(now), .text(id.uuidString)])
        }
        // A work whose place another shot has taken. A cover among them would show the other bird, so it is the cover no longer.
        func replaced(_ id: UUID) throws {
            try db.transaction {
                try db.execute("UPDATE photo_taxa SET is_representative=0,updated_at=?,revision=revision+1 WHERE photo_id=? AND is_representative=1 AND deleted_at IS NULL", [.text(now), .text(id.uuidString)])
                try update(id, "file_state='missing'", [])
            }
            scan.missing += 1
        }
        let standing = Dictionary(files.map { ($0.path, WorksFolderStamp(size: $0.size, modifiedMs: $0.modifiedMs)) }, uniquingKeysWith: { first, _ in first })
        for row in try db.query("""
            SELECT p.id,p.folder_path,p.file_size,p.folder_modified_ms,p.file_state,
                   EXISTS(SELECT 1 FROM photo_taxa t WHERE t.photo_id=p.id AND t.is_representative=1 AND t.deleted_at IS NULL) AS cover
            FROM photos p WHERE p.folder_path IS NOT NULL AND p.deleted_at IS NULL AND p.photographer_person_id=?
            ORDER BY p.file_state='ready'
            """, [.text(personID.uuidString)]) {
            let path = try row.string("folder_path").precomposedStringWithCanonicalMapping
            let record = Known(id: try row.uuid("id"), stamp: WorksFolderStamp(size: (try? row.integer("file_size")) ?? -1, modifiedMs: (try? row.integer("folder_modified_ms")) ?? -1), state: try row.string("file_state"), cover: try row.integer("cover") != 0)
            // Two works cannot stand on one file (a fault until 2026-12-16 left some so): it is the one whose file it is as
            // last read, and the other's is gone.
            if let other = known[path], other.state != "missing", record.state != "missing", let file = standing[path] {
                let stands = record.stamp == file ? record : other, gone = stands.id == record.id ? other : record
                try replaced(gone.id); known[path] = stands
            } else { known[path] = record }
        }
        // Files that are another work than the one known at their place: another shot under its name, or a work known
        // elsewhere put here. The work known here is gone from here, and the file is looked at as a newcomer.
        // So is a file beside which the known content stands under another name, unless the two were taken at one moment (the
        // same shot exported again, its first export kept): the record goes with its content.
        var taken = Set<String>()
        let places = Dictionary(files.compactMap { file in file.source.map { ($0.sha256, file.path) } }, uniquingKeysWith: { first, _ in first })
        for file in files {
            guard let source = file.source, let record = known[file.path],
                  let row = try db.query("SELECT sha256,original_exif_datetime,subsecond,exif_json,camera_device_id FROM photos WHERE id=?", [.text(record.id.uuidString)]).first,
                  case let content = try row.string("sha256"), content != source.sha256 else { continue }
            let elsewhere = try !db.query("SELECT 1 FROM photos WHERE sha256=? AND deleted_at IS NULL", [.text(source.sha256)]).isEmpty
            // An export without its metadata in between left the record without the camera's name, but not without its camera.
            let camera = try JPEGMetadata.cameraModel(inJSON: row.string("exif_json")) ?? row.optionalString("camera_device_id").flatMap { device in
                try source.metadata.model.flatMap { model in
                    try db.query("SELECT raw_model FROM camera_aliases WHERE camera_device_id=? AND raw_model=? AND deleted_at IS NULL", [.text(device), .text(model)]).first?.string("raw_model")
                }
            }
            let was = (try row.optionalString("original_exif_datetime"), try row.optionalString("subsecond"), camera)
            let moved = places[content] != nil && (was.0 == nil || was.0 != source.metadata.originalDateTime)
            if elsewhere || moved || WorksFolderScanner.isAnotherShot(source.metadata, than: was) { taken.insert(file.path) }
        }
        let present = Set(files.map(\.path)).subtracting(taken)
        // Files at a known place: back if marked missing, read again if replaced.
        for file in files {
            guard let record = known[file.path], !taken.contains(file.path) else { continue }
            let stamp = WorksFolderStamp(size: file.size, modifiedMs: file.modifiedMs)
            if let source = file.source, record.stamp != stamp {
                do {
                    let same = try db.query("SELECT sha256 FROM photos WHERE id=?", [.text(record.id.uuidString)]).first?.string("sha256") == source.sha256
                    try DataValidation.translateConstraints { try db.transaction {
                        try update(record.id, "sha256=?,file_size=?,folder_modified_ms=?,pixel_width=?,pixel_height=?,exif_json=?,file_state='ready'",
                                   [.text(source.sha256), .integer(source.fileSize), .integer(file.modifiedMs), .integer(source.metadata.pixelWidth), .integer(source.metadata.pixelHeight), .text(source.metadata.rawJSON)])
                        // The time the file now says (the clock put right before exporting again) is the work's; a file saying
                        // none leaves the one known. A time the person corrected here stands apart and stays.
                        if !same, let capture = source.metadata.captureLocal,
                           try db.query("SELECT 1 FROM photos WHERE id=? AND capture_local IS ?", [.text(record.id.uuidString), .text(capture)]).isEmpty {
                            try update(record.id, "original_exif_datetime=?,capture_local=?,utc_offset_minutes=?,subsecond=?",
                                       [.optional(source.metadata.originalDateTime), .text(capture), .optional(source.metadata.utcOffsetMinutes), .optional(source.metadata.subsecond)])
                            try inheritOriginalDecision(photoID: record.id, database: db)
                        } else if record.state == "missing" { try inheritOriginalDecision(photoID: record.id, database: db) }
                    } }
                    // Only touched (same content): nothing to read again.
                    if same { if record.state == "missing" { scan.relinked += 1 } } else { removeThumbnail(record.id); makeThumbnail(photoID: record.id, url: source.url); scan.updatedIDs.append(record.id) }
                } catch { scan.skipped.append(file.path) }
            } else if file.problem != nil, record.stamp != stamp {
                scan.skipped.append(file.path)
            } else if record.state == "missing" {
                // What was decided on its original while its file was away.
                try db.transaction { try update(record.id, "file_state='ready'", []); try inheritOriginalDecision(photoID: record.id, database: db) }
                scan.relinked += 1
            }
        }
        // Files the library does not know at their place.
        // A file kept only in iCloud is still there: not gone, just not readable for now.
        // Nor is one in a subfolder that could not be read.
        var gone = Set(known.keys.filter { path in !present.contains(path) && !inCloud.contains(path) && !unread.contains { path.hasPrefix($0) } })
        var newcomers: [(WorksFolderFile, JPEGSource)] = []
        for file in files where known[file.path] == nil || taken.contains(file.path) {
            guard let source = file.source else { scan.skipped.append(file.path); continue }
            if let row = try db.query("SELECT id,folder_path,photographer_person_id,media_role,deleted_at,file_state FROM photos WHERE sha256=? ORDER BY deleted_at IS NOT NULL LIMIT 1", [.text(source.sha256)]).first {
                let id = try row.uuid("id"), place = try row.optionalString("folder_path")?.precomposedStringWithCanonicalMapping
                let owner = try row.optionalUUID("photographer_person_id"), personal = try row.string("media_role") == "personal"
                if try row.optionalString("deleted_at") != nil { continue } // Removed in the app: the file is left alone.
                if let place, owner == personID, try gone.contains(place) || row.string("file_state") == "missing" {
                    // Moved or renamed in the folder.
                    try update(id, "folder_path=?,folder_modified_ms=?,original_filename=?,file_state='ready'", [.text(file.path), .integer(file.modifiedMs), .text((file.path as NSString).lastPathComponent)])
                    if try row.string("file_state") == "missing" { try db.transaction { try inheritOriginalDecision(photoID: id, database: db) } }
                    // Its old place is settled only if it was the one known there: another's may have the same name, and go now.
                    if known[place]?.id == id { gone.remove(place) }
                    scan.relinked += 1
                } else if place == nil, personal, owner == personID || owner == nil {
                    // Copied into the library earlier: from now on read where the person keeps it.
                    try update(id, "folder_path=?,folder_modified_ms=?,relative_path=?,stored_filename=?,photographer_person_id=?,file_state='ready'",
                               [.text(file.path), .integer(file.modifiedMs), .text(PhotoFolderKey.relativePath(id)), .text(PhotoFolderKey.storedFilename(id)), .text(personID.uuidString)])
                    scan.adopted += 1
                } else { scan.skipped.append(file.path) }
                continue
            }
            newcomers.append((file, source))
        }
        if !newcomers.isEmpty {
            var drafts: [JPEGImportDraft] = []
            for (_, source) in newcomers { var draft = JPEGImportDraft(source: source); draft.photographerID = personID; drafts.append(draft) }
            try registerCameras(for: drafts, database: db)
            let cameras = try ConfigurationRepository.cameras(db), aliases = try ConfigurationRepository.aliases(db)
            for (file, source) in newcomers {
                let metadata = source.metadata
                let alias = aliases.first { $0.normalizedMake == CameraIdentity.normalize(metadata.make ?? "") && $0.normalizedModel == CameraIdentity.normalize(metadata.model ?? "") }
                let camera = alias.flatMap { a in cameras.first { $0.id == a.cameraDeviceID && $0.isActive } } ?? Self.camera(matching: metadata, in: cameras)
                let id = UUID()
                var fields = PhotoFields(originalFilename: (file.path as NSString).lastPathComponent, storedFilename: PhotoFolderKey.storedFilename(id),
                                         relativePath: PhotoFolderKey.relativePath(id), sha256: source.sha256)
                fields.folderPath = file.path; fields.folderModifiedMs = file.modifiedMs; fields.fileState = .ready; fields.mediaRole = .personal; fields.photographerPersonID = personID
                fields.cameraDeviceID = camera?.id; fields.originalEXIFDateTime = metadata.originalDateTime
                fields.captureLocal = metadata.captureLocal; fields.utcOffsetMinutes = metadata.utcOffsetMinutes
                fields.subsecond = metadata.subsecond; fields.exifJSON = metadata.rawJSON
                fields.pixelWidth = metadata.pixelWidth; fields.pixelHeight = metadata.pixelHeight; fields.fileSize = source.fileSize
                do {
                    try db.transaction {
                        _ = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID, id: id)
                        try inheritOriginalDecision(photoID: id, database: db)
                    }
                    makeThumbnail(photoID: id, url: source.url); scan.added += 1
                } catch { scan.skipped.append(file.path) }
            }
        }
        // Works whose place another shot has taken, and found nowhere else: not a matter of what could be read, so never held.
        for id in gone.intersection(taken).compactMap({ known[$0] }).filter({ $0.state != "missing" }).map(\.id) { try replaced(id) }
        gone.subtract(taken)
        // Files no longer in the folder. A cover keeps showing from the library's copy and is not counted, so the count
        // matches 找不到的成片. When most of the folder went at once, nothing is marked until the person confirms.
        let marking = gone.compactMap { known[$0] }.filter { $0.state != "missing" && !$0.cover }.map(\.id)
        let available = known.values.filter { $0.state != "missing" }.count
        let shown = marking.filter(approved.contains), rest = marking.filter { !approved.contains($0) }
        let holds = !rest.isEmpty && (!approved.isEmpty || WorksFolderScanner.holdsMissing(marking: rest.count, standing: available, present: files.count + inCloud.count))
        if holds { scan.held = rest.sorted { $0.uuidString < $1.uuidString } }
        for id in holds ? shown : marking { try update(id, "file_state='missing'", []); scan.missing += 1 }
        return scan
    }

    func makeThumbnail(photoID: UUID, url: URL) {
        do {
            let files = ManagedPhotoFiles(root: layout.root), thumbnail = "Thumbnails/\(photoID.uuidString).jpg"
            if try files.exists(thumbnail) { return }
            try files.writeNew(JPEGInspector.previewJPEG(url), relative: thumbnail)
        } catch { /* A regenerable cache. */ }
    }

    func removeThumbnail(_ photoID: UUID) {
        try? FileManager.default.removeItem(at: layout.root.appendingPathComponent("Thumbnails/\(photoID.uuidString).jpg"))
    }
}

/// A copy inside the library of a work that is now read from its photographer's works folder (same content).
public struct LeftoverLibraryCopy: Sendable, Equatable, Identifiable {
    public var id: String { relativePath }
    public let relativePath: String
    public let byteCount: Int64
    public let photoID: UUID
    /// Whose work it is: each member sees only their own copies.
    public var personID: UUID? = nil
}

public struct WorksFolderCopy: Sendable, Equatable {
    /// Where the copies went, relative to the works folder.
    public var copied: [String] = []
    /// Of those, the photos that name no shooting time.
    public var undated: [String] = []
    /// Files whose content is already a work (in the folder or the library): not copied again.
    public var alreadyIn = 0
    /// Files left out: not a JPEG, or not readable.
    public var skipped: [String] = []
    /// Photos that could not be copied, and why; those copied before and after them stay.
    public var failures: [PhotoCopyFailure] = []
    /// Moving: the photos brought in whose source is gone from where it was, and those of the ones already here.
    public var sourcesGone: [URL] = []
    public var presentGone: [URL] = []
    /// Whether any of them went to a Trash.
    public var usedTrash = false
    public init() {}
}

extension LibraryStore {
    /// Copies inside the library whose works are read from a works folder now (found by content), and whose file stands there
    /// as it was last read: with that file gone or changed, the library's copy may be the only one left. A copy belonging
    /// to no record at all is listed only when its content is such a work; files kept for removed works (已移除) are never
    /// listed.
    public func leftoverLibraryCopies() throws -> [LeftoverLibraryCopy] {
        let db = try connection()
        var registered = Set<String>()
        for row in try db.query("SELECT relative_path FROM photos") { registered.insert(try row.string("relative_path")) }
        var inFolder: [String: (id: UUID, person: UUID?)] = [:]
        for row in try db.query("SELECT * FROM photos WHERE folder_path IS NOT NULL AND deleted_at IS NULL AND file_state='ready'") {
            let fields = try PhotoFields(row: row)
            if folderFileAsRead(fields) != nil { inFolder[fields.sha256] = (try row.uuid("id"), fields.photographerPersonID) }
        }
        guard !inFolder.isEmpty else { return [] }
        let files = try SafeLibraryFiles(root: layout.root)
        var result: [LeftoverLibraryCopy] = []
        for path in try files.payloadFiles() where path.hasPrefix("Photos/") && !path.hasPrefix(PhotoFolderKey.prefix) && !registered.contains(path) {
            guard let digest = try? files.digest(path), let photo = inFolder[digest.sha256] else { continue }
            result.append(LeftoverLibraryCopy(relativePath: path, byteCount: digest.byteCount, photoID: photo.id, personID: photo.person))
        }
        return result
    }

    /// The work's own file in its works folder, while it stands there with the size and time it had when last read.
    private func folderFileAsRead(_ fields: PhotoFields) -> URL? {
        guard let url = try? workFileURL(fields), let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              values.fileSize.map(Int64.init) == fields.fileSize,
              values.contentModificationDate.map({ Int64(($0.timeIntervalSince1970 * 1000).rounded()) }) == fields.folderModifiedMs else { return nil }
        return url
    }

    /// Whether the library's copy can be spared: the folder's file, read in full now, holds the same, and is another file
    /// (not the same one under a second name).
    private func isSpare(_ copy: URL, of photoID: UUID) -> Bool {
        guard let work = try? ArchiveRepository.record(PhotoFields.self, id: photoID, in: connection()), let own = folderFileAsRead(work.fields),
              let kept = try? own.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let spare = try? copy.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier, !kept.isEqual(spare),
              let content = try? JPEGInspector.digest(own).hash else { return false }
        return content == (try? JPEGInspector.digest(copy).hash)
    }

    /// Moves the given leftover copies to the Trash and empty day folders after them. Each is checked again just before it
    /// goes; one that cannot be spared any more stays. Returns how many went.
    @discardableResult
    public func trashLeftoverCopies(_ paths: [String], trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Int {
        let lock = try ManagedPhotoFiles(root: layout.root).acquireImportLock(); defer { Darwin.close(lock) }
        let still = Dictionary(uniqueKeysWithValues: try leftoverLibraryCopies().map { ($0.relativePath, $0) })
        var moved = 0
        for path in paths {
            guard let copy = still[path] else { continue }
            let url = try ManagedPhotoFiles(root: layout.root).validatedURL(path)
            guard isSpare(url, of: copy.photoID) else { continue }
            try trash(url)
            moved += 1
            // Day, month and year folders left empty go too (never Photos itself).
            var folder = url.deletingLastPathComponent()
            let photos = layout.root.appendingPathComponent("Photos").standardizedFileURL.path
            while folder.standardizedFileURL.path.hasPrefix(photos + "/"),
                  let items = try? FileManager.default.contentsOfDirectory(atPath: folder.path), items.allSatisfy({ $0 == ".DS_Store" }) {
                try? FileManager.default.removeItem(at: folder)
                folder = folder.deletingLastPathComponent()
            }
        }
        return moved
    }

    /// Where photos dropped on the app would go in the works folder: one folder per day they were taken (yyyy-MM-dd; a
    /// photo with no shooting time goes under today), and how many new photos each gets. Content already in the library is
    /// counted apart and not copied.
    public func planWorksFolderCopy(_ sources: [URL], today: Date = Date(), isCancelled: @Sendable () -> Bool = { false }) throws -> WorksFolderCopyPlan {
        let db = try connection()
        var plan = WorksFolderCopyPlan(), seen = Set<String>()
        for file in Self.droppedFiles(sources) {
            if isCancelled() { break }
            guard WorksFolderScanner.extensions.contains(file.pathExtension.lowercased()), let digest = try? JPEGInspector.digest(file) else {
                plan.skipped.append(file.lastPathComponent); continue
            }
            let known = try !db.query("SELECT 1 FROM photos WHERE sha256=? AND deleted_at IS NULL", [.text(digest.hash)]).isEmpty
            if !seen.insert(digest.hash).inserted || known { plan.present.append(.init(url: file, sha256: digest.hash, folder: "")); continue }
            let day = JPEGInspector.captureDay(file)
            plan.files.append(.init(url: file, sha256: digest.hash, folder: day ?? Self.day(today), undated: day == nil))
        }
        return plan
    }

    /// Copies photos dropped on the app into the person's works folder, each into the folder of the day it was taken
    /// (see `planWorksFolderCopy`); they become works at the next look through the folder. Folders are read through; the
    /// originals and their names are left as they are; a name already there gets a number.
    ///
    /// With `moving` the sources leave where they can (see `SourceDisposal`); those of photos already here go to the Trash
    /// once the file that is kept is seen to hold the same.
    public func copyIntoWorksFolder(_ sources: [URL], present: [URL] = [], personID: UUID, moving: SourcePlaces? = nil, trash: SourceDisposal.Trash = SourceDisposal.systemTrash,
                                    today: Date = Date()) throws -> WorksFolderCopy {
        guard let folder = worksFolders[personID] else { throw WorksFolderError.folderUnavailable }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw WorksFolderError.folderUnavailable }
        let plan = try planWorksFolderCopy(sources + present, today: today)
        var kept: [String: URL] = [:]
        var result = WorksFolderCopy(); result.alreadyIn = plan.alreadyIn; result.skipped = plan.skipped
        for file in plan.files {
            let target = folder.appendingPathComponent(file.folder, isDirectory: true)
            let stem = file.url.deletingPathExtension().lastPathComponent, ext = file.url.pathExtension
            var name = file.url.lastPathComponent, number = 1
            while FileManager.default.fileExists(atPath: target.appendingPathComponent(name).path) { number += 1; name = "\(stem) \(number).\(ext)" }
            let destination = target.appendingPathComponent(name)
            let way = moving?.disposal(of: file.url)
            var gone = false
            do {
                if way == .sameDisk { gone = try SourceRemoval.relocate(file.url, to: destination) }
                if !gone {
                    let size = Int64((try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    guard size <= OriginalsCopier.available(at: folder) ?? .max else { throw CocoaError(.fileWriteOutOfSpace) }
                    try OriginalsCopier.place(file.url, at: destination)
                }
            } catch {
                result.failures.append(.init(source: file.url, name: file.url.lastPathComponent, reason: PhotoCopyFailure.reason(error, source: file.url, folder: target))); continue
            }
            // Only a copy is ever taken back: a file that was moved is the one there is.
            guard gone || (try? JPEGInspector.digest(destination).hash) == file.sha256 else {
                try? FileManager.default.removeItem(at: destination)
                result.failures.append(.init(source: file.url, name: file.url.lastPathComponent, reason: .unreadable)); continue
            }
            result.copied.append(file.folder + "/" + name); kept[file.sha256] = destination
            if file.undated { result.undated.append(file.folder + "/" + name) }
            if !gone, way?.canMove == true, SourceRemoval.discard(file.url, keptAs: destination, trash: trash) { gone = true; result.usedTrash = true }
            if gone { result.sourcesGone.append(file.url) }
        }
        if let moving {
            for file in plan.present where moving.disposal(of: file.url).canMove {
                let holders = try [kept[file.sha256]].compactMap { $0 } + files(holding: file.sha256)
                if holders.contains(where: { SourceRemoval.discard(file.url, keptAs: $0, trash: trash) }) { result.presentGone.append(file.url); result.usedTrash = true }
            }
        }
        return result
    }

    /// The files of the works with this content, where they stand now.
    private func files(holding hash: String) throws -> [URL] {
        try connection().query("SELECT * FROM photos WHERE sha256=? AND deleted_at IS NULL", [.text(hash)]).compactMap { try? workFileURL(PhotoFields(row: $0)) }
    }

    /// JPEGs and other files among dropped files and folders (folders read through, hidden files left out).
    static func droppedFiles(_ sources: [URL]) -> [URL] {
        var files: [URL] = []
        for source in sources {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue { files += (try? WorksFolderScanner.list(source).files.map(\.url)) ?? [] } else { files.append(source) }
        }
        return files
    }
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// What copying dropped photos into a works folder would do: the new photos and the day folder each goes to.
public struct WorksFolderCopyPlan: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public let url: URL
        public let sha256: String
        public let folder: String
        /// The photo names no shooting time, so its folder is not the day it was taken.
        public var undated = false
    }
    public var files: [File] = []
    /// Photos whose content the library has already, or that are twice among these.
    public var present: [File] = []
    public var alreadyIn: Int { present.count }
    public var skipped: [String] = []
    /// Each day folder and how many photos it gets, in order.
    public var folders: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]; files.forEach { counts[$0.folder, default: 0] += 1 }
        return counts.keys.sorted().map { ($0, counts[$0]!) }
    }
    public init() {}
    public static func == (a: Self, b: Self) -> Bool { a.files == b.files && a.present == b.present && a.skipped == b.skipped }
}

/// Works a look through the works folder added, one day of one person: 整理's timeline shows them as 新成片.
public struct WorksArrival: Sendable, Equatable, Identifiable {
    public var id: String { personID.uuidString + "|" + day }
    public let personID: UUID
    /// The local day they came in, yyyy-MM-dd.
    public let day: String
    public struct Work: Sendable, Equatable {
        public let id: UUID
        /// In the works folder, its accents composed.
        public let path: String
        /// When it came in (stored timestamp).
        public let created: String
    }
    /// The last to come in first.
    public let works: [Work]
    public var latest: String { works.first?.created ?? "" }
    public var photoIDs: [UUID] { works.map(\.id) }

    /// Without those at these paths, which are told of elsewhere; nil when none is left.
    public func without(_ paths: Set<String>) -> WorksArrival? {
        let left = paths.isEmpty ? works : works.filter { !paths.contains($0.path) }
        return left.isEmpty ? nil : WorksArrival(personID: personID, day: day, works: left)
    }
}

/// What 整理 shows about one person's works folder.
public struct WorksFolderSummary: Sendable, Equatable {
    public let personID: UUID
    /// Works read from the folder (found or not).
    public let works: Int
    public let missing: Int
}

extension LibraryStore {
    /// The days a look through someone's works folder added works (not works copied into the library earlier and read
    /// from the folder since: those keep their import), newest first.
    public func worksArrivals(personIDs: [UUID], timeZone: TimeZone = .current) throws -> [WorksArrival] {
        guard !personIDs.isEmpty else { return [] }
        let marks = personIDs.map { _ in "?" }.joined(separator: ",")
        let rows = try connection().query("""
            SELECT p.id,p.photographer_person_id,p.created_at,p.folder_path FROM photos p
            WHERE p.folder_path IS NOT NULL AND p.deleted_at IS NULL AND p.photographer_person_id IN (\(marks))
              AND NOT EXISTS (SELECT 1 FROM photo_import_items i WHERE i.photo_id=p.id)
            ORDER BY p.created_at DESC,p.id
            """, personIDs.map { .text($0.uuidString) })
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let parser = ISO8601DateFormatter(); parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var order: [String] = [], groups: [String: (person: UUID, day: String, works: [WorksArrival.Work])] = [:]
        for row in rows {
            let created = try row.string("created_at"), person = try row.uuid("photographer_person_id")
            guard let date = parser.date(from: created) ?? ISO8601DateFormatter().date(from: created) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            let key = person.uuidString + "|" + day
            if groups[key] == nil { order.append(key); groups[key] = (person, day, []) }
            groups[key]!.works.append(try .init(id: row.uuid("id"), path: row.string("folder_path").precomposedStringWithCanonicalMapping, created: created))
        }
        return order.compactMap { groups[$0] }.map { WorksArrival(personID: $0.person, day: $0.day, works: $0.works) }
    }

    public func worksFolderSummaries(personIDs: [UUID]) throws -> [WorksFolderSummary] {
        try personIDs.map { person in
            let row = try connection().query("""
                SELECT COUNT(*) AS works, SUM(file_state='missing') AS missing FROM photos
                WHERE folder_path IS NOT NULL AND deleted_at IS NULL AND photographer_person_id=?
                """, [.text(person.uuidString)]).first
            return WorksFolderSummary(personID: person, works: Int((try? row?.integer("works")) ?? 0) , missing: Int((try? row?.integer("missing")) ?? 0))
        }
    }

    /// How many of these files of a member's works folder wait for a species, as 待鉴定成片 counts them.
    public func unidentifiedWorkCount(personID: UUID, paths: [String]) throws -> Int {
        let wanted = Set(paths.map(\.precomposedStringWithCanonicalMapping))
        return try connection().query("""
            SELECT p.folder_path FROM photos p WHERE p.folder_path IS NOT NULL AND p.deleted_at IS NULL AND p.file_state='ready' AND p.photographer_person_id=?
            AND NOT EXISTS(SELECT 1 FROM photo_non_birds nb WHERE nb.photo_id=p.id) AND NOT EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL)
            """, [.text(personID.uuidString)]).filter { wanted.contains(try $0.string("folder_path").precomposedStringWithCanonicalMapping) }.count
    }

    /// The works these files of a person's works folder became.
    public func workIDs(personID: UUID, paths: [String]) throws -> Set<UUID> {
        let wanted = Set(paths.map(\.precomposedStringWithCanonicalMapping))
        return Set(try connection().query("SELECT id,folder_path FROM photos WHERE folder_path IS NOT NULL AND deleted_at IS NULL AND photographer_person_id=?", [.text(personID.uuidString)])
            .filter { wanted.contains(try $0.string("folder_path").precomposedStringWithCanonicalMapping) }.compactMap { UUID(uuidString: try $0.string("id")) })
    }

    /// Works whose file is not in the works folder any more, newest taken first.
    public func missingWorks(personIDs: [UUID]) throws -> [Photo] {
        guard !personIDs.isEmpty else { return [] }
        let marks = personIDs.map { _ in "?" }.joined(separator: ",")
        return try connection().query("""
            SELECT * FROM photos WHERE folder_path IS NOT NULL AND deleted_at IS NULL AND file_state='missing' AND photographer_person_id IN (\(marks))
            ORDER BY COALESCE(corrected_capture_local,capture_local) DESC,id LIMIT 500
            """, personIDs.map { .text($0.uuidString) }).map { try ArchiveRepository.decode(PhotoFields.self, $0) }
    }
}

extension LibraryStore {
    /// How many of these works already have a species (or are marked as not a bird): the rest wait in 待鉴定成片.
    public func identifiedWorkCount(_ ids: [UUID]) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let row = try connection().query("""
            SELECT COUNT(*) AS n FROM photos p WHERE p.id IN (SELECT value FROM json_each(?)) AND p.deleted_at IS NULL
              AND (EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL)
                   OR EXISTS(SELECT 1 FROM photo_non_birds nb WHERE nb.photo_id=p.id))
            """, [.text(String(data: try JSONEncoder().encode(ids.map(\.uuidString)), encoding: .utf8) ?? "[]")]).first
        return Int((try? row?.integer("n")) ?? 0)
    }
}
