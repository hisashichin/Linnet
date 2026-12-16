import Foundation
@testable import NatureAtlasCore

/// Two members and four cameras for the tests that need someone to own records. Every library had them once, put there by
/// the app; a new library is now empty.
extension ConfigurationRepository {
    static func seedFamily(_ database: SQLiteConnection, manifest: LibraryManifest) throws {
        try seedIfNeeded(database, manifest: manifest)
        try database.transaction {
            guard try database.query("SELECT id FROM persons LIMIT 1").isEmpty else { return }
            let timestamp = RecordTimestamp.encode(Date())
            let device = manifest.originDeviceID.uuidString
            for (id, name, code) in [
                ("10000000-0000-4000-8000-000000000001", "Helen Clark", "HC"),
                ("10000000-0000-4000-8000-000000000002", "Wendy Cole", "WC")
            ] {
                try database.execute("""
                    INSERT INTO persons (id, display_name, photographer_code, created_at, updated_at, origin_device_id)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, [.text(id), .text(name), .text(code), .text(timestamp), .text(timestamp), .text(device)])
            }
            let cameras = [
                ("20000000-0000-4000-8000-000000000001", "Nikon Z8", "Nikon", "Z8", "Z8", "NIKON CORPORATION", "NIKON Z 8"),
                ("20000000-0000-4000-8000-000000000002", "Nikon Zf", "Nikon", "Zf", "ZF", "NIKON CORPORATION", "NIKON Z f"),
                ("20000000-0000-4000-8000-000000000003", "iPhone 18 Pro", "Apple", "iPhone 18 Pro", "IP18P", "Apple", "iPhone 18 Pro"),
                ("20000000-0000-4000-8000-000000000004", "iPhone 15 Pro", "Apple", "iPhone 15 Pro", "IP15P", "Apple", "iPhone 15 Pro")
            ]
            for (id, name, make, model, code, aliasMake, aliasModel) in cameras {
                try database.execute("""
                    INSERT INTO camera_devices (id, display_name, manufacturer, model, code, created_at, updated_at, origin_device_id)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.text(id), .text(name), .text(make), .text(model), .text(code), .text(timestamp), .text(timestamp), .text(device)])
                try database.execute("""
                    INSERT INTO camera_aliases (id, camera_device_id, raw_make, raw_model, normalized_make,
                    normalized_model, created_at, updated_at, origin_device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.text(UUID().uuidString), .text(id), .text(aliasMake), .text(aliasModel),
                          .text(CameraIdentity.normalize(aliasMake)), .text(CameraIdentity.normalize(aliasModel)),
                          .text(timestamp), .text(timestamp), .text(device)])
            }
        }
    }
}

extension LibraryStore {
    /// Opens the library, giving a new one the two members and four cameras first.
    static func openWithFamily(root: URL, mode: LibraryOpenMode = .openOrCreate) async throws -> LibraryStore {
        let layout = LibraryLayout(root: root)
        guard mode != .existing, !FileManager.default.fileExists(atPath: layout.manifest.path) else { return try await open(root: root, mode: mode) }
        let manifest = try layout.prepare(mode: mode)
        let database = try SQLiteConnection(url: layout.database)
        try SchemaMigrator.migrate(database)
        try ConfigurationRepository.seedFamily(database, manifest: manifest)
        try database.close()
        return try await open(root: root, mode: .existing)
    }
}
