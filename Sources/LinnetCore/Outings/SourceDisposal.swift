import Darwin
import Foundation

/// How a file being brought in can leave the place it is in, when it is to be moved rather than copied. Nothing is ever
/// deleted: a file on the disk of its destination changes its place, one on another disk goes to that disk's Trash once the
/// copy is seen to hold the same.
public enum SourceDisposal: Sendable, Hashable {
    /// On the same disk as the folder it goes to: moved there as it is, taking no more room.
    case sameDisk
    /// On another disk: copied, compared in full, then put in the Trash of its disk.
    case trash
    /// A camera's memory card: its Trash is a hidden folder on the card, so moving would free nothing, and the card is
    /// emptied in the camera.
    case card
    case readOnly
    /// A network disk without a Trash.
    case noTrash
    /// In one of the app's own photo folders, where other pages count on it.
    case photoFolder
    public var canMove: Bool { self == .sameDisk || self == .trash }

    /// Puts a file in the Trash, by default the system's; tests give their own.
    public typealias Trash = @Sendable (URL) throws -> Void
    public static let systemTrash: Trash = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
}

/// Tells for each file how it can leave: from its disk, the disk of the folder it goes to, and the folders that are the
/// app's own.
public struct SourcePlaces: Sendable {
    private let device: dev_t?
    private let kept: [String]

    /// `destination`: the photo folder the files go to (nil when they go nowhere, as a checklist file read into the
    /// library). `keeping`: folders whose files stay where they are.
    public init(destination: URL?, keeping folders: [URL] = []) {
        device = destination.flatMap { Self.device(of: $0) }
        kept = folders.map { let path = $0.resolvingSymlinksInPath().path; return path.hasSuffix("/") ? path : path + "/" }
    }

    public func disposal(of file: URL) -> SourceDisposal {
        let path = file.resolvingSymlinksInPath().path
        if kept.contains(where: { path.hasPrefix($0) }) { return .photoFolder }
        var disk = statfs()
        guard statfs(file.path, &disk) == 0 else { return .readOnly }
        if disk.f_flags & UInt32(MNT_RDONLY) != 0 { return .readOnly }
        let root = URL(fileURLWithPath: Self.text(disk.f_mntonname), isDirectory: true)
        if Self.isCard(root) { return .card }
        if let device, Self.device(of: file) == device { return .sameDisk }
        if disk.f_flags & UInt32(MNT_LOCAL) == 0,
           (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: file, create: false)) == nil { return .noTrash }
        return .trash
    }

    /// The ways of many files, asked once for each folder they are in.
    public func disposals(of files: [URL]) -> Set<SourceDisposal> {
        Set(Dictionary(files.map { ($0.deletingLastPathComponent().path, $0) }, uniquingKeysWith: { a, _ in a }).values.map(disposal))
    }

    /// Media taken out of a reader, with the folder every camera makes at its top. A hard disk or SSD holding the copy of a
    /// card is no removable medium, and is a disk like any other.
    private static func isCard(_ root: URL) -> Bool {
        guard root.path != "/", (try? root.resourceValues(forKeys: [.volumeIsRemovableKey]).volumeIsRemovable) == true else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("DCIM").path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
    private static func text<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { bytes in String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
    }
    /// The disk a file or folder is on, or would be once made.
    private static func device(of url: URL) -> dev_t? {
        var place = url, info = stat()
        while stat(place.path, &info) != 0 {
            guard place.pathComponents.count > 1 else { return nil }
            place = place.deletingLastPathComponent()
        }
        return info.st_dev
    }
}

/// Moving a file into a photo folder, and taking away the source of a finished copy.
enum SourceRemoval {
    /// Changes a file's place on its own disk, without reading or writing its content. False when the disk will not (another
    /// disk after all, no right to take it out of its folder): it can still be copied. Throws when the name is taken.
    static func relocate(_ source: URL, to target: URL) throws -> Bool {
        let manager = FileManager.default
        guard isPlainFile(source) else { return false }
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A locked file (protected in the camera) can neither be renamed nor thrown away; it is locked again where it ends up.
        let locked = unlock(source)
        var moved = renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0, code = errno
        // Cards' and USB disks' formats (exFAT, FAT32) know no rename that refuses a taken name: looked for first.
        if !moved, code == ENOTSUP || code == EINVAL {
            var info = stat()
            if lstat(target.path, &info) == 0 { code = EEXIST } else { moved = rename(source.path, target.path) == 0; code = errno }
        }
        if locked { try? manager.setAttributes([.immutable: true], ofItemAtPath: moved ? target.path : source.path) }
        if moved { return true }
        if code == EEXIST { throw CocoaError(.fileWriteFileExists) }
        if code == ENOENT { throw CocoaError(.fileNoSuchFile) }
        return false
    }

