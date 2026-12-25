import Foundation
import NatureAtlasCore

/// Where a member's photos are kept unless another folder is chosen: 图片/Linnet/名字/Originals and Works.
enum MemberFolders {
    /// The title is what the pages call it; the folder's own name is English and the same in every language, because
    /// it is a place on disk that this app and Lightroom find photos by.
    enum Kind: String, CaseIterable {
        case originals = "原片", works = "成片"
        var title: String { L(text: rawValue) }
        var folderName: String { self == .originals ? "Originals" : "Works" }
    }

    /// 图片, or a folder given at launch (NATURE_ATLAS_PICTURES_PATH) so that trying the app writes nothing into it.
    static var pictures: URL {
        if let path = ProcessInfo.processInfo.environment["NATURE_ATLAS_PICTURES_PATH"], path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
    }
    /// The name as a folder's: no separators, and no leading dot, which would hide it.
    static func folderName(_ name: String) -> String {
        let plain = name.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
        return String(plain.drop { $0 == "." }.prefix(80))
    }
    /// The folder in 图片 that holds every member's: "Linnet", or where the app made it under its first name, "Nature Atlas",
    /// that one, so photos already there are found and nobody's are split over two.
    static func home(in pictures: URL) -> URL {
        func exists(_ url: URL) -> Bool { var isFolder: ObjCBool = false; return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue }
        let home = pictures.appendingPathComponent("Linnet", isDirectory: true), first = pictures.appendingPathComponent("Nature Atlas", isDirectory: true)
        return !exists(home) && exists(first) ? first : home
    }
    static func standard(_ kind: Kind, name: String, in pictures: URL = Self.pictures) -> URL {
        home(in: pictures).appendingPathComponent(folderName(name), isDirectory: true)
            .appendingPathComponent(kind.folderName, isDirectory: true)
    }
    /// Whether the folder is there already; one that is not is made when the assistant ends.
    static func state(_ url: URL) -> String {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? L("已有文件夹") : L("将新建")
    }
    /// "图片 › Linnet › Helen Clark › Originals": the folders as Finder names them, from the home folder or the disk down.
    static func display(_ url: URL) -> String {
        let path = url.standardizedFileURL.path, pictures = Self.pictures.standardizedFileURL.path
        let manager = FileManager.default
        func names(_ base: URL, _ rest: Substring) -> String {
            ([manager.displayName(atPath: base.path)] + rest.split(separator: "/").map(String.init)).joined(separator: " › ")
        }
        if path == pictures || path.hasPrefix(pictures + "/") { return names(Self.pictures, path.dropFirst(pictures.count)) }
        let home = manager.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path.hasPrefix(home + "/") {
            let parts = path.dropFirst(home.count + 1).split(separator: "/", maxSplits: 1)
            return names(URL(fileURLWithPath: home + "/" + (parts.first ?? "")), parts.count > 1 ? parts[1] : "")
        }
        if path.hasPrefix("/Volumes/") { return path.dropFirst("/Volumes/".count).split(separator: "/").joined(separator: " › ") }
        return path
    }
}

/// The home page's three steps (清单、原片、成片) are offered only in a library begun with the setup assistant, to each
/// member until all three are done once. Kept on this Mac, beside the members' folders.
enum FirstSteps {
    private static func key(_ library: UUID) -> String { "firstSteps." + library.uuidString }
    private static func key(_ library: UUID, _ person: UUID) -> String { key(library) + "." + person.uuidString }
    static func begin(_ library: UUID, in defaults: UserDefaults = .standard) { defaults.set(true, forKey: key(library)) }
    static func finish(_ library: UUID, _ person: UUID, in defaults: UserDefaults = .standard) { defaults.set(true, forKey: key(library, person)) }
    static func isOpen(_ library: UUID?, _ person: UUID?, in defaults: UserDefaults = .standard) -> Bool {
        guard let library, let person else { return false }
        return defaults.bool(forKey: key(library)) && !defaults.bool(forKey: key(library, person))
    }
}
