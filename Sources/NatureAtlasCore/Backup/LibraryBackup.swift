import CryptoKit
import Darwin
import Foundation

public enum LibraryBackup {
    public static func checkIndependentLocations(_ source: URL, _ target: URL) throws { try denyOverlap(source, target) }
    public static func inspect(at root: URL, progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) throws -> BackupInspection {
        try validated(root: root, progress: progress).inspection
    }

    public static func restore(_ inspection: BackupInspection, to target: URL, progress: (@Sendable (LibraryOperationProgress) -> Void)? = nil) throws -> RestoredLibrary {
        try denyOverlap(inspection.root, target)
        let source = try validated(root: inspection.root, progress: progress)
        guard source.inspection.catalogSHA256 == inspection.catalogSHA256 else { throw LibraryBackupError.changed }
        let destination = try NewLibraryDirectory(target: target)
        try destination.files.ensureLibraryDirectories()
        for (index, entry) in source.catalog.files.enumerated() {
            if let anchor = entry.linkedTo {
                try destination.files.linkWithin(from: anchor, to: entry.relativePath)
                let copied = try destination.files.digest(entry.relativePath)
                guard copied.sha256 == entry.sha256, copied.byteCount == entry.byteCount else { throw LibraryBackupError.changed }
            } else { _ = try source.files.copy(entry.relativePath, to: destination.files, expected: entry) }
            progress?(LibraryOperationProgress(stage: L("恢复副本"), completed: index + 1, total: source.catalog.files.count, filename: entry.relativePath))
        }
        let db = try SQLiteConnection(url: destination.files.root.appendingPathComponent("atlas.sqlite"), readOnly: true)
        let verification: LibraryVerification
        do { verification = try LibraryVerificationService.verify(database: db, files: destination.files, progress: progress); try db.close() }
        catch { try? db.close(); throw error }
        let known = source.catalog.photoIssues ?? []
        guard verification.isUsable, verification.photoIssues == known, verification.checkedPhotos == source.catalog.readyPhotos,
              try hash(source.files.read("backup.json")) == inspection.catalogSHA256 else { throw LibraryBackupError.changed }
        try destination.publish()
        return RestoredLibrary(root: target.standardizedFileURL, libraryID: source.catalog.libraryID, schemaVersion: source.catalog.schemaVersion,
            verifiedFiles: source.catalog.files.count, readyPhotos: source.catalog.readyPhotos, photoIssues: known)
    }

