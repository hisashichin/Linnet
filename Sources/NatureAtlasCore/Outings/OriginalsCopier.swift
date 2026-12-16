import Foundation
import ImageIO

/// Photos dropped on the app (or chosen with 添加原片… / 添加成片…), sorted by what they are: camera RAW files with the
/// camera's own JPEG/HEIF of the same name, the camera's own JPEG/HEIF on their own, edited pictures, and anything else.
public struct DroppedPhotos: Sendable, Equatable {
    /// RAW files, and camera pictures of the same name beside one (the same shot).
    public var raws: [URL] = []
    public var pairs: [URL] = []
    /// The camera's own JPEG/HEIF with no RAW beside them.
    public var cameraPictures: [URL] = []
    /// Pictures in a works format that an editing program made, or that name no camera.
    public var editedPictures: [URL] = []
    /// Files that are no photo the app keeps, and their kinds (csv, txt, ...), to say what was left out.
    public var others = 0
    public var otherKinds: [String] = []
    public var originals: [URL] { raws + pairs }
    public init() {}

    public static func sort(_ sources: [URL]) -> DroppedPhotos {
        var files: [URL] = []
        for source in sources {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let walker = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let url = walker?.nextObject() as? URL {
                    if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(url) }
                }
            } else { files.append(source) }
        }
        var sorted = DroppedPhotos()
        let raws = files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }
        let rawStems = Set(raws.map { $0.deletingPathExtension().path.lowercased() })
        sorted.raws = raws
        for file in files where !OriginalScanner.rawExtensions.contains(file.pathExtension.lowercased()) {
            let kind = file.pathExtension.lowercased()
            if OriginalsCopier.sidecarExtensions.contains(kind) { continue } // Sidecars go with their RAW.
            if OriginalScanner.cameraExtensions.contains(kind), OriginalScanner.isCameraPicture(file) {
                if rawStems.contains(file.deletingPathExtension().path.lowercased()) { sorted.pairs.append(file) } else { sorted.cameraPictures.append(file) }
            } else if WorkFormats.extensions.contains(kind) {
                sorted.editedPictures.append(file)
            } else {
                sorted.others += 1
                let label = kind.isEmpty ? "无扩展名" : "." + kind
                if !sorted.otherKinds.contains(label) { sorted.otherKinds.append(label) }
            }
        }
        return sorted
    }
}

/// Where originals would go in an originals folder (one folder per day they were taken) and what copying did.
public struct OriginalsCopyPlan: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public let source: URL
        /// The day folder and the name the copy gets there (the source's own, numbered when that name is taken).
        public let folder: String
        public let name: String
        public let size: Int64
        /// The edit settings beside a RAW (Lightroom's .xmp, and the .acr newer Lightroom writes), copied with it under
        /// the matching name and never changed.
        public let sidecars: [URL]
        /// The photo names no shooting time, so its folder is the file's own date.
        public let undated: Bool
        public init(source: URL, folder: String, name: String, size: Int64, sidecars: [URL] = [], undated: Bool = false) {
            self.source = source; self.folder = folder; self.name = name; self.size = size; self.sidecars = sidecars; self.undated = undated
        }
    }
    public var items: [Item] = []
    /// Sidecars whose RAW is in the folder already without them (an earlier copy could not bring them): copied on their
    /// own, beside it and under its name.
    public var sidecars: [Item] = []
    /// Already in the originals folder: the same content in its day folder, under its own name or the number it was given.
    public var alreadyIn = 0
    /// Nothing to copy.
    public var isEmpty: Bool { items.isEmpty && sidecars.isEmpty }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.size } }
    public var folders: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]; items.forEach { counts[$0.folder, default: 0] += 1 }
        return counts.keys.sorted().map { ($0, counts[$0]!) }
    }
    public init() {}
    public static func == (a: Self, b: Self) -> Bool { a.items == b.items && a.sidecars == b.sidecars && a.alreadyIn == b.alreadyIn }
}

/// What copying a plan did.
public struct OriginalsCopyResult: Sendable, Equatable {
    /// The photos copied, as planned.
    public var items: [OriginalsCopyPlan.Item] = []
    /// The names of photos that could not be copied.
    public var failed: [String] = []
    /// Sidecars brought to RAW files already there, by name.
    public var sidecarsBrought: [String] = []
    /// Sidecars that could not be copied, by the name they would have had; the next plan has them again.
    public var sidecarsFailed: [String] = []
    public var stopped = false
    public var copied: Int { items.count }
    public init() {}
}

public struct OriginalsCopyProgress: Sendable, Equatable {
    public let done: Int
    public let total: Int
    public let bytesDone: Int64
    public let bytesTotal: Int64
    public let current: String
}

