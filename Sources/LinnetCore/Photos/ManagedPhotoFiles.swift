import CryptoKit
import Darwin
import Foundation

/// Directory descriptors anchor every managed write. No followed symlink and no overwrite.
struct ManagedPhotoFiles {
    let root: URL

    private func parent(_ relative: String, create: Bool) throws -> (Int32, String) {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, ["Photos", "Thumbnails", "ImportLogs"].contains(parts[0]),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") && !$0.contains("\0") }) else { throw PhotoImportError.unsafeFile }
        var current = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard current >= 0 else { throw PhotoImportError.unsafeFile }
        do {
            for component in parts.dropLast() {
                var next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                if next < 0, errno == ENOENT, create {
                    guard mkdirat(current, component, 0o700) == 0 || errno == EEXIST else { throw posix() }
                    try sync(current)
                    next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                }
                guard next >= 0 else { throw PhotoImportError.unsafeFile }
                Darwin.close(current); current = next
            }
            return (current, parts.last!)
        } catch { Darwin.close(current); throw error }
    }

    func exists(_ relative: String) throws -> Bool {
        let pair: (Int32, String)
        do { pair = try parent(relative, create: false) }
        catch { // Missing directories are harmless; symlinked directories are not.
            if !FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).deletingLastPathComponent().path) { return false }
            throw error
        }
        defer { Darwin.close(pair.0) }
        var info = stat()
        if fstatat(pair.0, pair.1, &info, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        if errno == ENOENT { return false }; throw posix()
    }

    func validatedURL(_ relative: String) throws -> URL {
        let pair = try parent(relative, create: false); defer { Darwin.close(pair.0) }
        var info = stat()
        guard fstatat(pair.0, pair.1, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { throw PhotoImportError.unsafeFile }
        return root.appendingPathComponent(relative)
    }

    func acquireImportLock() throws -> Int32 {
        let pair = try parent("ImportLogs/import.lock", create: true); defer { Darwin.close(pair.0) }
        let descriptor = openat(pair.0, pair.1, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw PhotoImportError.unsafeFile }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { Darwin.close(descriptor); throw PhotoImportError.unsafeFile }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(descriptor); throw PhotoImportError.busy }
        return descriptor
    }

    func copyVerified(_ source: JPEGSource, to relative: String) throws {
        let pair = try parent(relative, create: true); defer { Darwin.close(pair.0) }
        let input = open(source.url.path, O_RDONLY | O_NOFOLLOW)
        guard input >= 0 else { throw posix() }; defer { Darwin.close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == source.fileSize else { throw PhotoImportError.sourceChanged }
        let output = openat(pair.0, pair.1, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard output >= 0 else { throw posix() }; defer { Darwin.close(output) }
        var hash = SHA256(); var count: Int64 = 0; var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            try Task.checkCancellation()
            let bytes = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            guard bytes >= 0 else { if errno == EINTR { continue }; throw posix() }
            if bytes == 0 { break }
            try buffer.withUnsafeBytes { pointer in
                var written = 0
                while written < bytes {
                    let n = Darwin.write(output, pointer.baseAddress!.advanced(by: written), bytes - written)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { throw posix() }; written += n
                }
            }
            hash.update(data: Data(buffer.prefix(bytes))); count += Int64(bytes)
        }
        guard count == source.fileSize, hash.finalize().map({ String(format: "%02x", $0) }).joined() == source.sha256 else { throw PhotoImportError.sourceChanged }
        try sync(output); try sync(pair.0)
        // Verify actual JPEG decoding on the bytes that will be published.
        let verified = try JPEGInspector.inspect(validatedURL(relative))
        guard verified.sha256 == source.sha256 else { throw PhotoImportError.sourceChanged }
    }

    /// A hard link publishes the verified staged inode with exclusive destination semantics.
    func publish(stage: String, destination: String) throws {
        let from = try parent(stage, create: false); defer { Darwin.close(from.0) }
        let to = try parent(destination, create: true); defer { Darwin.close(to.0) }
        var info = stat()
        guard fstatat(from.0, from.1, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { throw PhotoImportError.unsafeFile }
        guard linkat(from.0, from.1, to.0, to.1, 0) == 0 else { throw posix() }
        try sync(to.0)
    }

    /// Moves unreadable bytes aside; nothing is deleted.
    func setAside(_ relative: String) throws {
        let quarantine = "ImportLogs/Quarantine/" + UUID().uuidString + ".jpg"
        let from = try parent(relative, create: false); defer { Darwin.close(from.0) }
        let to = try parent(quarantine, create: true); defer { Darwin.close(to.0) }
        var info = stat()
        guard fstatat(from.0, from.1, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { throw PhotoImportError.unsafeFile }
        guard renameat(from.0, from.1, to.0, to.1) == 0 else { throw posix() }
        try sync(to.0); try sync(from.0)
    }

    func sharesInode(_ first: String, _ second: String) throws -> Bool {
        let a = try parent(first, create: false); defer { Darwin.close(a.0) }
        let b = try parent(second, create: false); defer { Darwin.close(b.0) }
        var x = stat(); var y = stat()
        guard fstatat(a.0, a.1, &x, AT_SYMLINK_NOFOLLOW) == 0, fstatat(b.0, b.1, &y, AT_SYMLINK_NOFOLLOW) == 0,
              x.st_mode & S_IFMT == S_IFREG, y.st_mode & S_IFMT == S_IFREG else { return false }
        return x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    func removeStage(_ relative: String) throws {
        guard relative.hasPrefix("ImportLogs/Staging/") else { throw PhotoImportError.unsafeFile }
        let pair = try parent(relative, create: false); defer { Darwin.close(pair.0) }
        guard unlinkat(pair.0, pair.1, 0) == 0 || errno == ENOENT else { throw posix() }
        try sync(pair.0)
    }

    func writeNew(_ data: Data, relative: String) throws {
        let pair = try parent(relative, create: true); defer { Darwin.close(pair.0) }
        let fd = openat(pair.0, pair.1, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw posix() }; defer { Darwin.close(fd) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw posix() }; offset += written
            }
        }
        try sync(fd); try sync(pair.0)
    }

    private func sync(_ descriptor: Int32) throws { guard fsync(descriptor) == 0 else { throw posix() } }
    private func posix() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
