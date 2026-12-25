import NatureAtlasCore
import Foundation

@MainActor
enum LibraryPreferences {
    private static let pathKey = "library.selectedRootPath"
    private static let bookmarkKey = "library.selectedRootBookmark"

    static func restoredRoot() -> URL? {
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        guard let path = UserDefaults.standard.string(forKey: pathKey), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func remember(_ root: URL) {
        UserDefaults.standard.set(root.path, forKey: pathKey)
        if let bookmark = try? root.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        } else {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
        }
    }
}

/// The formal library (~/Library/Application Support/NatureAtlasStudio) is opened only by the formal app: a Release
/// build under its own bundle ID. Debug builds (Xcode ⌘R) and the review copy never open it, whether it is the default,
/// the remembered library or chosen in 打开资料库…; a path given explicitly at launch (NATURE_ATLAS_LIBRARY_PATH) is
/// still opened as given.
enum FormalLibrary {
    static let formalBundleID = "org.natureatlasstudio.mac"
    /// The review copy's library, written into its Info.plist by Scripts/build_review_app.sh: opened like a launch path.
    static let bundledPathKey = "NatureAtlasLibraryPath"

    static var isFormalBuild: Bool {
        #if DEBUG
        false
        #else
        Bundle.main.bundleIdentifier == formalBundleID
        #endif
    }
    /// What this copy is called when it declines: 测试版 for the review copy, 开发版 for any other build.
    static var buildName: String { Bundle.main.bundleIdentifier == "org.natureatlasstudio.review" ? L("测试版") : L("开发版") }

    static func refuses(_ root: URL, formalRoot: URL?, isFormalBuild: Bool, explicit: Bool) -> Bool {
        guard !isFormalBuild, !explicit, let formalRoot else { return false }
        return root.standardizedFileURL.resolvingSymlinksInPath().path == formalRoot.standardizedFileURL.resolvingSymlinksInPath().path
    }
    static func refuses(_ root: URL, explicit: Bool) -> Bool {
        refuses(root, formalRoot: try? LibraryLayout.defaultRoot(), isFormalBuild: isFormalBuild, explicit: explicit)
    }
    static var message: String { L("\(buildName)不打开正式资料库（~/Library/Application Support/NatureAtlasStudio），它只由正式版打开。") }
}
