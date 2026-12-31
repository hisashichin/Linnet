import Foundation

/// A camera's memory card, in the Mac's slot or in a reader. That it is there, its name and that a camera has used it are known
/// without reading it: the first time an app looks into something taken out of a reader, macOS asks the person's leave.
public struct MemoryCard: Identifiable, Hashable, Sendable {
    /// Of this card as it is formatted now.
    public let id: String
    public let root: URL
    /// As its camera named it ("NIKON Z 9", "EOS_DIGITAL"); empty where it has no name.
    public let name: String

    public init(id: String, root: URL, name: String) { self.id = id; self.root = root; self.name = name }
    /// Nil for anything that is no card.
    public init?(at root: URL) {
        guard Self.isCard(root) else { return nil }
        let values = try? root.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeNameKey])
        self.init(id: values?.volumeUUIDString ?? root.path, root: root, name: (values?.volumeName ?? root.lastPathComponent).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    /// Those in the Mac now.
    public static func connected() -> [MemoryCard] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsRemovableKey], options: [.skipHiddenVolumes]) ?? []).compactMap { MemoryCard(at: $0) }
    }
    /// Media taken out of a reader, with the folder every camera makes at its top. A hard disk or SSD holding the copy of a
    /// card is no removable medium, and is a disk like any other.
    static func isCard(_ root: URL) -> Bool {
        guard root.path != "/", (try? root.resourceValues(forKeys: [.volumeIsRemovableKey]).volumeIsRemovable) == true else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("DCIM").path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// One photo on it: the RAW and the camera's JPEG or HEIF of one name together.
    public struct Shot: Hashable, Sendable {
        public struct File: Hashable, Sendable {
            public let name: String, size: Int64
            /// Seconds since 1970; the moment it was taken, by the camera's clock.
            public let modified: Double
            public init(name: String, size: Int64, modified: Double) { self.name = name; self.size = size; self.modified = modified }
        }
        public var files: [File]
        public init(files: [File]) { self.files = files }
    }
    /// Its photos by name, size and date alone, none of them opened, so that a full card takes a second. Throws where the person does not let it be read.
    public func shots() throws -> [Shot] {
        let top = root.appendingPathComponent("DCIM", isDirectory: true), keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        _ = try FileManager.default.contentsOfDirectory(atPath: top.path)
        var shots: [String: Shot] = [:]
        let walker = FileManager.default.enumerator(at: top, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = walker?.nextObject() as? URL {
            try Task.checkCancellation()
            let kind = url.pathExtension.lowercased()
            guard OriginalScanner.rawExtensions.contains(kind) || OriginalScanner.cameraExtensions.contains(kind),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true, let size = values.fileSize, size > 0 else { continue }
            shots[url.deletingPathExtension().path.lowercased(), default: Shot(files: [])].files.append(.init(name: url.lastPathComponent, size: Int64(size), modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        return Array(shots.values)
    }

    public struct Count: Equatable, Sendable {
        public let new: Int, already: Int
        public init(new: Int, already: Int) { self.new = new; self.already = already }
    }
    /// How many of them are in the originals folder by now, or among the finished photos in `works`, in whichever of the folders
    /// there. `known`, what was read of the originals before, only adds when they were taken. What is added is still compared in full.
    public static func count(_ shots: [Shot], in root: URL?, works: URL? = nil, known: [OriginalPhoto] = []) -> Count {
        let sizes = Set(shots.flatMap(\.files).map(\.size))
        func files(_ folder: URL?) -> [OriginalsOnDisk.File] { folder.map { OriginalsOnDisk($0, sizes: sizes).bySize.values.flatMap { $0 } } ?? [] }
        let originals = files(root), there = originals + files(works), paths = Set(originals.map(\.path))
        let taken = Dictionary(known.compactMap { photo in paths.contains(photo.path) ? photo.capturedAt.flatMap(CaptureClock.seconds).map { (photo.path, Double($0)) } : nil }) { a, _ in a }
        return count(shots, among: there, taken: taken)
    }
    static func count(_ shots: [Shot], among there: [OriginalsOnDisk.File], taken: [String: Double]) -> Count {
        let named = NamedSizes(there), sized = Dictionary(grouping: there.indices) { there[$0].size }
        var used: Set<Int> = [], rest: [[Shot.File]] = [], already = 0
        for shot in shots {
            // Known by its RAW, as when it is added.
            let raws = shot.files.filter { OriginalScanner.rawExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }, files = raws.isEmpty ? shot.files : raws
            // Of the same day too: a camera starts its numbers again after 9999, and an uncompressed RAW is always as large as
            // the last. A day and a half, as the card's times are the camera's, in whatever time zone the Mac is now; either
            // time will do, as some disks do not keep a file's own.
            let place = files.lazy.compactMap { file in named.positions(file.name, file.size).first { index in
                [there[index].modified, taken[there[index].path]].contains { $0.map { abs($0 - file.modified) < 36 * 3600 } == true }
            } }.first
            if let place { used.insert(place); already += 1 } else { rest.append(files) }
        }
        // Under a name the person gave it: as large, and of the same moment. One photo there stands for one on the card; one of
        // the camera's own names with another number is the next of a burst, not this one.
        func form(_ name: String) -> String { String(name.lowercased().map { $0.isNumber ? "0" : $0 }) }
        for files in rest {
            guard let place = files.lazy.compactMap({ file in sized[file.size]?.first {
                abs(there[$0].modified - file.modified) <= 2 && !used.contains($0) && form(there[$0].name) != form(file.name)
            } }).first else { continue }
            used.insert(place); already += 1
        }
        return Count(new: shots.count - already, already: already)
    }
}
