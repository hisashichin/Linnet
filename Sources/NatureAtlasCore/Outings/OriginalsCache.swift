import CoreGraphics
import Foundation

/// What the originals cache knows that helps show an original in the atlas: the bird's place (fractions) and a score.
public struct OriginalCoverHint: Equatable, Sendable {
    public var subject: CGRect?
    /// The same place in pixels of the picture the model read, for looking for the bird itself in it.
    public var area: CGRect?
    /// The bird itself, as fractions of the picture: nil when not looked for yet, `.some(nil)` when looked for and not found.
    public var frame: CGRect??
    /// The size in pixels of the picture the model read (the preview inside a RAW), which `area` belongs to.
    public var size: CGSize?
    /// The auto-rating measure of the photo, when it was measured.
    public var score: Double?
    /// How sure the model was of the species in that area (0–1): a clear bird scores high.
    public var confidence: Double?
    public init(subject: CGRect? = nil, score: Double? = nil, confidence: Double? = nil) { self.subject = subject; self.score = score; self.confidence = confidence }
}

/// Rebuildable notes about originals: header facts and model readings. Lives outside the library and the photo folder.
///
/// Kept in one folder per originals folder (named after its path), one small file per top-level folder in it (an
/// originals folder usually holds a folder a day), so identifying a day's photos rewrites that day's file only, not
/// everything ever read. Paths inside are relative to the originals folder, so when the originals folder moves (another
/// disk, a new name) what was read is found again by folder name and checked photo by photo (size and modification
/// time), instead of identifying thousands of photos again. A cache written as one file by earlier versions is split on
/// opening.
public actor OriginalsCache {
    struct Content: Codable {
        var photos: [String: OriginalPhoto] = [:]
        var readings: [String: Entry] = [:]
        /// Optional so caches written before it existed still open with their readings.
        var qualities: [String: QualityEntry]?
        /// Where the bird itself is in each photo looked at closely; absent in caches written before it existed.
        var frames: [String: FrameEntry]?
    }
    struct Entry: Codable { let fileSize: Int64; let modified: Double; let model: String; let reading: BirdPhotoReading }
    /// A nil quality records that the photo was looked at and no bird could be measured, so it is not tried again.
    struct QualityEntry: Codable { let fileSize: Int64; let modified: Double; let version: String; let area: CGRect; let quality: BirdPhotoQuality? }
    /// The bird's outline near `area` (the place it was read in); a nil frame records that none was found there.
    /// `version` is the way the bird was looked for (`frameVersion`); one found another way is looked for again.
    struct FrameEntry: Codable { let fileSize: Int64; let modified: Double; let area: CGRect; let frame: CGRect?; var version: String? }
    static let frameVersion = "4"
    /// Which originals folder a cache folder belongs to, and its parts (top-level folder names; "" for files at the top).
    struct Index: Codable { var root: String; var shards: [String] }

    public nonisolated let root: URL
    private let base: URL
    private let folder: URL
    /// The single file earlier versions kept.
    private let legacyFile: URL
    private var shards: [String: Content]?
    private var dirty: Set<String> = []
    /// Parts to delete at the next save (a top-level folder gone from the originals folder).
    private var removed: Set<String> = []
    private var legacyToRemove = false

    public init(root: URL, directory: URL? = nil) {
        self.root = root.standardizedFileURL
        base = directory ?? AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/Originals", isDirectory: true)
        let name = String(ImportCanonical.hash(self.root.path).prefix(24))
        folder = base.appendingPathComponent(name, isDirectory: true)
        legacyFile = base.appendingPathComponent(name + ".json")
    }

    /// The one cache the app keeps for an originals folder, so every page that writes to it writes to the same copy
    /// (two copies saving the same part would undo each other's work).
    public static func shared(root: URL) -> OriginalsCache { Registry.shared.cache(root.standardizedFileURL) }
    private final class Registry: @unchecked Sendable {
        static let shared = Registry()
        private let lock = NSLock()
        private var caches: [URL: OriginalsCache] = [:]
        func cache(_ root: URL) -> OriginalsCache {
            lock.lock(); defer { lock.unlock() }
            if let value = caches[root] { return value }
            let value = OriginalsCache(root: root); caches[root] = value; return value
        }
    }

    /// The part a path belongs to: its top-level folder.
    static func shardName(_ path: String) -> String { path.firstIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    private func shardFile(_ name: String, in folder: URL? = nil) -> URL {
        (folder ?? self.folder).appendingPathComponent(String(ImportCanonical.hash("shard:" + name).prefix(24)) + ".json")
    }
    private static func split(_ content: Content) -> [String: Content] {
        var result: [String: Content] = [:]
        for (path, photo) in content.photos { result[shardName(path), default: Content()].photos[path] = photo }
        for (path, entry) in content.readings { result[shardName(path), default: Content()].readings[path] = entry }
        for (path, entry) in content.qualities ?? [:] {
            var shard = result[shardName(path), default: Content()]
            shard.qualities = (shard.qualities ?? [:]).merging([path: entry]) { $1 }
            result[shardName(path)] = shard
        }
        for (path, entry) in content.frames ?? [:] {
            var shard = result[shardName(path), default: Content()]
            shard.frames = (shard.frames ?? [:]).merging([path: entry]) { $1 }
            result[shardName(path)] = shard
        }
        return result
    }

    private func loaded() -> [String: Content] {
        if let shards { return shards }
        let decoder = JSONDecoder()
        var value: [String: Content] = [:]
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")), let index = try? decoder.decode(Index.self, from: data) {
            for name in index.shards {
                if let data = try? Data(contentsOf: shardFile(name)), let part = try? decoder.decode(Content.self, from: data) { value[name] = part }
            }
        } else if let data = try? Data(contentsOf: legacyFile), let old = try? decoder.decode(Content.self, from: data) {
            // Written as one file by an earlier version: split, and the old file goes once the parts are saved.
            value = Self.split(old); dirty = Set(value.keys); legacyToRemove = true
        } else {
            // Nothing for this place: the originals folder may have moved. Readings of folders found here again are
            // taken over (each checked against its file before use); the photos themselves are read afresh.
            value = adopted(); dirty = Set(value.keys)
        }
        shards = value; return value
    }

    /// Readings and measurements kept for other originals folders whose top-level folders exist here too.
    private func adopted() -> [String: Content] {
        let fileManager = FileManager.default, decoder = JSONDecoder()
        guard let items = try? fileManager.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return [:] }
        var here: [String: Bool] = [:]
        func present(_ name: String) -> Bool {
            if let known = here[name] { return known }
            var isDirectory: ObjCBool = false
            let value = !name.isEmpty && fileManager.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDirectory) && isDirectory.boolValue
            here[name] = value; return value
        }
        var result: [String: Content] = [:]
        // A folder found in several old caches (moved more than once, or read under two names) takes the one that read
        // the most of it.
        func take(_ name: String, _ part: Content) {
            guard present(name), !part.readings.isEmpty || !(part.qualities ?? [:]).isEmpty,
                  part.readings.count > result[name]?.readings.count ?? -1 else { return }
            result[name] = Content(photos: [:], readings: part.readings, qualities: part.qualities, frames: part.frames)
        }
        for item in items where item.standardizedFileURL != folder.standardizedFileURL {
            if item.pathExtension == "json" {
                guard let data = try? Data(contentsOf: item), let old = try? decoder.decode(Content.self, from: data) else { continue }
                for (name, part) in Self.split(old) { take(name, part) }
            } else if let data = try? Data(contentsOf: item.appendingPathComponent("index.json")), let index = try? decoder.decode(Index.self, from: data) {
                for name in index.shards where present(name) {
                    if let data = try? Data(contentsOf: shardFile(name, in: item)), let part = try? decoder.decode(Content.self, from: data) { take(name, part) }
                }
            }
        }
        return result
    }

    /// Replaces what is known of the photos with what a scan found: each part is rewritten only if it changed.
    private func apply(photos found: [OriginalPhoto], within names: Set<String>?) {
        var value = loaded()
        var grouped: [String: [String: OriginalPhoto]] = [:]
        for photo in found { grouped[Self.shardName(photo.path), default: [:]][photo.path] = photo }
        for name in Set(value.keys).union(grouped.keys) where names.map({ $0.contains(name) }) ?? true {
            var part = value[name] ?? Content()
            let photos = grouped[name] ?? [:]
            let readings = part.readings.filter { photos[$0.key] != nil }, qualities = part.qualities?.filter { photos[$0.key] != nil }
            let frames = part.frames?.filter { photos[$0.key] != nil }
            guard photos != part.photos || readings.count != part.readings.count || qualities?.count != part.qualities?.count
                    || frames?.count != part.frames?.count else { continue }
            part.photos = photos; part.readings = readings; part.qualities = qualities; part.frames = frames
            if photos.isEmpty && readings.isEmpty { value[name] = nil; removed.insert(name); dirty.remove(name) } else { value[name] = part; dirty.insert(name) }
        }
        shards = value
    }

    public func photos() -> [OriginalPhoto] {
        loaded().values.flatMap(\.photos.values).sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
    }

    @discardableResult
    public func rescan(progress: (@Sendable (Int) -> Void)? = nil) async throws -> [OriginalPhoto] {
        let known = Dictionary(loaded().values.flatMap(\.photos), uniquingKeysWith: { a, _ in a }), root = root
        let found = try await Task.detached(priority: .utility) { try OriginalScanner.scan(root, known: known, progress: progress) }.value
        apply(photos: found, within: nil); try save()
        return found
    }

    /// Reads only these folders again. What is known about other folders stays, so one cache can serve many of them.
    @discardableResult
    public func rescan(folders: [URL]) async throws -> [OriginalPhoto] {
        let all = Dictionary(loaded().values.flatMap(\.photos), uniquingKeysWith: { a, _ in a })
        var kept = all, found: [OriginalPhoto] = []
        for folder in folders {
            let base = folder.standardizedFileURL.path, top = root.path.hasSuffix("/") ? root.path : root.path + "/"
            guard base.hasPrefix(top) || base + "/" == top else { continue }
            let prefix = String(base.dropFirst(top.count)), lead = prefix.isEmpty ? "" : prefix + "/"
            let known = Dictionary(kept.filter { $0.key.hasPrefix(lead) }.map { (String($0.key.dropFirst(lead.count)), $0.value.moved(to: String($0.key.dropFirst(lead.count)))) },
                                   uniquingKeysWith: { a, _ in a })
            let scanned = try await Task.detached(priority: .utility) { try OriginalScanner.scan(folder, known: known) }.value
            kept = kept.filter { !$0.key.hasPrefix(lead) }
            for photo in scanned { let moved = photo.moved(to: lead + photo.path); kept[moved.path] = moved; found.append(moved) }
        }
        let touched = Set(all.keys.map(Self.shardName)).union(kept.keys.map(Self.shardName))
        apply(photos: Array(kept.values), within: touched); try save()
        return found
    }

    /// Readings that still describe the file on disk and were made by this model.
    public func readings(_ photos: [OriginalPhoto], model: String) -> [String: BirdPhotoReading] {
        let stored = loaded()
        return Dictionary(uniqueKeysWithValues: photos.compactMap { photo in
            guard let entry = stored[Self.shardName(photo.id)]?.readings[photo.id], entry.model == model, entry.fileSize == photo.fileSize, entry.modified == photo.modified else { return nil }
            return (photo.id, entry.reading)
        })
    }

    public func record(_ reading: BirdPhotoReading, for photo: OriginalPhoto, model: String) {
        var value = loaded(), name = Self.shardName(photo.id)
        value[name, default: Content()].readings[photo.id] = Entry(fileSize: photo.fileSize, modified: photo.modified, model: model, reading: reading)
        shards = value; dirty.insert(name); removed.remove(name)
    }

    /// Measurements that still describe the file on disk, the area the bird is now judged in, and this way of measuring.
    /// A photo that is absent still needs measuring; a photo mapped to nil was measured without finding a bird.
    public func qualities(_ photos: [OriginalPhoto], areas: [String: CGRect]) -> [String: BirdPhotoQuality?] {
        let stored = loaded()
        var result: [String: BirdPhotoQuality?] = [:]
        for photo in photos {
            guard let entry = stored[Self.shardName(photo.id)]?.qualities?[photo.id], let area = areas[photo.id], entry.version == AutoRating.version, entry.area == area,
                  entry.fileSize == photo.fileSize, entry.modified == photo.modified else { continue }
            result[photo.id] = .some(entry.quality)
        }
        return result
    }

    public func record(_ quality: BirdPhotoQuality?, area: CGRect, for photo: OriginalPhoto) {
        var value = loaded(), name = Self.shardName(photo.id)
        var part = value[name, default: Content()]
        part.qualities = (part.qualities ?? [:]).merging([photo.id: QualityEntry(fileSize: photo.fileSize, modified: photo.modified, version: AutoRating.version, area: area, quality: quality)]) { $1 }
        value[name] = part; shards = value; dirty.insert(name); removed.remove(name)
    }

    /// The file facts a note about `path` must match: the photo as last scanned, else the reading made of it.
    private func facts(_ path: String, in part: Content?) -> (size: Int64, modified: Double)? {
        if let photo = part?.photos[path] { return (photo.fileSize, photo.modified) }
        return part?.readings[path].map { ($0.fileSize, $0.modified) }
    }

    /// Where the bird itself was found near `area`, when it was looked for there and the file has not changed since:
    /// nil when not looked for yet, `.some(nil)` when looked for and not found.
    public func frame(path: String, area: CGRect) -> CGRect?? {
        let part = loaded()[Self.shardName(path)]
        guard let entry = part?.frames?[path], entry.area == area, entry.version == Self.frameVersion, let facts = facts(path, in: part),
              entry.fileSize == facts.size, entry.modified == facts.modified else { return nil }
        return .some(entry.frame)
    }

    public func record(frame: CGRect?, area: CGRect, path: String) {
        var value = loaded(), name = Self.shardName(path)
        guard let facts = facts(path, in: value[name]) else { return }
        var part = value[name, default: Content()]
        part.frames = (part.frames ?? [:]).merging([path: FrameEntry(fileSize: facts.size, modified: facts.modified, area: area, frame: frame, version: Self.frameVersion)]) { $1 }
        value[name] = part; shards = value; dirty.insert(name); removed.remove(name)
    }

    /// For choosing and framing an original shown in the atlas: where the identification desk found the bird (the area
    /// it scored highest, as a fraction of the picture) and how good the photo of it is (the auto-rating measure). Read
    /// from whatever is kept, whichever model or version made it; a path with neither is absent.
    public func coverHints(paths: [String]) -> [String: OriginalCoverHint] {
        let value = loaded()
        var result: [String: OriginalCoverHint] = [:]
        for path in paths {
            var hint = OriginalCoverHint()
            let part = value[Self.shardName(path)]
            if let reading = part?.readings[path]?.reading, reading.imageSize.width > 0, reading.imageSize.height > 0,
               let area = reading.areas.max(by: { ($0.scores.map(\.value).max() ?? 0) < ($1.scores.map(\.value).max() ?? 0) }) {
                let size = reading.imageSize
                hint.subject = CGRect(x: area.region.minX / size.width, y: area.region.minY / size.height, width: area.region.width / size.width, height: area.region.height / size.height)
                hint.confidence = area.scores.map(\.value).max().map(Double.init)
                hint.area = area.region; hint.size = size
                if let found = frame(path: path, area: area.region) {
                    hint.frame = .some(found.map { CGRect(x: $0.minX / size.width, y: $0.minY / size.height, width: $0.width / size.width, height: $0.height / size.height) })
                }
            }
            if let entry = part?.qualities?[path], let quality = entry.quality { hint.score = quality.score }
            if hint.subject != nil || hint.score != nil { result[path] = hint }
        }
        return result
    }

    /// Writes the parts that changed since the last save, and the index.
    public func save() throws {
        guard let shards, !dirty.isEmpty || !removed.isEmpty || legacyToRemove else { return }
        let fileManager = FileManager.default, encoder = JSONEncoder()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in dirty { if let part = shards[name] { try encoder.encode(part).write(to: shardFile(name), options: .atomic) } }
        for name in removed { try? fileManager.removeItem(at: shardFile(name)) }
        try encoder.encode(Index(root: root.path, shards: shards.keys.sorted())).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        dirty = []; removed = []
        if legacyToRemove { try? fileManager.removeItem(at: legacyFile); legacyToRemove = false }
    }
}
