import CoreGraphics
import Foundation
import os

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

/// Notes about originals: header facts and model readings. They can be made again, but for years of photos that takes the
/// better part of a day, so they are kept in the library (its Readings folder), where no cleaning of caches reaches them
/// and a backup takes them along. Up to 1.2.5 they were in ~/Library/Caches: what is there is taken over.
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
        /// Camera pictures that are the same shot as the RAW beside them: not photos of their own, but their time is known.
        var twins: [String: OriginalPhoto]?
        /// The readings here are of upright pictures. Up to 1.2.5 a RAW taken with the camera on its side was read lying down:
        /// in a part without this mark, those are looked for and dropped before any is used (`stand`).
        var upright: Bool? = true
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
    /// Where they were kept before; read, never written.
    private let earlier: URL?
    private let folder: URL
    /// The single file earlier versions kept.
    private let legacyFile: URL
    private var shards: [String: Content]?
    /// Every photo in the order it was taken, kept until a scan finds others: put in order for each outing opened, 296,000 of
    /// them took over half of the three seconds that took.
    private var ordered: [OriginalPhoto]?
    private var dirty: Set<String> = []
    /// Parts to delete at the next save (a top-level folder gone from the originals folder).
    private var removed: Set<String> = []
    private var legacyToRemove = false

    public init(root: URL, directory: URL? = nil, earlier: URL? = nil) {
        self.root = root.standardizedFileURL
        base = directory ?? Self.caches; self.earlier = earlier
        let name = String(ImportCanonical.hash(self.root.path).prefix(24))
        folder = base.appendingPathComponent(name, isDirectory: true)
        legacyFile = base.appendingPathComponent(name + ".json")
    }

    /// The one cache the app keeps for an originals folder, so every page that writes to it writes to the same copy
    /// (two copies saving the same part would undo each other's work).
    public static func shared(root: URL) -> OriginalsCache { Registry.shared.cache(root.standardizedFileURL) }
    /// Told when a library is opened: `shared` keeps its notes in that library from then on.
    public static func keep(in library: URL?) { Registry.shared.keep(in: library.map { LibraryLayout(root: $0).readings }) }
    static var caches: URL { AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/Originals", isDirectory: true) }
    private final class Registry: @unchecked Sendable {
        static let shared = Registry()
        private let lock = NSLock()
        private var home: URL?
        private var caches: [[URL]: OriginalsCache] = [:]
        func keep(in folder: URL?) { lock.lock(); home = folder; lock.unlock() }
        func cache(_ root: URL) -> OriginalsCache {
            lock.lock(); defer { lock.unlock() }
            let base = home ?? OriginalsCache.caches
            if let value = caches[[base, root]] { return value }
            let value = OriginalsCache(root: root, directory: base, earlier: home == nil ? nil : OriginalsCache.caches)
            caches[[base, root]] = value; return value
        }
    }

    /// The part a path belongs to: its top-level folder.
    static func shardName(_ path: String) -> String { path.firstIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    private nonisolated func shardFile(_ name: String, in folder: URL? = nil) -> URL {
        (folder ?? self.folder).appendingPathComponent(String(ImportCanonical.hash("shard:" + name).prefix(24)) + ".json")
    }
    /// A part as it is written now, compressed (a fifth of the size); up to 1.2.5 it was the plain .json.
    private nonisolated func packedFile(_ name: String, in folder: URL? = nil) -> URL { shardFile(name, in: folder).appendingPathExtension("lzfse") }
    /// Several at once: one after another, the 500 parts of twelve years took a second and a half, for which the home page waited.
    private func parts(_ names: [String], in folder: URL? = nil) -> [String: Content] {
        let found = OSAllocatedUnfairLock(initialState: [String: Content]())
        DispatchQueue.concurrentPerform(iterations: names.count) { at in
            autoreleasepool { if let part = part(names[at], in: folder) { found.withLock { $0[names[at]] = part } } }
        }
        return found.withLock { $0 }
    }
    private nonisolated func part(_ name: String, in folder: URL? = nil) -> Content? {
        let decoder = JSONDecoder()
        if let packed = try? Data(contentsOf: packedFile(name, in: folder)), let data = try? (packed as NSData).decompressed(using: .lzfse) as Data,
           let part = try? decoder.decode(Content.self, from: data) { return part }
        return (try? Data(contentsOf: shardFile(name, in: folder))).flatMap { try? decoder.decode(Content.self, from: $0) }
    }
    private func index(in folder: URL) -> Index? { (try? Data(contentsOf: folder.appendingPathComponent("index.json"))).flatMap { try? JSONDecoder().decode(Index.self, from: $0) } }
    private static func split(_ content: Content) -> [String: Content] {
        var result: [String: Content] = [:]
        defer { for name in result.keys { result[name]?.upright = nil } }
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
        if let index = index(in: folder) {
            value = parts(index.shards)
        } else if let before = earlier?.appendingPathComponent(folder.lastPathComponent, isDirectory: true), let index = index(in: before) {
            // Kept in ~/Library/Caches by an earlier version, for this same folder: all of it is taken over as it is.
            value = parts(index.shards, in: before)
            dirty = Set(value.keys)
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
        let items = [base, earlier].compactMap { $0 }.flatMap { (try? fileManager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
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
            result[name] = Content(photos: [:], readings: part.readings, qualities: part.qualities, frames: part.frames, upright: part.upright)
        }
        for item in items where item.standardizedFileURL != folder.standardizedFileURL {
            if item.pathExtension == "json" {
                guard let data = try? Data(contentsOf: item), let old = try? decoder.decode(Content.self, from: data) else { continue }
                for (name, part) in Self.split(old) { take(name, part) }
            } else if let index = index(in: item) {
                for name in index.shards where present(name) { if let part = part(name, in: item) { take(name, part) } }
            }
        }
        return result
    }

    /// Replaces what is known of the photos with what a scan found: each part is rewritten only if it changed.
    /// With `keepingNotes`, what was read and measured of photos not found now is kept, so photos that are back later
    /// (a disk that was away) need not be identified again.
    private func apply(photos found: [OriginalPhoto], twins foundTwins: [OriginalPhoto] = [], within names: Set<String>?, keepingNotes: Bool = false) {
        var value = loaded()
        // Most looks find nothing new: only the parts that differ are put together again.
        var same: [String: Int] = [:], differing = Set<String>()
        for photo in found { let name = Self.shardName(photo.path); if value[name]?.photos[photo.path] == photo { same[name, default: 0] += 1 } else { differing.insert(name) } }
        for (name, part) in value where same[name, default: 0] != part.photos.count { differing.insert(name) }
        var grouped: [String: [String: OriginalPhoto]] = [:]
        for photo in found { let name = Self.shardName(photo.path); if differing.contains(name) { grouped[name, default: [:]][photo.path] = photo } }
        let twins = Dictionary(grouping: foundTwins) { Self.shardName($0.path) }.mapValues { Dictionary($0.map { ($0.path, $0) }) { a, _ in a } }
        for name in Set(value.keys).union(grouped.keys) where names.map({ $0.contains(name) }) ?? true {
            var part = value[name] ?? Content()
            let photos = differing.contains(name) ? grouped[name] ?? [:] : part.photos
            func keeps(_ path: String) -> Bool { keepingNotes || photos[path] != nil }
            let readings = part.readings.filter { keeps($0.key) }, qualities = part.qualities?.filter { keeps($0.key) }
            let frames = part.frames?.filter { keeps($0.key) }
            guard photos != part.photos || twins[name] != part.twins || readings.count != part.readings.count || qualities?.count != part.qualities?.count
                    || frames?.count != part.frames?.count else { continue }
            if photos != part.photos { ordered = nil }
            part.photos = photos; part.twins = twins[name]; part.readings = readings; part.qualities = qualities; part.frames = frames
            if photos.isEmpty && readings.isEmpty { value[name] = nil; removed.insert(name); dirty.remove(name) } else { value[name] = part; dirty.insert(name) }
        }
        shards = value
    }

    public func photos() -> [OriginalPhoto] {
        if let ordered { return ordered }
        let value = loaded().values.flatMap(\.photos.values).sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
        ordered = value; return value
    }

    /// Looks through the whole folder. `progress` says how many files have been gone through, a few times a second, also when
    /// another look has to end first. With `joining`, one already under way will do: it is the folder's first reading that is
    /// waited for, not photos added since.
    @discardableResult
    public func rescan(joining: Bool = false, progress: (@Sendable (Int) -> Void)? = nil) async throws -> [OriginalPhoto] {
        wasStopped = false
        return try await read(quietly: false, joining: joining, progress: progress).photos
    }

    /// A look nobody asked for (the app opened, or came to the front): returns whether photos were added, changed or
    /// taken away since the last one. A folder that is not there, or reads as empty when it held photos, may only be a
    /// disk that is away: what is known of it stays as it was.
    public func look() async -> Bool { (try? await read(quietly: true, progress: nil).changed) ?? false }

    /// Whether the folder was looked through since the app opened: until then, holding no photos means "never read".
    public private(set) var wasRead = false
    /// Somebody stopped the reading of the folder: it goes on only when asked to (`rescan`), from where it was.
    public private(set) var wasStopped = false
    /// Nothing is known of the folder yet and nobody stopped its first reading: whoever needs its photos has it read.
    public var awaitsReading: Bool { !wasRead && !wasStopped && photos().isEmpty }
    /// Stops the look under way, and those waiting for it. What was read is kept for the next one.
    public func stopReading() {
        wasStopped = true
        for pass in passes { pass.task.cancel() }
        scan?.cancel()
    }

    /// Looks go one after another: one that began earlier must not put its older list over a newer one. The first here is
    /// under way, the second (there is one at most) sees everything whoever asks meanwhile wants seen.
    private struct Pass { let id = UUID(); let quietly: Bool; let task: Task<(photos: [OriginalPhoto], changed: Bool), Error> }
    private var passes: [Pass] = []
    private var scan: Task<(photos: [OriginalPhoto], twins: [OriginalPhoto]), Error>?
    private let watch = Watch()
    private func read(quietly: Bool, joining: Bool = false, progress: (@Sendable (Int) -> Void)?) async throws -> (photos: [OriginalPhoto], changed: Bool) {
        let watcher = progress.map(watch.add)
        defer { if let watcher { watch.remove(watcher) } }
        // A stopped one still winding down is no answer to anybody.
        let open = passes.filter { !$0.task.isCancelled && (quietly || !$0.quietly) }
        if let pass = joining ? open.first : open.first(where: { $0.id != passes.first?.id }) { return try await pass.task.value }
        let before = passes.last?.task
        let pass = Pass(quietly: quietly, task: Task {
            _ = await before?.result
            try Task.checkCancellation()
            return try await look(quietly: quietly)
        })
        passes.append(pass)
        defer { passes.removeAll { $0.id == pass.id } }
        return try await pass.task.value
    }
    private func look(quietly: Bool) async throws -> (photos: [OriginalPhoto], changed: Bool) {
        let parts = loaded(), root = root, watch = watch, folder = folder
        // A folder that is gone enumerates as empty, which would throw away everything read of its photos.
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw CocoaError(.fileReadNoSuchFile) }
        let task = Task.detached(priority: .utility) {
            let notes = ScanNotes(folder), left = notes.read()
            defer { notes.close() }
            return try OriginalScanner.look(root, known: { path in
                let part = parts[Self.shardName(path)]
                return part?.photos[path] ?? part?.twins?[path] ?? left[path]
            }, progress: watch.report, keep: notes.add)
        }
        scan = task
        defer { scan = nil }
        let (found, twins) = try await task.value
        wasRead = true
        if quietly, found.isEmpty { return ([], false) }
        let changed = found.count != parts.values.reduce(0) { $0 + $1.photos.count } || found.contains { parts[Self.shardName($0.path)]?.photos[$0.path] != $0 }
        apply(photos: found, twins: twins, within: nil, keepingNotes: quietly); try save()
        // In the order they were taken, as `photos` gives them.
        ordered = found
        ScanNotes(folder).remove()
        return (found, changed)
    }

    /// Everyone waiting for a look hears how far it has got, some five times a second.
    private final class Watch: @unchecked Sendable {
        private let lock = NSLock()
        private var watchers: [UUID: @Sendable (Int) -> Void] = [:], last = Date.distantPast
        func add(_ watcher: @escaping @Sendable (Int) -> Void) -> UUID { let id = UUID(); lock.lock(); watchers[id] = watcher; lock.unlock(); return id }
        func remove(_ id: UUID) { lock.lock(); watchers[id] = nil; lock.unlock() }
        @Sendable func report(_ count: Int) {
            lock.lock()
            let now = Date(), due = now.timeIntervalSince(last) >= 0.2, all = due ? Array(watchers.values) : []
            if due { last = now }
            lock.unlock()
            for watcher in all { watcher(count) }
        }
    }
    /// The files a look had to open, written down as it goes (a line each) and gone once it is through: the first reading of
    /// years of photos takes minutes, and one that was stopped or cut short goes on from here. Used by one look at a time.
    private final class ScanNotes: @unchecked Sendable {
        private let file: URL
        private var handle: FileHandle?, waiting = Data(), count = 0
        private let encoder = JSONEncoder()
        init(_ folder: URL) { file = folder.appendingPathComponent("unfinished.jsonl") }
        func read() -> [String: OriginalPhoto] {
            guard let data = try? Data(contentsOf: file) else { return [:] }
            let decoder = JSONDecoder()
            var result: [String: OriginalPhoto] = [:]
            // The last line may have been cut short.
            for line in data.split(separator: 0x0A) { if let photo = try? decoder.decode(OriginalPhoto.self, from: line) { result[photo.path] = photo } }
            return result
        }
        func add(_ photo: OriginalPhoto) {
            guard let line = try? encoder.encode(photo) else { return }
            waiting.append(line); waiting.append(0x0A); count += 1
            if count % 500 == 0 { write() }
        }
        private func write() {
            guard !waiting.isEmpty else { return }
            if handle == nil {
                let fileManager = FileManager.default
                try? fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fileManager.fileExists(atPath: file.path) { fileManager.createFile(atPath: file.path, contents: nil) }
                handle = try? FileHandle(forWritingTo: file); _ = try? handle?.seekToEnd()
                // After a line cut short, a new one.
                try? handle?.write(contentsOf: Data([0x0A]))
            }
            try? handle?.write(contentsOf: waiting); waiting = Data()
        }
        /// A few files are read again sooner than written down; more than that is worth keeping.
        func close() { if count >= 50 { write() }; try? handle?.close(); handle = nil }
        func remove() { try? FileManager.default.removeItem(at: file) }
    }

    /// Reads only these folders again. What is known about other folders stays, so one cache can serve many of them.
    @discardableResult
    public func rescan(folders: [URL]) async throws -> [OriginalPhoto] {
        let all = Dictionary(loaded().values.flatMap(\.photos), uniquingKeysWith: { a, _ in a })
        var kept = all, found: [OriginalPhoto] = []
        var twins = Dictionary(loaded().values.flatMap { $0.twins ?? [:] }, uniquingKeysWith: { a, _ in a })
        for folder in folders {
            let base = folder.standardizedFileURL.path, top = root.path.hasSuffix("/") ? root.path : root.path + "/"
            guard base.hasPrefix(top) || base + "/" == top else { continue }
            let prefix = String(base.dropFirst(top.count)), lead = prefix.isEmpty ? "" : prefix + "/"
            let known = Dictionary(kept.merging(twins) { a, _ in a }.filter { $0.key.hasPrefix(lead) }.map { (String($0.key.dropFirst(lead.count)), $0.value.moved(to: String($0.key.dropFirst(lead.count)))) },
                                   uniquingKeysWith: { a, _ in a })
            let scanned = try await Task.detached(priority: .utility) { try OriginalScanner.look(folder, known: { known[$0] }) }.value
            kept = kept.filter { !$0.key.hasPrefix(lead) }; twins = twins.filter { !$0.key.hasPrefix(lead) }
            for twin in scanned.twins { let moved = twin.moved(to: lead + twin.path); twins[moved.path] = moved }
            for photo in scanned.photos { let moved = photo.moved(to: lead + photo.path); kept[moved.path] = moved; found.append(moved) }
        }
        let touched = Set(all.keys.map(Self.shardName)).union(kept.keys.map(Self.shardName))
        apply(photos: Array(kept.values), twins: Array(twins.values), within: touched); try save()
        return found
    }

    /// Whether a note is of the file as it is now: the same size, written at the same time. A RAW file copied to another disk
    /// or Mac may carry the day it was copied; no program rewrites one to the very same size, so its size will do.
    private static func isOf(_ path: String, size: Int64, modified: Double, now: (size: Int64, modified: Double)) -> Bool {
        size == now.size && (modified == now.modified || OriginalScanner.rawExtensions.contains((path as NSString).pathExtension.lowercased()))
    }

    /// Drops what an earlier version read of RAW files that have to be turned to be looked at: its places are in a picture
    /// lying down, and so was the bird the model was shown. They are read again when their outing is opened. Asked of each
    /// file once, part by part; a part whose files are away is asked again later.
    private func stand(_ names: Set<String>) {
        var value = loaded(), done = false
        for name in names {
            guard var part = value[name], part.upright != true else { continue }
            let paths = part.readings.keys.filter { OriginalScanner.rawExtensions.contains(($0 as NSString).pathExtension.lowercased()) }, root = root
            var turns = [Int?](repeating: nil, count: paths.count)
            turns.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let buffer = buffer
                DispatchQueue.concurrentPerform(iterations: paths.count) { index in autoreleasepool { buffer[index] = BirdIdentifier.turn(of: root.appendingPathComponent(paths[index])) } }
            }
            guard paths.isEmpty || turns.contains(where: { $0 != nil }) else { continue }
            for (path, turn) in zip(paths, turns) where turn ?? 1 != 1 { part.readings[path] = nil; part.qualities?[path] = nil; part.frames?[path] = nil }
            part.upright = true; value[name] = part; dirty.insert(name); done = true
        }
        guard done else { return }
        shards = value; try? save()
    }

    /// Readings that still describe the file on disk and were made by this model, looked at in this way ("weights|way"). Where
    /// a person said where to look, the way the app looks by itself does not matter.
    public func readings(_ photos: [OriginalPhoto], model: String) -> [String: BirdPhotoReading] {
        readings(photos) { $0.model == model || $0.reading.isPointed && Self.weights($0.model) == Self.weights(model) }
    }
    /// Those the same model made when the app looked in another way. They still say where the bird is and stand until the
    /// photo is read again.
    public func earlierReadings(_ photos: [OriginalPhoto], model: String) -> [String: BirdPhotoReading] {
        readings(photos) { $0.model != model && !$0.reading.isPointed && Self.weights($0.model) == Self.weights(model) }
    }
    private static func weights(_ model: String) -> Substring { model.prefix { $0 != "|" } }
    private func readings(_ photos: [OriginalPhoto], where fits: (Entry) -> Bool) -> [String: BirdPhotoReading] {
        stand(Set(photos.map { Self.shardName($0.id) }))
        let stored = loaded()
        return Dictionary(uniqueKeysWithValues: photos.compactMap { photo in
            guard let entry = stored[Self.shardName(photo.id)]?.readings[photo.id], fits(entry),
                  Self.isOf(photo.id, size: entry.fileSize, modified: entry.modified, now: (photo.fileSize, photo.modified)) else { return nil }
            return (photo.id, entry.reading)
        })
    }

    public func record(_ reading: BirdPhotoReading, for photo: OriginalPhoto, model: String) {
        stand([Self.shardName(photo.id)])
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
                  Self.isOf(photo.id, size: entry.fileSize, modified: entry.modified, now: (photo.fileSize, photo.modified)) else { continue }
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
        // Drawn by a person: nothing is looked for.
        if let entry = part?.readings[path], let box = entry.reading.place, box == area, let facts = facts(path, in: part),
           Self.isOf(path, size: entry.fileSize, modified: entry.modified, now: facts) { return .some(BirdPhotoReading.bird(in: box)) }
        guard let entry = part?.frames?[path], entry.area == area, entry.version == Self.frameVersion, let facts = facts(path, in: part),
              Self.isOf(path, size: entry.fileSize, modified: entry.modified, now: facts) else { return nil }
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
    public func coverHints(paths: [String]) async -> [String: OriginalCoverHint] {
        // A part at a time, so that an outing opened meanwhile does not wait for all of them.
        for name in Set(paths.map(Self.shardName)) { stand([name]); await Task.yield() }
        let value = loaded()
        var result: [String: OriginalCoverHint] = [:]
        for path in paths {
            var hint = OriginalCoverHint()
            let part = value[Self.shardName(path)]
            if let reading = part?.readings[path]?.reading, reading.imageSize.width > 0, reading.imageSize.height > 0,
               let area = reading.areas.max(by: { ($0.scores.map(\.value).max() ?? 0) < ($1.scores.map(\.value).max() ?? 0) }) {
                let size = reading.imageSize, place = reading.place ?? area.region
                hint.subject = CGRect(x: place.minX / size.width, y: place.minY / size.height, width: place.width / size.width, height: place.height / size.height)
                hint.confidence = area.scores.map(\.value).max().map(Double.init)
                hint.area = place; hint.size = size
                if let found = frame(path: path, area: place) {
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
        for name in dirty {
            guard let part = shards[name] else { continue }
            try (encoder.encode(part) as NSData).compressed(using: .lzfse).write(to: packedFile(name), options: .atomic)
            try? fileManager.removeItem(at: shardFile(name))
        }
        for name in removed { for file in [packedFile(name), shardFile(name)] { try? fileManager.removeItem(at: file) } }
        try encoder.encode(Index(root: root.path, shards: shards.keys.sorted())).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        dirty = []; removed = []
        if legacyToRemove { try? fileManager.removeItem(at: legacyFile); legacyToRemove = false }
    }
}
