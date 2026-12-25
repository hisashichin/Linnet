import CryptoKit
import Darwin
import Foundation

/// Files remain anchored to directory descriptors. Used only inside one worker/actor.
final class SafeLibraryFiles {
    let root: URL
    let descriptor: Int32

    init(root: URL) throws {
        self.root = root.standardizedFileURL
        descriptor = open(self.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw LibraryBackupError.unsafePath }
    }
    deinit { Darwin.close(descriptor) }

    /// The folders of a library that belong to its backup. Readings is there once originals were read.
    static let folders = ["Photos", "Thumbnails", "ImportLogs", "Readings"]
    static func components(_ relative: String) throws -> [String] {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !relative.hasPrefix("/"), !relative.contains("\\"), !relative.contains("\0"), parts.count <= 100,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              (parts.count == 1 && ["atlas.sqlite", "manifest.json", "backup.json"].contains(parts[0])) ||
                (parts.count >= 2 && Self.folders.contains(parts[0])) else { throw LibraryBackupError.unsafePath }
        return parts
    }

    private func parent(_ relative: String, create: Bool = false) throws -> (Int32, String) {
        let parts = try Self.components(relative)
        var current = dup(descriptor)
        guard current >= 0 else { throw Self.posix() }
        do {
            for component in parts.dropLast() {
                if create {
                    if mkdirat(current, component, 0o700) == 0 { try Self.sync(current) }
                    else if errno != EEXIST { throw Self.posix() }
                }
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard next >= 0 else { if errno == ENOENT { throw Self.posix() }; throw LibraryBackupError.unsafePath }
                Darwin.close(current); current = next
            }
            return (current, parts.last!)
        } catch { Darwin.close(current); throw error }
    }

    func openRead(_ relative: String) throws -> Int32 {
        let pair = try parent(relative); defer { Darwin.close(pair.0) }
        let fd = openat(pair.0, pair.1, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Self.posix() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { Darwin.close(fd); throw LibraryBackupError.unsafePath }
        return fd
    }
    func read(_ relative: String, maxBytes: Int = 64_000_000) throws -> Data {
        let fd = try openRead(relative); defer { Darwin.close(fd) }
        var info = stat(); guard fstat(fd, &info) == 0, info.st_size >= 0, info.st_size <= maxBytes else { throw LibraryBackupError.unsafePath }
        var result = Data(); var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }; guard n >= 0 else { throw Self.posix() }
            if n == 0 { break }; guard result.count + n <= maxBytes else { throw LibraryBackupError.unsafePath }
            result.append(contentsOf: buffer.prefix(n))
        }
        guard result.count == info.st_size else { throw LibraryBackupError.changed }
        return result
    }
    func createEmpty(_ relative: String) throws {
        let fd = try createNew(relative); defer { Darwin.close(fd) }; try Self.sync(fd)
    }
    private func createNew(_ relative: String) throws -> Int32 {
        let pair = try parent(relative, create: true); defer { Darwin.close(pair.0) }
        let fd = openat(pair.0, pair.1, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Self.posix() }; try Self.sync(pair.0); return fd
    }
    func writeNew(_ data: Data, relative: String) throws {
        let fd = try createNew(relative); defer { Darwin.close(fd) }
        try data.withUnsafeBytes { buffer in try Self.write(buffer, count: buffer.count, descriptor: fd) }
        try Self.sync(fd)
    }
    func ensureLibraryDirectories() throws {
        for name in ["Photos", "Thumbnails", "ImportLogs"] {
            guard mkdirat(descriptor, name, 0o700) == 0 || errno == EEXIST else { throw Self.posix() }
            let fd = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard fd >= 0 else { throw LibraryBackupError.unsafePath }; Darwin.close(fd)
        }
        try Self.sync(descriptor)
    }

    /// Only for our unpublished snapshot, after every SQLite destination handle is closed.
    func removeSnapshotSidecars() throws {
        let fd = try openRead("atlas.sqlite"); defer { Darwin.close(fd) }
        var mode = [UInt8](repeating: 0, count: 2)
        guard pread(fd, &mode, 2, 18) == 2, mode == [1, 1] else { throw LibraryBackupError.changed }
        for name in ["atlas.sqlite-wal", "atlas.sqlite-shm"] {
            var info = stat()
            if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Self.posix() }; continue
            }
            guard info.st_mode & S_IFMT == S_IFREG, name != "atlas.sqlite-wal" || info.st_size == 0 else { throw LibraryBackupError.changed }
            guard unlinkat(descriptor, name, 0) == 0 else { throw Self.posix() }
        }
        try Self.sync(descriptor)
    }

    func digest(_ relative: String) throws -> BackupFileEntry { try stream(relative, destination: nil, expected: nil) }
    func copy(_ relative: String, to destination: SafeLibraryFiles, expected: BackupFileEntry? = nil) throws -> BackupFileEntry {
        try stream(relative, destination: destination, expected: expected)
    }
    func inodeKey(_ relative: String) throws -> String {
        let fd = try openRead(relative); defer { Darwin.close(fd) }
        var info = stat(); guard fstat(fd, &info) == 0 else { throw Self.posix() }
        return String(info.st_dev) + ":" + String(info.st_ino)
    }
    func linkWithin(from existing: String, to relative: String) throws {
        let source = try parent(existing); defer { Darwin.close(source.0) }
        let destination = try parent(relative, create: true); defer { Darwin.close(destination.0) }
        var info = stat()
        guard fstatat(source.0, source.1, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { throw LibraryBackupError.unsafePath }
        guard linkat(source.0, source.1, destination.0, destination.1, 0) == 0 else { throw Self.posix() }
        try Self.sync(destination.0)
    }
    private func stream(_ relative: String, destination: SafeLibraryFiles?, expected: BackupFileEntry?) throws -> BackupFileEntry {
        let input = try openRead(relative); defer { Darwin.close(input) }
        var before = stat(); guard fstat(input, &before) == 0 else { throw Self.posix() }
        if let expected, before.st_size != expected.byteCount { throw LibraryBackupError.changed }
        let output = try destination?.createNew(relative); defer { if let output { Darwin.close(output) } }
        var hash = SHA256(); var size: Int64 = 0; var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }; guard n >= 0 else { throw Self.posix() }; if n == 0 { break }
            if let output { try buffer.withUnsafeBytes { try Self.write($0, count: n, descriptor: output) } }
            hash.update(data: Data(buffer.prefix(n))); size += Int64(n)
        }
        var after = stat(); guard fstat(input, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
            before.st_size == after.st_size, size == before.st_size, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
            before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw LibraryBackupError.changed }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if let expected, digest != expected.sha256 { throw LibraryBackupError.changed }
        if let output { try Self.sync(output) }
        return BackupFileEntry(relativePath: relative, byteCount: size, sha256: digest)
    }

    func payloadFiles() throws -> [String] {
        var result = [String]()
        for directory in Self.folders {
            let fd = openat(descriptor, directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard fd >= 0 else { if errno == ENOENT { continue }; throw LibraryBackupError.unsafePath }
            defer { Darwin.close(fd) }
            try Self.walk(fd, prefix: directory, result: &result, depth: 0)
        }
        return result.sorted()
    }
    func validateBackupRoot() throws {
        guard let stream = fdopendir(dup(descriptor)) else { throw Self.posix() }; defer { closedir(stream) }
        let allowed = Set([".", "..", ".DS_Store", "atlas.sqlite", "manifest.json", "backup.json"] + Self.folders)
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) } }
            guard allowed.contains(name) else { throw LibraryBackupError.invalid(L("备份中有不属于备份的文件（\(name)），无法确认其完整性。")) }
        }
    }
    private static func walk(_ fd: Int32, prefix: String, result: inout [String], depth: Int) throws {
        guard depth < 90, let stream = fdopendir(dup(fd)) else { throw LibraryBackupError.unsafePath }
        defer { closedir(stream) }
        while let entry = readdir(stream) {
            try Task.checkCancellation()
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) } }
            if name == "." || name == ".." || name == ".DS_Store" { continue }
            let relative = prefix + "/" + name
            if relative == "ImportLogs/import.lock" { continue }
            _ = try components(relative)
            var info = stat(); guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posix() }
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard child >= 0 else { throw LibraryBackupError.unsafePath }; defer { Darwin.close(child) }
                try walk(child, prefix: relative, result: &result, depth: depth + 1)
            } else if info.st_mode & S_IFMT == S_IFREG { result.append(relative) }
            else { throw LibraryBackupError.unsafePath }
            guard result.count <= 250_000 else { throw LibraryBackupError.invalid(L("当前备份最多支持 250,000 个文件。")) }
        }
    }

    func clearOwnedStaging() {
        // This instance is always a newly-created, unpublished UUID staging directory.
        func clear(_ fd: Int32) {
            guard let stream = fdopendir(dup(fd)) else { return }; defer { closedir(stream) }
            while let entry = readdir(stream) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) } }
                if name == "." || name == ".." { continue }
                var info = stat(); guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                if info.st_mode & S_IFMT == S_IFDIR {
                    let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                    if child >= 0 { clear(child); Darwin.close(child); _ = unlinkat(fd, name, AT_REMOVEDIR) }
                } else { _ = unlinkat(fd, name, 0) }
            }
        }
        clear(descriptor)
    }
    static func sync(_ fd: Int32) throws { guard fsync(fd) == 0 else { throw posix() } }
    static func posix() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    private static func write(_ bytes: UnsafeRawBufferPointer, count: Int, descriptor fd: Int32) throws {
        var offset = 0
        while offset < count {
            let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), count - offset)
            if n < 0 && errno == EINTR { continue }; guard n > 0 else { throw posix() }; offset += n
        }
    }
}

