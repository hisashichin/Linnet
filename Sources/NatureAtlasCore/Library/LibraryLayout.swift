import Foundation

public enum LibraryOpenMode: Sendable { case openOrCreate, existing, create }

/// Where the app keeps its caches: ~/Library/Caches, unless NATURE_ATLAS_CACHES_PATH (an absolute path) is set at
/// launch. The independent-audit copy sets it so its caches never mix with the everyday app's; unset, nothing changes.
public enum AtlasCaches {
    public static var root: URL {
        if let path = ProcessInfo.processInfo.environment["NATURE_ATLAS_CACHES_PATH"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
}

public struct LibraryLayout: Sendable {
    public let root: URL
    public var database: URL { root.appendingPathComponent("atlas.sqlite") }
    public var photos: URL { root.appendingPathComponent("Photos", isDirectory: true) }
    public var thumbnails: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    public var importLogs: URL { root.appendingPathComponent("ImportLogs", isDirectory: true) }
    /// What was read of the originals (`OriginalsCache`); made when first needed.
    public var readings: URL { root.appendingPathComponent("Readings", isDirectory: true) }
    public var manifest: URL { root.appendingPathComponent("manifest.json") }

    public init(root: URL) { self.root = root.standardizedFileURL }

    public static func defaultRoot(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                            appropriateFor: nil, create: false)
            .appendingPathComponent("NatureAtlasStudio", isDirectory: true)
    }

    func prepare(mode: LibraryOpenMode = .openOrCreate, fileManager: FileManager = .default) throws -> LibraryManifest {
        if mode == .existing {
            guard fileManager.fileExists(atPath: root.path), fileManager.fileExists(atPath: manifest.path) else { throw LibraryError.missingManifest }
        }
        if mode == .create, fileManager.fileExists(atPath: root.path) {
            let contents = try fileManager.contentsOfDirectory(atPath: root.path).filter { $0 != ".DS_Store" }
            guard contents.isEmpty else { throw LibraryError.libraryAlreadyExists }
        }
        try ensureDirectory(root, fileManager: fileManager)
        let result: LibraryManifest
        if fileManager.fileExists(atPath: manifest.path) {
            try ensureRegularFile(manifest)
            result = try JSONDecoder.libraryDecoder.decode(LibraryManifest.self, from: Data(contentsOf: manifest))
            guard result.formatVersion == LibraryManifest.currentFormatVersion else {
                throw LibraryError.unsupportedManifestVersion(result.formatVersion)
            }
            guard fileManager.fileExists(atPath: database.path) else { throw LibraryError.missingDatabase }
        } else {
            let contents = try fileManager.contentsOfDirectory(atPath: root.path).filter { $0 != ".DS_Store" }
            guard contents.isEmpty else { throw LibraryError.missingManifest }
            result = LibraryManifest()
            let temporary = root.appendingPathComponent(".manifest-\(UUID().uuidString).tmp")
            defer { try? fileManager.removeItem(at: temporary) }
            try JSONEncoder.libraryEncoder.encode(result).write(to: temporary, options: .withoutOverwriting)
            try fileManager.moveItem(at: temporary, to: manifest)
        }
        for directory in [photos, thumbnails, importLogs] {
            try ensureDirectory(directory, fileManager: fileManager)
        }
        for url in [database, URL(fileURLWithPath: database.path + "-wal"), URL(fileURLWithPath: database.path + "-shm")] {
            if fileManager.fileExists(atPath: url.path) { try ensureRegularFile(url) }
        }
        return result
    }

    private func ensureDirectory(_ url: URL, fileManager: FileManager) throws {
        if fileManager.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw LibraryError.unsafeLibraryDirectory(url.path)
            }
        } else {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func ensureRegularFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw LibraryError.unsafeLibraryDirectory(url.path)
        }
    }
}

public struct LibraryManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1
    public let formatVersion: Int
    public let libraryID: UUID
    public let originDeviceID: UUID
    public let createdAt: Date

    init() {
        formatVersion = Self.currentFormatVersion
        libraryID = UUID()
        originDeviceID = UUID()
        createdAt = Date()
    }
}

private extension JSONEncoder {
    static var libraryEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var libraryDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