    static func create(database db: SQLiteConnection, layout: LibraryLayout, manifest: LibraryManifest, target: URL, allowsPhotoIssues: Bool = false,
                       progress: (@Sendable (LibraryOperationProgress) -> Void)?, fault: BackupFault? = nil) throws -> BackupInspection {
        try denyOverlap(layout.root, target)
        let source = try SafeLibraryFiles(root: layout.root)
        let destination = try NewLibraryDirectory(target: target)
        try destination.files.ensureLibraryDirectories()
        try destination.files.createEmpty("atlas.sqlite")
        progress?(LibraryOperationProgress(stage: L("复制数据库"), completed: 0, total: 1, filename: "atlas.sqlite"))
        try db.snapshot(to: destination.files.root.appendingPathComponent("atlas.sqlite"))
        try destination.files.removeSnapshotSidecars()
        if fault == .afterSnapshot { throw POSIXError(.ENOSPC) }
        var entries = [try destination.files.digest("atlas.sqlite")]
        let paths = ["manifest.json"] + (try source.payloadFiles())
        var inodeAnchors: [String: BackupFileEntry] = [:]
        for (index, path) in paths.enumerated() {
            if fault == .duringCopy && index == 1 { throw POSIXError(.ENOSPC) }
            let inode = try source.inodeKey(path)
            if let anchor = inodeAnchors[inode] {
                let actual = try source.digest(path)
                guard actual.sha256 == anchor.sha256, actual.byteCount == anchor.byteCount else { throw LibraryBackupError.changed }
                try destination.files.linkWithin(from: anchor.relativePath, to: path)
                var entry = actual; entry.linkedTo = anchor.relativePath; entries.append(entry)
            } else {
                let copied = try source.copy(path, to: destination.files)
                if path.contains("/") { inodeAnchors[inode] = copied }; entries.append(copied)
            }
            progress?(LibraryOperationProgress(stage: L("复制资料库文件"), completed: index + 1, total: paths.count, filename: path))
        }
        let savedManifest = try decodeManifest(destination.files.read("manifest.json", maxBytes: 1_000_000))
        guard savedManifest.libraryID == manifest.libraryID, savedManifest.originDeviceID == manifest.originDeviceID else { throw LibraryBackupError.changed }
        let snapshot = try SQLiteConnection(url: destination.files.root.appendingPathComponent("atlas.sqlite"), readOnly: true)
        let verification: LibraryVerification; let version: Int
        do {
            verification = try LibraryVerificationService.verify(database: snapshot, files: destination.files, progress: progress)
            version = try Int(snapshot.query("PRAGMA user_version").first!.integer("user_version")); try snapshot.close()
        } catch { try? snapshot.close(); throw error }
        guard verification.isHealthy || (allowsPhotoIssues && verification.isUsable) else { throw LibraryBackupError.verificationFailed }
        // Older app versions refuse format 2 outright instead of reporting a confusing hash failure.
        let photoIssues = verification.photoIssues
        let catalog = BackupCatalog(formatVersion: Self.format(entries.map(\.relativePath), photoIssues: !photoIssues.isEmpty), createdAt: Date(), libraryID: manifest.libraryID, originDeviceID: manifest.originDeviceID,
            schemaVersion: version, readyPhotos: verification.checkedPhotos, files: entries.sorted { $0.relativePath < $1.relativePath },
            photoIssues: photoIssues.isEmpty ? nil : photoIssues)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        let catalogData = try encoder.encode(catalog)
        try destination.files.writeNew(catalogData, relative: "backup.json")
        try destination.publish()
        return try inspection(catalog, root: target.standardizedFileURL, digest: hash(catalogData))
    }

    /// 1 at first, 2 with photos listed as missing, 3 with what was read of the originals (1.3). An app that does not know a
    /// version refuses it by its number.
    private static func format(_ paths: [String], photoIssues: Bool) -> Int { paths.contains { $0.hasPrefix("Readings/") } ? 3 : photoIssues ? 2 : 1 }

    private struct Validated {
        let files: SafeLibraryFiles
        let catalog: BackupCatalog
        let inspection: BackupInspection
    }

