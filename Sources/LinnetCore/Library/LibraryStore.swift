import Foundation

public struct LibrarySnapshot: Sendable {
    public let root: URL
    public let manifest: LibraryManifest
    public let schemaVersion: Int
    public let people: [Person]
    public let cameras: [CameraDevice]
    public let aliases: [CameraAlias]
    public let inventory: ArchiveInventory
}

public struct LibraryHealth: Sendable {
    public let checkedAt: Date
    public let integrityMessages: [String]
    public let foreignKeyViolationCount: Int
    public var isHealthy: Bool { integrityMessages == ["ok"] && foreignKeyViolationCount == 0 }
}

public actor LibraryStore {
    let layout: LibraryLayout
    var isImportingPhotos = false
    let manifest: LibraryManifest
    private var database: SQLiteConnection?
    var taxonomyPlans: [UUID: PreparedTaxonomyPlan] = [:]
    var lifeDexPreviews: [UUID: PreparedLifeDexPreview] = [:]
    /// The evidence read for the atlas, which follows the library's changes (see `lifeDexEvidence`); one for each set of
    /// members asked for, the latest first.
    var lifeDexEvidenceReads: [LifeDexEvidenceRead] = []
    var taxonomyReferenceCache: [EBirdTaxonomyReference]?
    /// Where the finished photos were taken, by photo (see `outingWorks`).
    var workPositions: [UUID: WorkPosition] = [:]
    /// The originals whose time was put right, by member; read again after any of them changes.
    var correctedReads: [UUID: CorrectedOriginals] = [:]
    /// Each person's works folder (成片文件夹) on this Mac; set by the app, which keeps them with the originals folders.
    var worksFolders: [UUID: URL] = [:]
    /// How often each person's works folder was changed since the library was opened: a look begun before a change is
    /// out of date even when the same folder has been chosen again meanwhile.
    var worksFolderChanges: [UUID: Int] = [:]

    public init(root: URL, mode: LibraryOpenMode = .openOrCreate) throws {
        let layout = LibraryLayout(root: root)
        let manifest = try layout.prepare(mode: mode)
        let database = try SQLiteConnection(url: layout.database)
        let version = try database.query("PRAGMA user_version").first?.integer("user_version") ?? 0
        // A copy of the database precedes any schema change (a failed copy leaves the old schema intact); a schema change
        // touches no work, so the works are not copied (a full copy beside the library was made each time before).
        // New empty libraries need none.
        if version > 0 && version < SchemaMigrator.currentVersion {
            _ = try Self.snapshotDatabase(database, root: layout.root, kind: "before-v\(SchemaMigrator.currentVersion)")
        }
        try SchemaMigrator.migrate(database)
        _ = try database.query("PRAGMA journal_mode = WAL")
        try ConfigurationRepository.seedIfNeeded(database, manifest: manifest)
        self.layout = layout
        self.manifest = manifest
        self.database = database
    }

    /// Initialization performs disk I/O; explicitly keep it off the UI actor.
    public static func open(root: URL, mode: LibraryOpenMode = .openOrCreate) async throws -> LibraryStore {
        try await Task.detached(priority: .userInitiated) { try LibraryStore(root: root, mode: mode) }.value
    }

    public func snapshotIdentity() -> UUID { manifest.libraryID }

    public func snapshot() throws -> LibrarySnapshot {
        let database = try connection()
        return try LibrarySnapshot(root: layout.root, manifest: manifest,
                                   schemaVersion: Int(database.query("PRAGMA user_version").first?.integer("user_version") ?? 0),
                                   people: ConfigurationRepository.people(database),
                                   cameras: ConfigurationRepository.cameras(database),
                                   aliases: ConfigurationRepository.aliases(database), inventory: ArchiveRepository.inventory(database))
    }

    public func camera(matchingMake make: String?, model: String?) throws -> CameraDevice? {
        guard let make, let model, !make.isEmpty, !model.isEmpty else { return nil }
        let database = try connection()
        let aliases = try ConfigurationRepository.aliases(database)
        guard let alias = aliases.first(where: {
            $0.normalizedMake == CameraIdentity.normalize(make) && $0.normalizedModel == CameraIdentity.normalize(model)
        }) else { return nil }
        return try ConfigurationRepository.cameras(database).first { $0.id == alias.cameraDeviceID && $0.isActive }
    }

    public func checkHealth() throws -> LibraryHealth {
        let database = try connection()
        return try LibraryHealth(checkedAt: Date(),
                                 integrityMessages: database.query("PRAGMA quick_check").map { try $0.string("quick_check") },
                                 foreignKeyViolationCount: database.query("PRAGMA foreign_key_check").count)
    }

    public func close() throws {
        guard !isImportingPhotos else { throw PhotoImportError.busy }
        try database?.close()
        database = nil
    }

    /// Changes whenever anything is written to the library, and only then: what was read before is still current while it
    /// stays the same. All writes go through this store's one connection.
    public func changeStamp() throws -> Int64 { try connection().totalChanges }
    /// The same for some of its tables; another connection's writes, and any not reported (`SQLiteChangeLog`), count as
    /// changes to all of them.
    public func changeStamp(of tables: [String]) throws -> [Int64] {
        let db = try connection()
        return try [db.log.last(in: tables), db.totalChanges - db.log.last, db.query("PRAGMA data_version").first?.integer("data_version") ?? 0]
    }

    func connection() throws -> SQLiteConnection {
        guard let database else { throw LibraryError.closed }
        return database
    }
}
