import Darwin
import Foundation

/// Where the tests put everything they write: one folder for each run of this test bundle, removed whole when its
/// process ends, whatever a test left there by failing, skipping or never tidying up (40,000 such libraries were found in
/// the temporary folder in 2026-12). A run that crashed leaves its folder to the next one. Tests ask for a place
/// here, never for FileManager's temporary directory. (The two test bundles each have this file; they share no code, and
/// only this one has members' picture folders to keep out of the person's own.)
enum TestFolder {
    private static let prefix = "NatureAtlasTestRun-"
    static let url: URL = {
        let manager = FileManager.default, temporary = manager.temporaryDirectory
        for name in (try? manager.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(prefix) {
            // "NatureAtlasTestRun-PID-UUID": left behind when no process has that number any more.
            guard let pid = name.dropFirst(prefix.count).split(separator: "-").first.flatMap({ pid_t($0) }), pid > 0 else { continue }
            if kill(pid, 0) != 0, errno == ESRCH { remove(temporary.appendingPathComponent(name)) }
        }
        let folder = temporary.appendingPathComponent("\(prefix)\(getpid())-\(UUID().uuidString)", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // A member added in a test gets folders under 图片: these, not the person's own.
        setenv("NATURE_ATLAS_PICTURES_PATH", folder.appendingPathComponent("图片", isDirectory: true).path, 1)
        atexit { TestFolder.remove(TestFolder.url) }
        return folder
    }()
    static var pictures: URL { url.appendingPathComponent("图片", isDirectory: true) }

    /// Also what a test made read-only or locked.
    private static func remove(_ folder: URL) {
        let manager = FileManager.default
        if (try? manager.removeItem(at: folder)) != nil { return }
        for path in (try? manager.subpathsOfDirectory(atPath: folder.path)) ?? [] {
            let item = folder.appendingPathComponent(path).path
            var info = stat()
            guard lstat(item, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { continue }
            _ = lchflags(item, 0); _ = chmod(item, 0o700)
        }
        try? manager.removeItem(at: folder)
    }
}