    private static func validated(root: URL, progress: (@Sendable (LibraryOperationProgress) -> Void)?) throws -> Validated {
        let files = try SafeLibraryFiles(root: root)
        try files.validateBackupRoot()
        let data = try files.read("backup.json")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let catalog: BackupCatalog
        do { catalog = try decoder.decode(BackupCatalog.self, from: data) }
        catch { throw LibraryBackupError.invalid(L("未识别为完整的 Linnet 备份。")) }
        guard catalog.formatVersion == format(catalog.files.map(\.relativePath), photoIssues: catalog.photoIssues?.isEmpty == false), (1...SchemaMigrator.currentVersion).contains(catalog.schemaVersion),
              catalog.files.count >= 2, catalog.files.count <= 250_000, catalog.readyPhotos >= 0 else { throw LibraryBackupError.invalid(L("不支持此备份的版本。")) }
        let paths = catalog.files.map(\.relativePath)
        guard Set(paths).count == paths.count, paths.contains("atlas.sqlite"), paths.contains("manifest.json"), !paths.contains("backup.json") else { throw LibraryBackupError.unsafePath }
        var checked: [String: BackupFileEntry] = [:]
        for (index, entry) in catalog.files.enumerated() {
            _ = try SafeLibraryFiles.components(entry.relativePath)
            guard entry.byteCount >= 0, entry.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { throw LibraryBackupError.unsafePath }
            let actual = try files.digest(entry.relativePath)
            guard actual.sha256 == entry.sha256, actual.byteCount == entry.byteCount else { throw LibraryBackupError.damaged }
            if let anchor = entry.linkedTo {
                guard let prior = checked[anchor], prior.sha256 == entry.sha256, prior.byteCount == entry.byteCount,
                      anchor.contains("/"), entry.relativePath.contains("/") else { throw LibraryBackupError.damaged }
                // A normal copy or archive may flatten hardlinks. The verified catalog retains
                // their original relationship; restore reconstructs it only inside the new copy.
            }
            checked[entry.relativePath] = entry
            progress?(LibraryOperationProgress(stage: L("校验备份文件"), completed: index + 1, total: catalog.files.count, filename: entry.relativePath))
        }
        let actualPayload = Set(try files.payloadFiles())
        guard actualPayload == Set(paths.filter { $0 != "atlas.sqlite" && $0 != "manifest.json" }) else { throw LibraryBackupError.damaged }
        let manifest = try decodeManifest(files.read("manifest.json", maxBytes: 1_000_000))
        guard manifest.formatVersion == LibraryManifest.currentFormatVersion, manifest.libraryID == catalog.libraryID, manifest.originDeviceID == catalog.originDeviceID else { throw LibraryBackupError.damaged }
        let db = try SQLiteConnection(url: files.root.appendingPathComponent("atlas.sqlite"), readOnly: true)
        do {
            let version = try Int(db.query("PRAGMA user_version").first!.integer("user_version"))
            guard version == catalog.schemaVersion else { throw LibraryBackupError.damaged }
            let verification = try LibraryVerificationService.verify(database: db, files: files, progress: progress)
            guard verification.isUsable, verification.photoIssues == catalog.photoIssues ?? [], verification.checkedPhotos == catalog.readyPhotos else { throw LibraryBackupError.damaged }
            let identity = try db.query("SELECT value FROM library_metadata WHERE key='library_id'").first?.string("value")
            guard identity == manifest.libraryID.uuidString else { throw LibraryBackupError.damaged }
            try db.close()
        } catch { try? db.close(); throw error }
        guard try hash(files.read("backup.json")) == hash(data) else { throw LibraryBackupError.changed }
        return try Validated(files: files, catalog: catalog, inspection: inspection(catalog, root: root.standardizedFileURL, digest: hash(data)))
    }

    private static func inspection(_ catalog: BackupCatalog, root: URL, digest: String) throws -> BackupInspection {
        var bytes: Int64 = 0
        for file in catalog.files {
            let next = bytes.addingReportingOverflow(file.byteCount); guard !next.overflow else { throw LibraryBackupError.unsafePath }; bytes = next.partialValue
        }
        return BackupInspection(root: root, createdAt: catalog.createdAt, libraryID: catalog.libraryID, schemaVersion: catalog.schemaVersion,
            readyPhotos: catalog.readyPhotos, fileCount: catalog.files.count, totalBytes: bytes, catalogSHA256: digest,
            photoIssues: catalog.photoIssues ?? [])
    }
    private static func decodeManifest(_ data: Data) throws -> LibraryManifest {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return try decoder.decode(LibraryManifest.self, from: data)
    }
    static func denyOverlap(_ a: URL, _ b: URL) throws {
        let x = a.standardizedFileURL.resolvingSymlinksInPath().path; let y = b.standardizedFileURL.resolvingSymlinksInPath().path
        guard x != y, !x.hasPrefix(y + "/"), !y.hasPrefix(x + "/") else { throw LibraryBackupError.invalid(L("请选择资料库和备份以外的位置。")) }
    }
    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

enum BackupFault { case afterSnapshot, duringCopy }
