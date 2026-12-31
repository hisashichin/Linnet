import Foundation
import ImageIO

/// Photos dropped on the app (or chosen with 添加原片… / 添加成片…), sorted by what they are: camera RAW files with the
/// camera's own JPEG/HEIF of the same name and time, the camera's own JPEG/HEIF on their own, edited pictures, and anything else.
public struct DroppedPhotos: Sendable, Equatable {
    /// RAW files, and camera pictures of the same name and time beside one (the same shot).
    public var raws: [URL] = []
    public var pairs: [URL] = []
    /// The camera's own JPEG/HEIF with no RAW beside them.
    public var cameraPictures: [URL] = []
    /// Pictures in a works format that an editing program made, or that name no camera.
    public var editedPictures: [URL] = []
    /// Shots the app cannot take, though someone would miss them on an emptied card: RAW kinds macOS does not read
    /// (Sigma's .x3f, OM System's high-resolution .ori, ...), videos, and photo files with nothing in them.
    public var unsupported: [URL] = []
    public var videos: [URL] = []
    public var empty: [URL] = []
    /// All of those, in that order.
    public var leftOut: [URL] { unsupported + videos + empty }
    /// Files that are no photo or video, and their kinds (csv, txt, ...), to say what was left out.
    public var others = 0
    public var otherKinds: [String] = []
    public var originals: [URL] { raws + pairs }
    public init() {}

    static let unsupportedRawExtensions: Set<String> = ["x3f", "ori", "gpr", "mrw", "mef", "kdc", "dcr", "dcs", "cap", "eip", "bay", "rwz", "lri", "insp"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "avi", "mts", "m2ts", "mxf", "nev", "crm", "r3d", "braw", "insv", "3gp", "mpg", "mpeg", "wmv", "mkv"]

    /// `isCancelled`: what came of it is not wanted any more, and it ends where it is.
    public static func sort(_ sources: [URL], isCancelled: @Sendable () -> Bool = { false }) -> DroppedPhotos {
        var files: [URL] = []
        for source in sources {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let walker = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while !isCancelled(), let url = walker?.nextObject() as? URL {
                    if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(url) }
                }
            } else { files.append(source) }
        }
        var sorted = DroppedPhotos()
        let photoKinds = OriginalScanner.rawExtensions.union(OriginalScanner.cameraExtensions).union(WorkFormats.extensions)
        sorted.empty = files.filter { photoKinds.contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 0 }
        let nothing = Set(sorted.empty)
        files.removeAll(where: nothing.contains)
        let raws = files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }
        let rawsByStem = Dictionary(grouping: raws) { $0.deletingPathExtension().path.lowercased() }
        sorted.raws = raws
        for file in files where !OriginalScanner.rawExtensions.contains(file.pathExtension.lowercased()) {
            if isCancelled() { break }
            let kind = file.pathExtension.lowercased()
            if OriginalsCopier.sidecarExtensions.contains(kind) { continue } // Sidecars go with their RAW.
            if OriginalScanner.cameraExtensions.contains(kind), OriginalScanner.isCameraPicture(file) {
                let beside = rawsByStem[file.deletingPathExtension().path.lowercased()] ?? [], time = beside.isEmpty ? nil : OriginalsCopier.captureTime(file)
                if beside.contains(where: { OriginalScanner.isSameShot(OriginalsCopier.captureTime($0), time) }) { sorted.pairs.append(file) } else { sorted.cameraPictures.append(file) }
            } else if WorkFormats.extensions.contains(kind) {
                sorted.editedPictures.append(file)
            } else if unsupportedRawExtensions.contains(kind) {
                sorted.unsupported.append(file)
            } else if videoExtensions.contains(kind) {
                sorted.videos.append(file)
            } else {
                sorted.others += 1
                let label = kind.isEmpty ? L("无扩展名") : "." + kind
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
        /// What its camera's clock is put right to, when it is; the folder is that day's.
        public let corrected: String?
        public init(source: URL, folder: String, name: String, size: Int64, sidecars: [URL] = [], undated: Bool = false, corrected: String? = nil) {
            self.source = source; self.folder = folder; self.name = name; self.size = size; self.sidecars = sidecars; self.undated = undated; self.corrected = corrected
        }
    }
    /// What the files say of when and with what they were taken; reading a card again takes a while.
    public var facts: [URL: ShotFacts] = [:]
    public var items: [Item] = []
    /// Sidecars whose RAW is in the folder already without them (an earlier copy could not bring them): copied on their
    /// own, beside it and under its name.
    public var sidecars: [Item] = []
    /// Where they lie in the originals folder already; comparing them again takes a while.
    public var found = OriginalsFound()
    /// Camera pictures left where they are: their RAW lies in a folder of the person's own, without them, and nothing is
    /// put in there.
    public var withoutRaw: [URL] = []
    /// Already in the originals folder: the same content in its day folder, under its own name or the number it was given,
    /// or in any other folder there, under any name.
    public var alreadyIn: Int { present.count }
    /// Those: each with the name it has there, and the sidecars beside its source.
    public var present: [Item] = []
    /// Nothing to copy.
    public var isEmpty: Bool { items.isEmpty && sidecars.isEmpty }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.size } }
    public var folders: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]; items.forEach { counts[$0.folder, default: 0] += 1 }
        return counts.keys.sorted().map { ($0, counts[$0]!) }
    }
    public init() {}
    public static func == (a: Self, b: Self) -> Bool { a.items == b.items && a.sidecars == b.sidecars && a.present == b.present }
}

