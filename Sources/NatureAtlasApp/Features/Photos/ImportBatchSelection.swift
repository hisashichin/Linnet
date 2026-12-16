import Foundation

enum ImportBatchSelection {
    private struct Log: Decodable { let batchID: String; let items: [Item] }
    private struct Item: Decodable { let sha256: String; let status: String }

    /// Duplicate rows have no destination path. Resolve their existing photos using the exported content hashes.
    static func duplicateHashes(root: URL, batchID: UUID) throws -> Set<String> {
        let directory = root.appendingPathComponent("ImportLogs", isDirectory: true)
        let canonicalRoot = root.resolvingSymlinksInPath().path + "/"
        guard directory.resolvingSymlinksInPath().path.hasPrefix(canonicalRoot) else { throw CocoaError(.fileReadNoPermission) }
        var hashes = Set<String>()
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey])
            where url.lastPathComponent.hasPrefix(batchID.uuidString + "-") && url.pathExtension == "json" {
            let properties = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
            guard properties.isSymbolicLink != true, (properties.fileSize ?? Int.max) <= 20_000_000 else { continue }
            let log = try JSONDecoder().decode(Log.self, from: Data(contentsOf: url))
            guard log.batchID == batchID.uuidString else { continue }
            hashes.formUnion(log.items.filter { $0.status == "duplicate" && $0.sha256.count == 64 && $0.sha256.allSatisfy(\.isHexDigit) }.map(\.sha256))
        }
        return hashes
    }
}