    /// Puts the source in the Trash when the file kept holds the same, both read in full now, and is another file.
    static func discard(_ source: URL, keptAs copy: URL, trash: SourceDisposal.Trash) -> Bool {
        guard isPlainFile(source), !isSameFile(source, copy), let kept = try? JPEGInspector.digest(copy).hash, kept == (try? JPEGInspector.digest(source).hash) else { return false }
        return throwAway(source, trash: trash)
    }
    /// Puts a shot's files in the Trash when all of them are kept elsewhere just as they are; none when one is not. The last
    /// is the photo: stopped in between, what is left is found again as one that is in the folder already.
    static func discard(_ files: [(source: URL, target: URL)], trash: SourceDisposal.Trash) -> Bool {
        for file in files {
            guard isPlainFile(file.source), !isSameFile(file.source, file.target), let kept = try? JPEGInspector.digest(file.target).hash, kept == (try? JPEGInspector.digest(file.source).hash) else { return false }
        }
        return files.allSatisfy { throwAway($0.source, trash: trash) }
    }
    /// Has a file take the place of the copy of it that went ahead, on the same disk. It stays where it is when that is no
    /// longer the same; nothing depends on it any more.
    static func follow(_ source: URL, to copy: URL) {
        guard isPlainFile(source), isPlainFile(copy), !isSameFile(source, copy), let kept = try? JPEGInspector.digest(copy).hash, kept == (try? JPEGInspector.digest(source).hash) else { return }
        let locked = unlock(source); _ = unlock(copy)
        _ = rename(source.path, copy.path)
        if locked { for file in [source, copy] { try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path) } }
    }
    static func throwAway(_ source: URL, trash: SourceDisposal.Trash) -> Bool {
        let locked = unlock(source)
        do { try trash(source); return true } catch {
            if locked { try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: source.path) }
            return false
        }
    }

    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        var one = stat(), other = stat()
        return stat(a.path, &one) == 0 && stat(b.path, &other) == 0 && one.st_dev == other.st_dev && one.st_ino == other.st_ino
    }
    private static func isPlainFile(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG }
    private static func unlock(_ url: URL) -> Bool {
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)[.immutable] as? Bool) == true else { return false }
        return (try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)) != nil
    }
}

/// The file a checklist import was read from, and the other form of the same download: eBird sends a zip, which the
/// browser or Finder may have unpacked beside it.
public enum ChecklistDownload {
    /// What to put in the Trash with `file`: the zip it was unpacked from, or what was unpacked from it (its folder when
    /// nothing else is in it). Known by content, so another download with a like name stays. `content` is the hash of the CSV.
    public static func otherForms(of file: URL, content: String) -> [URL] {
        let manager = FileManager.default, folder = file.deletingLastPathComponent()
        func holdsSame(_ url: URL) -> Bool { (try? CSVReader.read(url)).map(ImportCanonical.hash) == content }
        func visible(_ folder: URL) -> [URL] { ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []).filter { $0.lastPathComponent != "__MACOSX" } }
        if file.pathExtension.lowercased() == "zip" {
            let unpacked = file.deletingPathExtension()
            let inside = visible(unpacked)
            if inside.count == 1, inside[0].pathExtension.lowercased() == "csv", holdsSame(inside[0]) { return [unpacked] }
            return (inside + visible(folder)).filter { isDownload($0) && $0.pathExtension.lowercased() == "csv" && holdsSame($0) }
        }
        let beside = visible(folder).filter { isDownload($0) && $0.pathExtension.lowercased() == "zip" } + (isDownload(folder) ? [archive(of: folder)] : [])
        return beside.filter { manager.fileExists(atPath: $0.path) && holdsSame($0) }
    }
    /// eBird names its downloads ebird_1700000000000.zip, with MyEBirdData.csv inside.
    private static func isDownload(_ url: URL) -> Bool { let name = url.lastPathComponent.lowercased(); return name.hasPrefix("ebird") || name.hasPrefix("myebirddata") }
    private static func archive(of folder: URL) -> URL { URL(fileURLWithPath: folder.path + ".zip") }

    /// Puts the file and its other form in the Trash after an import, each looked at again first. An unpacked file's own
    /// folder goes with it when it bears the zip's name and holds nothing else. False when the file itself stays.
    public static func discard(_ file: URL, content: String, trash: SourceDisposal.Trash = SourceDisposal.systemTrash) -> Bool {
        guard (try? CSVReader.read(file)).map(ImportCanonical.hash) == content else { return false }
        let others = otherForms(of: file, content: content), folder = file.deletingLastPathComponent()
        let alone = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") && $0 != "__MACOSX" }.count == 1
        let own = alone && others.contains { $0.path == archive(of: folder).path }
        guard SourceRemoval.throwAway(own ? folder : file, trash: trash) else { return false }
        for other in others { _ = SourceRemoval.throwAway(other, trash: trash) }
        return true
    }
}
