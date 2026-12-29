import Foundation

public enum LibraryError: Error, LocalizedError, Sendable {
    case unsupportedManifestVersion(Int)
    case unsupportedSchemaVersion(Int)
    case unsafeLibraryDirectory(String)
    case missingManifest
    case missingDatabase
    case libraryAlreadyExists
    case integrityCheckFailed
    case invalidStoredValue(String)
    case inconsistentMigrationHistory
    case libraryIdentityMismatch
    case closed

    public var errorDescription: String? {
        switch self {
        case .unsupportedManifestVersion(let version): "Unsupported library format: \(version)."
        case .unsupportedSchemaVersion(let version): "Database schema \(version) is newer than this application supports."
        case .unsafeLibraryDirectory(let path): "The library path must be a real directory: \(path)."
        case .missingManifest: "The nonempty directory is not a recognized library. No existing files were changed."
        case .missingDatabase: "The recognized library is missing atlas.sqlite. Automatic recreation is disabled; restore or inspect the library first."
        case .libraryAlreadyExists: "A new library requires an empty directory. Choose a new name or open the existing library."
        case .integrityCheckFailed: "Database integrity or foreign-key checks failed. Existing files were preserved."
        case .invalidStoredValue(let field): "Invalid stored value: \(field)."
        case .inconsistentMigrationHistory: "Database schema version and migration history do not agree."
        case .libraryIdentityMismatch: "The manifest and database belong to different libraries."
        case .closed: "The library is closed."
        }
    }
}
