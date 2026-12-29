import Foundation

/// A failed selection keeps the previous library alive. Switching never moves or replaces it.
public actor LibraryWorkspace {
    private var active: LibraryStore?
    private var activeRoot: URL?
    private var switching = false

    public init() {}

    public func activate(root: URL, mode: LibraryOpenMode) async throws -> LibrarySnapshot {
        guard !switching else { throw AtlasDataError.operationInProgress }
        if mode != .create, activeRoot == root.standardizedFileURL, let active { return try await active.snapshot() }
        switching = true
        defer { switching = false }
        let candidate = try await LibraryStore.open(root: root, mode: mode)
        do {
            let snapshot = try await candidate.snapshot()
            let health = try await candidate.checkHealth()
            guard health.isHealthy else { throw LibraryError.integrityCheckFailed }
            // Reviews kept from before splits were settled by their source; never a reason not to open.
            _ = try? await candidate.settleSplitsNamedBySource()
            try await active?.close()
            active = candidate
            activeRoot = snapshot.root
            return snapshot
        } catch {
            try? await candidate.close()
            throw error
        }
    }

    public func library() throws -> LibraryStore {
        guard !switching else { throw AtlasDataError.operationInProgress }
        guard let active else { throw LibraryError.closed }
        return active
    }

    public func close() async throws {
        guard !switching else { throw AtlasDataError.operationInProgress }
        switching = true
        defer { switching = false }
        try await active?.close()
        active = nil; activeRoot = nil
    }
}