final class NewLibraryDirectory {
    let target: URL
    let files: SafeLibraryFiles
    private let parent: SafeLibraryFiles
    private let stageName: String
    private var published = false

    init(target: URL) throws {
        self.target = target.standardizedFileURL
        let name = self.target.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw LibraryBackupError.unsafePath }
        parent = try SafeLibraryFiles(root: self.target.deletingLastPathComponent())
        var info = stat()
        if fstatat(parent.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { throw LibraryBackupError.destinationExists }
        guard errno == ENOENT else { throw SafeLibraryFiles.posix() }
        stageName = "." + name + ".incomplete-" + UUID().uuidString
        guard mkdirat(parent.descriptor, stageName, 0o700) == 0 else { throw SafeLibraryFiles.posix() }
        files = try SafeLibraryFiles(root: self.target.deletingLastPathComponent().appendingPathComponent(stageName))
    }
    deinit {
        if !published {
            var named = stat(); var owned = stat()
            if fstatat(parent.descriptor, stageName, &named, AT_SYMLINK_NOFOLLOW) == 0, fstat(files.descriptor, &owned) == 0,
               named.st_ino == owned.st_ino, named.st_dev == owned.st_dev {
                files.clearOwnedStaging(); _ = unlinkat(parent.descriptor, stageName, AT_REMOVEDIR)
            }
        }
    }
    func publish() throws {
        try Task.checkCancellation(); try SafeLibraryFiles.sync(files.descriptor)
        guard renameatx_np(parent.descriptor, stageName, parent.descriptor, target.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { throw LibraryBackupError.destinationExists }; throw SafeLibraryFiles.posix()
        }
        published = true; try SafeLibraryFiles.sync(parent.descriptor)
    }
}