/// A photo that could not be copied: the file it was to come from, the name it was to get, and what was in the way.
public struct PhotoCopyFailure: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// The disk of the photo folder is full.
        case noSpace
        /// The file is not there any more: the card or disk was taken out.
        case sourceGone
        /// The file cannot be read.
        case unreadable
        /// The photo folder cannot be written to (or its disk is gone).
        case folderNotWritable
        /// Another file came to stand under its name meanwhile.
        case nameTaken
        case other
    }
    public let source: URL
    public let name: String
    public let reason: Reason
    public init(source: URL, name: String, reason: Reason) { self.source = source; self.name = name; self.reason = reason }

    static func reason(_ error: Error, source: URL, folder: URL) -> Reason {
        let fileManager = FileManager.default
        var codes: [Int32] = [], next: NSError? = error as NSError, cocoa: [Int] = []
        while let current = next {
            if current.domain == NSPOSIXErrorDomain { codes.append(Int32(current.code)) }
            if current.domain == NSCocoaErrorDomain { cocoa.append(current.code) }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        if codes.contains(ENOSPC) || codes.contains(EDQUOT) || cocoa.contains(CocoaError.fileWriteOutOfSpace.rawValue) { return .noSpace }
        if !fileManager.fileExists(atPath: source.path) { return .sourceGone }
        if !fileManager.isReadableFile(atPath: source.path) { return .unreadable }
        if cocoa.contains(CocoaError.fileWriteFileExists.rawValue) || codes.contains(EEXIST) { return .nameTaken }
        if !fileManager.isWritableFile(atPath: folder.path) { return .folderNotWritable }
        return codes.contains(EIO) || cocoa.contains(CocoaError.fileReadCorruptFile.rawValue) ? .unreadable : .other
    }
}

