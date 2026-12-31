import Darwin
import Foundation

/// The photos of an originals folder and all its folders as they lie there now, by name, size and date; none is opened. Whoever
/// keeps folders of their own ("20261211 公园"), or put photos in by hand a moment ago, has them found like any other.
/// (320,000 files take about half a second; through FileManager it was two.)
struct OriginalsOnDisk: Sendable {
    struct File: Sendable {
        /// Below the originals folder.
        let path: String
        let size: Int64
        let modified: Double
        var name: String { (path as NSString).lastPathComponent }
    }
    private(set) var bySize: [Int64: [File]] = [:]

    /// Those of these sizes: photos of another size need no looking at.
    init(_ root: URL, sizes: Set<Int64>) {
        guard !sizes.isEmpty else { return }
        // A folder reached by a link is gone through too; links inside it are not followed, as when it is read.
        let base = root.resolvingSymlinksInPath().path
        var paths: [UnsafeMutablePointer<CChar>?] = [strdup(base), nil]
        defer { free(paths[0]) }
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(walk) }
        let kinds = OriginalScanner.rawExtensions.union(OriginalScanner.cameraExtensions)
        while let entry = fts_read(walk) {
            guard entry.pointee.fts_level > 0, let info = entry.pointee.fts_statp else { continue }
            let kind = Int32(entry.pointee.fts_info)
            guard kind == FTS_D || kind == FTS_F, let full = String(validatingCString: entry.pointee.fts_path) else { continue }
            let name = (full as NSString).lastPathComponent, hidden = name.hasPrefix(".") || info.pointee.st_flags & UInt32(UF_HIDDEN) != 0
            if kind == FTS_D {
                // A photo library and the like are one thing to whoever sees them.
                if hidden || name.contains(".") && (try? URL(fileURLWithPath: full).resourceValues(forKeys: [.isPackageKey]).isPackage) == true { fts_set(walk, entry, FTS_SKIP) }
                continue
            }
            guard !hidden, sizes.contains(info.pointee.st_size), kinds.contains((name as NSString).pathExtension.lowercased()), full.hasPrefix(base + "/") else { continue }
            let time = info.pointee.st_mtimespec
            bySize[info.pointee.st_size, default: []].append(File(path: String(full.dropFirst(base.count + 1)), size: info.pointee.st_size,
                                                                  modified: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000))
        }
    }
}

/// Files by name (lowercased) and size, as positions in a list; "DSC_1 2.NEF" also as DSC_1.NEF, which it was on its card when
/// another photo had the name. Every uncompressed RAW of a camera is as large as the last, so there may be thousands of one size.
struct NamedSizes {
    private struct Key: Hashable { let name: String, size: Int64 }
    private var named: [Key: [Int]] = [:]
    init(_ files: [OriginalsOnDisk.File]) {
        for (index, file) in files.enumerated() {
            let name = file.name.lowercased()
            named[Key(name: name, size: file.size), default: []].append(index)
            if let own = OriginalsCopier.number(in: name) { named[Key(name: own.stem + "." + (name as NSString).pathExtension, size: file.size), default: []].append(index) }
        }
    }
    func positions(_ name: String, _ size: Int64) -> [Int] { named[Key(name: name.lowercased(), size: size)] ?? [] }
}

/// Where photos to be added lie in the originals folder already, as far as was looked: worked out once, for reading them takes a while.
public struct OriginalsFound: Sendable {
    /// The path below the originals folder of the file that holds the same.
    var places: [URL: String] = [:]
    /// By lowercased path, whether that file holds the same.
    var same: [URL: [String: Bool]] = [:]
    var looked: Set<URL> = []
    public init() {}

    /// Looks for them in all of the folder: the files as large as one of them, those of its name or its date first, read beside
    /// it in full (another photo differs within its first bytes). `progress`: how many of those that have to be compared are done.
    mutating func look(for files: [URL], in root: URL, progress: (@Sendable (Int, Int) -> Void)? = nil, isCancelled: @Sendable () -> Bool = { false }) {
        let files = files.filter { !looked.contains($0) }
        guard !files.isEmpty else { return }
        looked.formUnion(files)
        let facts = files.map { file -> (size: Int64, modified: Double) in
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (Int64(values?.fileSize ?? 0), values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        let there = OriginalsOnDisk(root, sizes: Set(facts.map(\.size)).subtracting([0]))
        let names = there.bySize.mapValues(NamedSizes.init)
        let work: [(file: URL, candidates: [String])] = zip(files, facts).compactMap { file, facts in
            guard let all = there.bySize[facts.size] else { return nil }
            let named = names[facts.size]!.positions(file.lastPathComponent, facts.size)
            // Under another name, it still has the date the camera gave the file; without even that, only where few are as large.
            let others = all.indices.filter { (all.count <= 20 || abs(all[$0].modified - facts.modified) <= 2) && !named.contains($0) }
            let candidates = (named + others).map { all[$0].path }
            return candidates.isEmpty ? nil : (file, candidates)
        }
        guard !work.isEmpty else { return }
        let results = Results(total: work.count, progress: progress), lanes = min(4, work.count)
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            for index in stride(from: lane, to: work.count, by: lanes) {
                if isCancelled() { return }
                let (file, candidates) = work[index]
                var seen: [String: Bool] = [:], place: String?
                for path in candidates {
                    let same = OriginalsCopier.holdSame(file, root.appendingPathComponent(path)); seen[path.lowercased()] = same
                    if same { place = path; break }
                }
                results.add(file, seen, place)
            }
        }
        for (file, seen, place) in results.all { same[file, default: [:]].merge(seen) { $1 }; places[file] = place }
    }
    private final class Results: @unchecked Sendable {
        private let lock = NSLock(), total: Int, progress: (@Sendable (Int, Int) -> Void)?
        private(set) var all: [(URL, [String: Bool], String?)] = []
        init(total: Int, progress: (@Sendable (Int, Int) -> Void)?) { self.total = total; self.progress = progress; progress?(0, total) }
        func add(_ file: URL, _ seen: [String: Bool], _ place: String?) { lock.lock(); all.append((file, seen, place)); let done = all.count; lock.unlock(); progress?(done, total) }
    }
}
