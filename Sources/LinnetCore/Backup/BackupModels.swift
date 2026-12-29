import Foundation

public struct LibraryOperationProgress: Sendable {
    public let stage: String
    public let completed: Int
    public let total: Int
    public let filename: String
}

public struct LibraryFileIssue: Identifiable, Codable, Equatable, Sendable {
    /// Only `missing` and `damaged` describe a known photo whose bytes are gone; anything else blocks a backup.
    public enum Kind: String, Codable, Sendable { case missing, damaged, unsafe }
    public var id: String { relativePath + ":" + reason }
    public var kind = Kind.unsafe
    public let photoID: UUID?
    public let relativePath: String
    public let reason: String
}

public struct LibraryVerification: Sendable {
    public let checkedAt: Date
    public let databaseMessages: [String]
    public let foreignKeyErrors: Int
    public let checkedPhotos: Int
    public let checkedBytes: Int64
    public let pendingPhotos: Int
    public let issueCount: Int
    public let issues: [LibraryFileIssue]
    public let unregisteredPhotoFiles: Int
    /// Every photo whose file is missing or differs, uncapped.
    public let photoIssues: [LibraryFileIssue]
    /// The database and every other file are sound, so the rest can still be preserved.
    public var isUsable: Bool { databaseMessages == ["ok"] && foreignKeyErrors == 0 && issueCount == photoIssues.count }
    public var isHealthy: Bool { databaseMessages == ["ok"] && foreignKeyErrors == 0 && issueCount == 0 }
}

public struct BackupFileEntry: Codable, Equatable, Sendable {
    public let relativePath: String
    public let byteCount: Int64
    public let sha256: String
    public var linkedTo: String? = nil
}

struct BackupCatalog: Codable, Sendable {
    let formatVersion: Int
    let createdAt: Date
    let libraryID: UUID
    let originDeviceID: UUID
    let schemaVersion: Int
    let readyPhotos: Int
    let files: [BackupFileEntry]
    /// Format 2 only: photos already missing or damaged in the source library.
    var photoIssues: [LibraryFileIssue]? = nil
}

public struct BackupInspection: Identifiable, Sendable {
    public var id: String { catalogSHA256 }
    public let root: URL
    public let createdAt: Date
    public let libraryID: UUID
    public let schemaVersion: Int
    public let readyPhotos: Int
    public let fileCount: Int
    public let totalBytes: Int64
    public let catalogSHA256: String
    public var photoIssues: [LibraryFileIssue] = []
}

public struct RestoredLibrary: Sendable {
    public let root: URL
    public let libraryID: UUID
    public let schemaVersion: Int
    public let verifiedFiles: Int
    public let readyPhotos: Int
    public var photoIssues: [LibraryFileIssue] = []
}

public enum LibraryBackupError: Error, LocalizedError, Sendable {
    case invalid(String)
    case destinationExists
    case unsafePath
    case changed
    case verificationFailed
    /// A backup being looked into does not hold what was written when it was made.
    case damaged
    public var errorDescription: String? {
        switch self {
        case .invalid(let reason): reason
        case .destinationExists: L("此位置已有同名文件夹，请使用其他名称。")
        case .unsafePath: L("其中含有不支持的文件或链接，无法备份或恢复。")
        case .changed: L("操作过程中文件发生变化，未完成。请重试。")
        case .verificationFailed: L("校验未通过，备份未完成。请先处理缺失或损坏的照片。")
        case .damaged: L("此备份不完整或已损坏，无法恢复。请使用其他备份。")
        }
    }
}