/// What copying a plan did.
public struct OriginalsCopyResult: Sendable, Equatable {
    /// The photos copied, as planned.
    public var items: [OriginalsCopyPlan.Item] = []
    /// The photos that could not be copied, and why.
    public var failures: [PhotoCopyFailure] = []
    /// Their names.
    public var failed: [String] { failures.map(\.name) }
    /// Sidecars brought to RAW files already there, by name.
    public var sidecarsBrought: [String] = []
    /// Sidecars that could not be copied, by the name they would have had; the next plan has them again.
    public var sidecarsFailed: [String] = []
    public var stopped = false
    /// Moving: the photos brought in whose source is gone from where it was, and those of the ones already there.
    public var sourcesGone: [URL] = []
    public var presentGone: [URL] = []
    /// Whether any of them went to a Trash (rather than change their place), where they still take room.
    public var usedTrash = false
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

/// Copies or moves originals into a person's originals folder (原片文件夹), by the day they were taken; their content and
/// names are left as they are. Nothing in the folder is overwritten or changed.
public enum OriginalsCopier {
    /// Without a folder yet (none chosen) the day folders are still worked out; nothing counts as already there.
    ///
    /// A RAW, the camera's JPEG/HEIF of the same name and time and their sidecars are one shot and travel as one group: into the
    /// same day folder (the first shooting day any of them names), and when any of them meets a different file of its
    /// name there (or a sidecar of that name with no RAW of its own, which would be taken for this RAW's), the whole group
    /// takes the next free number together (`DSC_0001 2.NEF`, `DSC_0001 2.JPG`, `DSC_0001 2.xmp`), so a JPEG never sits
    /// beside another shot's RAW. A phone's picture that shares a RAW's name was taken at another time: a shot of its own.
    ///
    /// A group already there, under its own name or a number it was given before, is counted as already in, and only what
    /// it lacks is copied, under that same name. It is known by its RAW: a camera JPEG or a sidecar changed since in the
    /// folder is the same shot's, and is left as it is.
    ///
    /// So is one whose RAW lies anywhere else in the originals folder: the folders may be the person's own. A sidecar it
    /// lacks is brought there, as the app writes stars there too, but no picture (`withoutRaw`).
    ///
    /// A shot whose camera's clock is put right (`corrections`) goes to the day it was really taken; one that is there already,
    /// in the folder of the day its camera said, stays in it.
    ///
    /// `known` and `found` are what an earlier plan read of the same files; `progress` says how many of those that may be
    /// there already were compared. `isCancelled`: the plan is not wanted any more, and is left as it is.
    public static func plan(_ files: [URL], into root: URL?, corrections: CaptureCorrections? = nil, known: [URL: ShotFacts] = [:], found: OriginalsFound = .init(),
                            today: Date = Date(), progress: (@Sendable (Int, Int) -> Void)? = nil, isCancelled: @Sendable () -> Bool = { false }) -> OriginalsCopyPlan {
        var plan = OriginalsCopyPlan(), found = found
        if let root {
            let raws = Set(files.filter(isRaw).map { $0.deletingPathExtension().path.lowercased() })
            found.look(for: files.filter { isRaw($0) || !raws.contains($0.deletingPathExtension().path.lowercased()) }, in: root, progress: progress, isCancelled: isCancelled)
        }
        let fileManager = FileManager.default
        /// What this plan puts in each day folder, by lowercased name, and where it comes from.
        var planned: [String: [String: URL]] = [:]
        /// The files each day folder holds, read once.
        var listings: [String: [String]] = [:]
        /// The numbers names among both were given ("DSC_0001 2.NEF"), by day folder and lowercased stem: looked for among
        /// all of a day's names for every photo, they took most of the time of a large card.
        var numbers: [String: [String: Set<Int>]] = [:]
        func note(_ name: String, _ day: String) { if let (stem, number) = number(in: name) { numbers[day, default: [:]][stem, default: []].insert(number) } }
        func put(_ name: String, _ day: String, _ source: URL) { planned[day, default: [:]][name.lowercased()] = source; note(name, day) }
        /// The photos among both, by day folder and lowercased name without the extension.
        var named: [String: [String: [URL]]] = [:]
        func isPhoto(_ url: URL) -> Bool { let kind = url.pathExtension.lowercased(); return OriginalScanner.rawExtensions.contains(kind) || OriginalScanner.cameraExtensions.contains(kind) }
        var order: [String] = [], groups: [String: [URL]] = [:]
        var read = known
        func facts(_ file: URL) -> ShotFacts { if let known = read[file] { return known }; let new = ShotFacts(file); read[file] = new; return new }
        func time(_ file: URL) -> String? { facts(file).time }
        /// The sidecars of each folder the files come from, by lowercased name, read once: a card's folder holds thousands
        /// of photos, and looked through again for each of them that took minutes.
        var sidecarsIn: [URL: [String: [URL]]] = [:]
        func sidecars(of raw: URL) -> [URL] {
            let folder = raw.deletingLastPathComponent()
            if sidecarsIn[folder] == nil { sidecarsIn[folder] = Self.sidecars(in: folder) }
            return sidecarsIn[folder]![raw.deletingPathExtension().lastPathComponent.lowercased()] ?? []
        }
        for file in files {
            if isCancelled() { return plan }
            var key = file.deletingPathExtension().path.lowercased()
            // Files of one name taken at another time are another shot, with a group of its own.
            var other = 0
            while let first = groups[key]?.first, !OriginalScanner.isSameShot(time(first), time(file)) { other += 1; key = file.deletingPathExtension().path.lowercased() + "/" + String(other) }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(file)
        }
        for key in order {
            if isCancelled() { return plan }
            // RAW first, so its day and its sidecars lead.
            let members = groups[key]!.sorted { isRaw($0) && !isRaw($1) }
            let days = members.compactMap(time).map { String($0.prefix(10)) }
            var day = days.first ?? dayFormatter.string(from: (try? members[0].resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? today)
            var folder: URL? { root?.appendingPathComponent(day, isDirectory: true) }
            let stem = members[0].deletingPathExtension().lastPathComponent
            func exists(_ name: String) -> Bool { folder.map { fileManager.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false }
            func free(_ name: String) -> Bool { !exists(name) && planned[day]?[name.lowercased()] == nil }
            func name(_ file: URL, _ base: String) -> String { base + "." + file.pathExtension }
            /// The same file is already there under this name, or planned to be: same size, then same content.
            func same(_ file: URL, as name: String) -> Bool {
                let path = (day.isEmpty ? name : day + "/" + name).lowercased()
                if exists(name), let known = found.same[file]?[path] { return known }
                guard let existing = exists(name) ? folder?.appendingPathComponent(name) : planned[day]?[name.lowercased()],
                      let values = try? existing.resourceValues(forKeys: [.fileSizeKey]),
                      Int64(values.fileSize ?? -1) == Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2) else { return false }
                let same = holdSame(file, existing)
                if exists(name) { found.same[file, default: [:]][path] = same }
                return same
            }
            let raw = members.first(where: isRaw)
            /// A sidecar waits there under this name that is not this RAW's. Its own can be: they go ahead of a RAW that is
            /// moved, and the app may have been stopped in between.
            func anothersSidecar(_ base: String) -> Bool {
                guard let raw, let folder else { return false }
                let own = sidecars(of: raw)
                return sidecarExtensions.contains { kind in
                    let name = base + "." + kind
                    return exists(name) && !own.contains { $0.pathExtension.lowercased() == kind && holdSame($0, folder.appendingPathComponent(name)) }
                }
            }
            func list() {
                guard listings[day] == nil else { return }
                listings[day] = folder.flatMap { try? fileManager.contentsOfDirectory(atPath: $0.path) } ?? []
                for name in listings[day]! { note(name, day) }
                named[day] = Dictionary(grouping: listings[day]!.compactMap { folder?.appendingPathComponent($0) }.filter(isPhoto)) { $0.deletingPathExtension().lastPathComponent.lowercased() }
            }
            let taken = members.lazy.compactMap(time).first
            /// Another shot's photo has this name there, or will: a RAW and a picture side by side would be taken for one.
            func isAnothers(_ base: String) -> Bool { (named[day]?[base.lowercased()] ?? []).contains { !OriginalScanner.isSameShot(time($0), taken) } }
            /// Every member is free under this name, and no sidecar waits there that belongs to another shot.
            func open(_ base: String) -> Bool {
                members.allSatisfy { free(name($0, base)) } && !isAnothers(base) && !anothersSidecar(base)
            }
            /// The group is there under this name, whole or in part.
            func holds(_ base: String) -> Bool {
                if let raw, same(raw, as: name(raw, base)) { return true }
                guard raw.map({ free(name($0, base)) && !anothersSidecar(base) }) ?? true else { return false }
                let states = members.filter { $0 != raw }.map { (free: free(name($0, base)), same: same($0, as: name($0, base))) }
                return states.contains { $0.same } && states.allSatisfy { $0.free || $0.same }
            }
            func there() -> String? { ([stem] + (numbers[day]?[stem.lowercased()] ?? []).sorted().map { "\(stem) \($0)" }).first(where: holds) }
            list()
            var home = there()
            let corrected = members.first { time($0) != nil }.flatMap { corrections?.time(of: stem, facts($0)) }
            if home == nil, let right = corrected.map({ String($0.prefix(10)) }), right != day { day = right; list(); home = there() }
            // Not where it would be put: in another folder there, whatever that is called.
            var elsewhere = false
            if home == nil, let path = (raw.map { [$0] } ?? members).lazy.compactMap({ found.places[$0] }).first {
                let own = day, name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                day = (path as NSString).deletingLastPathComponent; list()
                if holds(name) { home = name; elsewhere = day != own } else { day = own }
            }
            let base: String
            if let home { base = home } else if open(stem) { base = stem } else {
                var next = 2
                while !open("\(stem) \(next)") { next += 1 }
                base = "\(stem) \(next)"
            }
            for file in members {
                let target = name(file, base)
                if home != nil, !free(target) {
                    plan.present.append(.init(source: file, folder: day, name: target, size: size(file), sidecars: isRaw(file) ? sidecars(of: file) : [], undated: days.isEmpty))
                    guard isRaw(file) else { continue }
                    for sidecar in sidecars(of: file) {
                        let beside = base + "." + sidecar.pathExtension.lowercased()
                        guard free(beside) else { continue }
                        put(beside, day, sidecar)
                        plan.sidecars.append(.init(source: sidecar, folder: day, name: beside, size: size(sidecar), undated: days.isEmpty))
                    }
                    continue
                }
                if elsewhere { plan.withoutRaw.append(file); continue }
                put(target, day, file)
                named[day, default: [:]][base.lowercased(), default: []].append(file)
                let beside = isRaw(file) ? sidecars(of: file) : []
                for sidecar in beside { put(base + "." + sidecar.pathExtension, day, sidecar) }
                plan.items.append(.init(source: file, folder: day, name: target, size: size(file), sidecars: beside, undated: days.isEmpty, corrected: corrected))
            }
        }
        plan.facts = read; plan.found = found
        return plan
    }
    private static func size(_ file: URL) -> Int64 { Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    /// "dsc_0001" and 2 for "DSC_0001 2.NEF"; nil for a name that ends in no such number.
    static func number(in name: String) -> (stem: String, number: Int)? {
        let base = (name as NSString).deletingPathExtension.lowercased()
        guard let space = base.lastIndex(of: " "), let number = Int(base[base.index(after: space)...]), number > 1 else { return nil }
        return (String(base[..<space]), number)
    }
    static func isRaw(_ file: URL) -> Bool { OriginalScanner.rawExtensions.contains(file.pathExtension.lowercased()) }

    /// Copies the plan's files, checking each copy's size; stops between files when asked. A copy gets its name only once it
    /// is whole, and never takes the place of a file that came to stand there meanwhile.
    ///
    /// With `moving` the sources leave where they can (see `SourceDisposal`), each only once it is in its folder. A RAW whose
    /// settings could not be brought stays with them, so adding it again brings them. Photos already in the folder have
    /// their source put in the Trash too, when what is there holds the same.
    public static func copy(_ plan: OriginalsCopyPlan, into root: URL, moving: SourcePlaces? = nil, trash: SourceDisposal.Trash = SourceDisposal.systemTrash,
                            progress: (@Sendable (OriginalsCopyProgress) -> Void)? = nil, isCancelled: @Sendable () -> Bool = { false }) -> OriginalsCopyResult {
        var result = OriginalsCopyResult(), bytes: Int64 = 0
        for (index, item) in plan.items.enumerated() {
            if isCancelled() { result.stopped = true; return result }
            progress?(OriginalsCopyProgress(done: index, total: plan.items.count, bytesDone: bytes, bytesTotal: plan.bytes, current: item.folder + "/" + item.name))
            let folder = root.appendingPathComponent(item.folder, isDirectory: true), target = folder.appendingPathComponent(item.name)
            let way = moving?.disposal(of: item.source)
            var gone = false, brought: [(source: URL, target: URL)] = [], ours: [(source: URL, target: URL)] = [], missed: [String] = []
            func bringSidecars() {
                for sidecar in item.sidecars {
                    let name = (item.name as NSString).deletingPathExtension + "." + sidecar.pathExtension.lowercased(), beside = folder.appendingPathComponent(name)
                    // There already when an earlier move was stopped before its RAW could follow.
                    if holdSame(sidecar, beside) { brought.append((sidecar, beside)); continue }
                    do { try place(sidecar, at: beside); brought.append((sidecar, beside)); ours.append((sidecar, beside)) } catch { missed.append(name) }
                }
            }
            do {
                // On its own disk a RAW only changes its place, and once it has, nothing at the old one tells that settings
                // belonged to it: they go ahead, as a copy. Stopped at any moment, the RAW has them wherever it is.
                if way == .sameDisk { bringSidecars(); if missed.isEmpty { gone = try SourceRemoval.relocate(item.source, to: target) } }
                if !gone {
                    // Told before a file of many MB is written for nothing, again and again for every photo left.
                    guard item.size <= available(at: root) ?? .max else { throw CocoaError(.fileWriteOutOfSpace) }
                    try place(item.source, at: target, size: item.size)
                }
            } catch {
                // Without their RAW they would be taken for another's: the copies just made go again.
                for sidecar in ours where holdSame(sidecar.source, sidecar.target) { try? FileManager.default.removeItem(at: sidecar.target) }
                result.failures.append(.init(source: item.source, name: item.name, reason: PhotoCopyFailure.reason(error, source: item.source, folder: folder))); continue
            }
            result.items.append(item); bytes += item.size
            // The photo is there whatever becomes of its settings; they are said apart, and the next time brings them.
            if way != .sameDisk { bringSidecars() }
            result.sidecarsFailed += missed
            if gone { for sidecar in brought { SourceRemoval.follow(sidecar.source, to: sidecar.target) } }
            else if way?.canMove == true, missed.isEmpty, SourceRemoval.discard(brought + [(item.source, target)], trash: trash) { gone = true; result.usedTrash = true }
            if gone { result.sourcesGone.append(item.source) }
        }
        for item in plan.sidecars {
            if isCancelled() { result.stopped = true; return result }
            do { try place(item.source, at: root.appendingPathComponent(item.folder, isDirectory: true).appendingPathComponent(item.name)); result.sidecarsBrought.append(item.name) }
            catch { result.sidecarsFailed.append(item.name) }
        }
        if let moving {
            for item in plan.present where moving.disposal(of: item.source).canMove {
                if isCancelled() { result.stopped = true; return result }
                let folder = root.appendingPathComponent(item.folder, isDirectory: true)
                let sidecars = item.sidecars.map { (source: $0, target: folder.appendingPathComponent((item.name as NSString).deletingPathExtension + "." + $0.pathExtension.lowercased())) }
                // Settings changed since are the only ones of their kind: the RAW stays with them.
                guard SourceRemoval.discard(sidecars + [(item.source, folder.appendingPathComponent(item.name))], trash: trash) else { continue }
                result.presentGone.append(item.source); result.usedTrash = true
            }
        }
        progress?(OriginalsCopyProgress(done: plan.items.count, total: plan.items.count, bytesDone: bytes, bytesTotal: plan.bytes, current: ""))
        return result
    }

    /// Whether two files hold the same, read side by side to the end or to where they differ.
    static func holdSame(_ a: URL, _ b: URL) -> Bool {
        let files = [a, b].map { open($0.path, O_RDONLY | O_NOFOLLOW) }
        defer { for file in files where file >= 0 { Darwin.close(file) } }
        let sizes = files.map { file -> Int64? in var info = stat(); return file >= 0 && fstat(file, &info) == 0 && info.st_mode & S_IFMT == S_IFREG ? info.st_size : nil }
        guard let size = sizes[0], sizes[1] == size else { return false }
        let step = 1_048_576
        let blocks = (0..<2).map { _ in UnsafeMutableRawPointer.allocate(byteCount: step, alignment: 16) }
        defer { blocks.forEach { $0.deallocate() } }
        func fill(_ index: Int, _ count: Int) -> Bool {
            var done = 0
            while done < count {
                let bytes = read(files[index], blocks[index] + done, count - done)
                if bytes < 0, errno == EINTR { continue }
                guard bytes > 0 else { return false }
                done += bytes
            }
            return true
        }
        var at: Int64 = 0
        while at < size {
            // A small piece first: another photo as large differs in it.
            let count = Int(min(size - at, Int64(at == 0 ? 65_536 : step)))
            guard fill(0, count), fill(1, count), memcmp(blocks[0], blocks[1], count) == 0 else { return false }
            at += Int64(count)
        }
        return true
    }

    /// One file copied under a hidden name of its own and then given its name, which fails when the name is taken. Only
    /// the hidden file is ever removed.
    static func place(_ source: URL, at target: URL, size expected: Int64? = nil) throws {
        let fileManager = FileManager.default, folder = target.deletingLastPathComponent()
        guard fileManager.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(".atlas-" + UUID().uuidString + ".part")
        defer { try? fileManager.removeItem(at: part) }
        do { try fileManager.copyItem(at: source, to: part) } catch let error where [.other, .unreadable].contains(PhotoCopyFailure.reason(error, source: source, folder: folder)) {
            // A card's hidden "._" file (what macOS keeps beside a photo on such a disk) can be damaged while the photo is
            // whole; the photo is copied without it.
            try? fileManager.removeItem(at: part)
            guard copyfile(source.path, part.path, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_STAT)) == 0 else { throw error }
        }
        // A photo protected in the camera comes as a locked file, which cannot be renamed: locked again once in place.
        let locked = (try? fileManager.attributesOfItem(atPath: part.path)[.immutable] as? Bool) == true
        if locked { try fileManager.setAttributes([.immutable: false], ofItemAtPath: part.path) }
        guard expected == nil || size(part) == expected else { throw CocoaError(.fileWriteUnknown) }
        try fileManager.moveItem(at: part, to: target)
        if locked { try? fileManager.setAttributes([.immutable: true], ofItemAtPath: target.path) }
    }

    /// Room on the disk `folder` is (or will be) on, counting what macOS would clear away for a copy; nil when unknown.
    public static func available(at folder: URL) -> Int64? {
        var place = folder
        while !FileManager.default.fileExists(atPath: place.path), place.pathComponents.count > 1 { place = place.deletingLastPathComponent() }
        place.removeAllCachedResourceValues() // Kept with the URL otherwise, and the disk fills while copying.
        guard let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        let room = max(Int64(values.volumeAvailableCapacity ?? 0), values.volumeAvailableCapacityForImportantUsage ?? 0)
        // Some network disks report no room at all: not known then, and a full disk says so when it is written to.
        return room > 0 ? room : nil
    }

    /// The sidecar kinds that travel with a RAW.
    public static let sidecarExtensions: Set<String> = ["xmp", "acr"]
    /// Every sidecar in a folder, by the lowercased name it shares with its RAW.
    static func sidecars(in folder: URL) -> [String: [URL]] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { sidecarExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        return Dictionary(grouping: names.sorted().map(folder.appendingPathComponent)) { $0.deletingPathExtension().lastPathComponent.lowercased() }
    }

    /// The day a photo was taken (the camera's wall clock), read from its metadata without decoding the picture.
    static func captureDay(_ url: URL) -> String? { captureTime(url).map { String($0.prefix(10)) } }
    /// Camera clock, yyyy-MM-ddTHH:mm:ss; nil when the file names no time.
    static func captureTime(_ url: URL) -> String? { ShotFacts(url).time }
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"; return formatter
    }()
}
