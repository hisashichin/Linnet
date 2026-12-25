import Foundation

/// A folder a person chose by hand for one outing. Its photos belong to that outing whatever their date or position,
/// unless only the ones taken on the outing's day were wanted.
public struct OutingFolder: Codable, Hashable, Sendable {
    public let path: String
    public let onlyOutingDate: Bool
    public init(path: String, onlyOutingDate: Bool) { self.path = path; self.onlyOutingDate = onlyOutingDate }
}

public enum OutingFolders {
    /// The file a photo stands for, its path being relative to `root`.
    public static func file(_ photo: OriginalPhoto, root: URL) -> URL { root.appendingPathComponent(photo.path).standardizedFileURL }

    /// Whether the photo lies anywhere below one of the folders.
    public static func contains(_ photo: OriginalPhoto, root: URL, folders: [String]) -> Bool {
        let path = file(photo, root: root).path
        return folders.contains { folder in
            let base = URL(fileURLWithPath: folder).standardizedFileURL.path
            return path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }

    /// The photos the folders give an outing on `date`.
    public static func photos(_ photos: [OriginalPhoto], root: URL, folders: [OutingFolder], date: String) -> [OriginalPhoto] {
        photos.filter { photo in
            folders.contains { folder in contains(photo, root: root, folders: [folder.path]) && (!folder.onlyOutingDate || photo.date == date) }
        }
    }
}

extension OriginalPhoto {
    /// The same facts under another path, for when the folder it is counted from changes.
    func moved(to path: String) -> OriginalPhoto {
        OriginalPhoto(path: path, fileSize: fileSize, modified: modified, capturedAt: capturedAt, subsecond: subsecond,
                      latitude: latitude, longitude: longitude, camera: camera)
    }
}

extension OriginalsCache {
    /// One cache for every folder chosen by hand, wherever it is. Paths run from the top of the disk, so photos of
    /// different folders never share an id, and a folder chosen for two outings is read once.
    public static func chosenFolders(directory: URL? = nil) -> OriginalsCache {
        let disk = URL(fileURLWithPath: "/", isDirectory: true)
        // The app's own is one copy, read by the atlas and written by the outings page.
        return directory == nil ? shared(root: disk) : OriginalsCache(root: disk, directory: directory)
    }
}