/// Copies originals into a person's originals folder (原片总目录), by the day they were taken; the originals themselves
/// and their names are left as they are. Nothing in the folder is overwritten or changed.
public enum OriginalsCopier {
    /// Without a folder yet (none chosen) the day folders are still worked out; nothing counts as already there.
    ///
    /// A RAW, the camera's JPEG/HEIF of the same name and their sidecars are one shot and travel as one group: into the
    /// same day folder (the first shooting day any of them names), and when any of them meets a different file of its
    /// name there (or a sidecar of that name with no RAW of its own, which would be taken for this RAW's), the whole group
    /// takes the next free number together (`DSC_0001 2.NEF`, `DSC_0001 2.JPG`, `DSC_0001 2.xmp`), so a JPEG never sits
    /// beside another shot's RAW.
    ///
    /// A group already there, under its own name or a number it was given before, is counted as already in, and only what
    /// it lacks is copied, under that same name. It is known by its RAW: a camera JPEG or a sidecar changed since in the
    /// folder is the same shot's, and is left as it is.
    public static func plan(_ files: [URL], into root: URL?, today: Date = Date()) -> OriginalsCopyPlan {
        var plan = OriginalsCopyPlan()
        let fileManager = FileManager.default
        /// What this plan puts in each day folder, by lowercased name, and where it comes from.
        var planned: [String: [String: URL]] = [:]
        /// The files each day folder holds, read once.
        var listings: [String: [String]] = [:]
        var order: [String] = [], groups: [String: [URL]] = [:]
        for file in files {
            let key = file.deletingPathExtension().path.lowercased()
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(file)
        }
        for key in order {
            // RAW first, so its day and its sidecars lead.
            let members = groups[key]!.sorted { isRaw($0) && !isRaw($1) }
            let days = members.compactMap(captureDay)
            let day = days.first ?? dayFormatter.string(from: (try? members[0].resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? today)
            let folder = root?.appendingPathComponent(day, isDirectory: true)
            let stem = members[0].deletingPathExtension().lastPathComponent
            func exists(_ name: String) -> Bool { folder.map { fileManager.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false }
            func free(_ name: String) -> Bool { !exists(name) && planned[day]?[name.lowercased()] == nil }
            func name(_ file: URL, _ base: String) -> String { base + "." + file.pathExtension }
            /// The same file is already there under this name, or planned to be: same size, then same content.
            func same(_ file: URL, as name: String) -> Bool {
                guard let existing = exists(name) ? folder?.appendingPathComponent(name) : planned[day]?[name.lowercased()],
                      let values = try? existing.resourceValues(forKeys: [.fileSizeKey]),
                      Int64(values.fileSize ?? -1) == Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2),
                      let a = try? JPEGInspector.digest(existing).hash else { return false }
                return a == (try? JPEGInspector.digest(file).hash)
            }
            let raw = members.first(where: isRaw)
            /// Every member is free under this name, and no sidecar waits there that belongs to another shot.
            func open(_ base: String) -> Bool {
                members.allSatisfy { free(name($0, base)) } && (raw == nil || !sidecarExtensions.contains { exists(base + "." + $0) })
            }
            /// The group is there under this name, whole or in part.
            func holds(_ base: String) -> Bool {
                if let raw, same(raw, as: name(raw, base)) { return true }
                guard raw.map({ free(name($0, base)) && !sidecarExtensions.contains { exists(base + "." + $0) } }) ?? true else { return false }
                let states = members.filter { $0 != raw }.map { (free: free(name($0, base)), same: same($0, as: name($0, base))) }
                return states.contains { $0.same } && states.allSatisfy { $0.free || $0.same }
            }
            if listings[day] == nil { listings[day] = folder.flatMap { try? fileManager.contentsOfDirectory(atPath: $0.path) } ?? [] }
            let numbered = Set((listings[day]! + (planned[day].map { Array($0.keys) } ?? [])).compactMap { number(of: $0, stem: stem) }).sorted()
            let home = ([stem] + numbered.map { "\(stem) \($0)" }).first(where: holds)
            let base: String
            if let home { base = home } else if open(stem) { base = stem } else {
                var next = 2
                while !open("\(stem) \(next)") { next += 1 }
                base = "\(stem) \(next)"
            }
            for file in members {
                let target = name(file, base)
                if home != nil, !free(target) {
                    plan.alreadyIn += 1
                    guard isRaw(file) else { continue }
                    for sidecar in sidecars(of: file) {
                        let beside = base + "." + sidecar.pathExtension.lowercased()
                        guard free(beside) else { continue }
                        planned[day, default: [:]][beside.lowercased()] = sidecar
                        plan.sidecars.append(.init(source: sidecar, folder: day, name: beside, size: size(sidecar), undated: days.isEmpty))
                    }
                    continue
                }
                planned[day, default: [:]][target.lowercased()] = file
                let beside = isRaw(file) ? sidecars(of: file) : []
                for sidecar in beside { planned[day]![(base + "." + sidecar.pathExtension).lowercased()] = sidecar }
                plan.items.append(.init(source: file, folder: day, name: target, size: size(file), sidecars: beside, undated: days.isEmpty))
            }
        }
        return plan
    }
    private static func size(_ file: URL) -> Int64 { Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    /// 2 for "DSC_0001 2.NEF" with the stem DSC_0001; nil for any other name.
    private static func number(of name: String, stem: String) -> Int? {
        let base = (name as NSString).deletingPathExtension.lowercased(), lead = stem.lowercased() + " "
        return base.hasPrefix(lead) ? Int(base.dropFirst(lead.count)).flatMap { $0 > 1 ? $0 : nil } : nil
    }
    static func isRaw(_ file: URL) -> Bool { OriginalScanner.rawExtensions.contains(file.pathExtension.lowercased()) }

    /// Copies the plan's files, checking each copy's size; stops between files when asked. A copy gets its name only once it
    /// is whole, and never takes the place of a file that came to stand there meanwhile.
    public static func copy(_ plan: OriginalsCopyPlan, into root: URL, progress: (@Sendable (OriginalsCopyProgress) -> Void)? = nil,
                            isCancelled: @Sendable () -> Bool = { false }) -> OriginalsCopyResult {
        var result = OriginalsCopyResult(), bytes: Int64 = 0
        for (index, item) in plan.items.enumerated() {
            if isCancelled() { result.stopped = true; return result }
            progress?(OriginalsCopyProgress(done: index, total: plan.items.count, bytesDone: bytes, bytesTotal: plan.bytes, current: item.folder + "/" + item.name))
            let folder = root.appendingPathComponent(item.folder, isDirectory: true)
            do { try place(item.source, at: folder.appendingPathComponent(item.name), size: item.size) } catch { result.failed.append(item.name); continue }
            result.items.append(item); bytes += item.size
            // The photo is there whatever becomes of its settings; they are said apart, and the next time brings them.
            for sidecar in item.sidecars {
                let name = (item.name as NSString).deletingPathExtension + "." + sidecar.pathExtension.lowercased()
                do { try place(sidecar, at: folder.appendingPathComponent(name)) } catch { result.sidecarsFailed.append(name) }
            }
        }
        for item in plan.sidecars {
            if isCancelled() { result.stopped = true; return result }
            do { try place(item.source, at: root.appendingPathComponent(item.folder, isDirectory: true).appendingPathComponent(item.name)); result.sidecarsBrought.append(item.name) }
            catch { result.sidecarsFailed.append(item.name) }
        }
        progress?(OriginalsCopyProgress(done: plan.items.count, total: plan.items.count, bytesDone: bytes, bytesTotal: plan.bytes, current: ""))
        return result
    }

    /// One file copied under a hidden name of its own and then given its name, which fails when the name is taken. Only
    /// the hidden file is ever removed.
    private static func place(_ source: URL, at target: URL, size expected: Int64? = nil) throws {
        let fileManager = FileManager.default, folder = target.deletingLastPathComponent()
        guard fileManager.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(".atlas-" + UUID().uuidString + ".part")
        defer { try? fileManager.removeItem(at: part) }
        try fileManager.copyItem(at: source, to: part)
        // A photo protected in the camera comes as a locked file, which cannot be renamed: locked again once in place.
        let locked = (try? fileManager.attributesOfItem(atPath: part.path)[.immutable] as? Bool) == true
        if locked { try fileManager.setAttributes([.immutable: false], ofItemAtPath: part.path) }
        guard expected == nil || size(part) == expected else { throw CocoaError(.fileWriteUnknown) }
        try fileManager.moveItem(at: part, to: target)
        if locked { try? fileManager.setAttributes([.immutable: true], ofItemAtPath: target.path) }
    }

    /// The sidecar kinds that travel with a RAW.
    public static let sidecarExtensions: Set<String> = ["xmp", "acr"]
    static func sidecars(of raw: URL) -> [URL] {
        let stem = raw.deletingPathExtension().lastPathComponent.lowercased()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: raw.deletingLastPathComponent().path)) ?? []
        return names.filter { ($0 as NSString).deletingPathExtension.lowercased() == stem && sidecarExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { raw.deletingLastPathComponent().appendingPathComponent($0) }
    }

    /// The day a photo was taken (the camera's wall clock), read from its metadata without decoding the picture.
    static func captureDay(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String, text.count == 19 else { return nil }
        let day = String(text.prefix(10)).replacingOccurrences(of: ":", with: "-")
        return day.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil && day != "0000-00-00" ? day : nil
    }
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"; return formatter
    }()
}
