import Foundation
import ImageIO

/// A RAW or camera file that stays where the user keeps it. Only its path and header facts are remembered.
public struct OriginalPhoto: Codable, Hashable, Sendable, Identifiable {
    public let path: String
    public let fileSize: Int64
    public let modified: Double
    /// Camera clock, yyyy-MM-ddTHH:mm:ss, never shifted by a guessed time zone.
    public let capturedAt: String?
    public let subsecond: String?
    public let latitude: Double?
    public let longitude: Double?
    public let camera: String?
    public var id: String { path }
    public var date: String? { capturedAt.map { String($0.prefix(10)) } }
    public var stem: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    var seconds: Double? { OutingPlacer.seconds(capturedAt, subsecond: subsecond) }
    public init(path: String, fileSize: Int64, modified: Double, capturedAt: String?, subsecond: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil, camera: String? = nil) {
        self.path = path; self.fileSize = fileSize; self.modified = modified; self.capturedAt = capturedAt
        self.subsecond = subsecond; self.latitude = latitude; self.longitude = longitude; self.camera = camera
    }
}

public enum OriginalScanner {
    /// Camera RAW files macOS reads: Nikon, Fujifilm, Canon, Sony, OM System/Olympus, Panasonic, DNG, Pentax, Hasselblad,
    /// Leica, Phase One, Samsung, Epson, Leaf. Star ratings go to an .xmp beside these.
    public static let rawExtensions: Set<String> = ["nef", "nrw", "raf", "cr2", "cr3", "crw", "arw", "srf", "sr2", "orf", "rw2", "dng",
                                                    "pef", "3fr", "fff", "rwl", "iiq", "srw", "erf", "mos"]
    /// Pictures a camera writes itself besides RAW: JPEG, and HEIF (.HIF from Canon, Sony and Fujifilm, .HEIC). Read as
    /// originals when the camera made them and nothing edited them; one beside a RAW of the same name is that shot.
    public static let cameraExtensions: Set<String> = ["jpg", "jpeg", "hif", "heic", "heif"]

    /// Lists originals below `root` without following links or opening photo-library packages. Known unchanged files are reused.
    public static func scan(_ root: URL, dates: Set<String>? = nil, known: [String: OriginalPhoto] = [:],
                            progress: (@Sendable (Int) -> Void)? = nil) throws -> [OriginalPhoto] {
        let base = root.standardizedFileURL.path
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw BirdModelError.unreadableImage
        }
        var raws: [(URL, Int64, Double)] = [], cameraFiles: [(URL, Int64, Double)] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let kind = url.pathExtension.lowercased()
            guard rawExtensions.contains(kind) || cameraExtensions.contains(kind), let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let entry = (url, Int64(values.fileSize ?? 0), values.contentModificationDate?.timeIntervalSince1970 ?? 0)
            if rawExtensions.contains(kind) { raws.append(entry) } else { cameraFiles.append(entry) }
        }
        let rawStems = Set(raws.map { $0.0.deletingPathExtension().path.lowercased() })
        var result: [OriginalPhoto] = []
        for (index, (url, size, modified)) in (raws + cameraFiles).enumerated() {
            try Task.checkCancellation()
            let isRaw = rawExtensions.contains(url.pathExtension.lowercased())
            // A camera JPEG next to its RAW is the same shot.
            if !isRaw, rawStems.contains(url.deletingPathExtension().path.lowercased()) { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(base + "/") else { continue }
            let path = String(full.dropFirst(base.count + 1))
            if let old = known[path], old.fileSize == size, old.modified == modified { result.append(old) }
            else if let photo = autoreleasepool(invoking: { read(url, path: path, size: size, modified: modified, isRaw: isRaw) }) { result.append(photo) }
            if index % 50 == 0 { progress?(index) }
        }
        return result.filter { photo in dates == nil || photo.date.map(dates!.contains) == true }.sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
    }

    /// Whether a JPEG or HEIF is the camera's own: it names a camera and no editing program (Lightroom, Photoshop, ...).
    static func cameraWritten(_ tiff: [CFString: Any]) -> Bool {
        let software = (tiff[kCGImagePropertyTIFFSoftware] as? String ?? "").lowercased()
        return tiff[kCGImagePropertyTIFFMake] != nil && !["lightroom", "photoshop", "capture one", "affinity", "pixelmator", "luminar", "dxo", "snapseed"].contains(where: software.contains)
    }

    /// The same, read from a file.
    public static func isCameraPicture(_ url: URL) -> Bool {
        guard cameraExtensions.contains(url.pathExtension.lowercased()),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return cameraWritten(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:])
    }

    private static func read(_ url: URL, path: String, size: Int64, modified: Double, isRaw: Bool) -> OriginalPhoto? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any] else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        // Exported pictures are works, not originals.
        if !isRaw, !cameraWritten(tiff) { return nil }
        var captured: String?
        if let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let value = Array(text)
            if value.count == 19, text.filter(\.isNumber).count == 14, text.filter(\.isNumber) != "00000000000000" {
                let day = String(value[0..<10]).replacingOccurrences(of: ":", with: "-"), time = String(value[11..<19])
                captured = day + "T" + time
            }
        }
        func coordinate(_ key: CFString, _ ref: CFString, negative: String) -> Double? {
            guard let value = (gps[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return (gps[ref] as? String)?.uppercased() == negative ? -abs(value) : value
        }
        let lat = coordinate(kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef, negative: "S")
        let lon = coordinate(kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef, negative: "W")
        let valid = lat.map { abs($0) <= 90 } == true && lon.map { abs($0) <= 180 } == true && !(lat == 0 && lon == 0)
        return OriginalPhoto(path: path, fileSize: size, modified: modified, capturedAt: captured,
            subsecond: exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, latitude: valid ? lat : nil, longitude: valid ? lon : nil,
            camera: tiff[kCGImagePropertyTIFFModel] as? String)
    }
}

public enum OriginalPlacement: Equatable, Sendable {
    case placed(OutingKey)
    case undecided([OutingKey])
    case noOuting
    case noDate
}

public enum OutingPlacer {
    static let nearKilometers = 5.0, marginMinutes = 30

    /// The shooting date must match. Time and GPS only choose between outings of that day; a doubt is returned, not guessed.
    public static func place(_ photo: OriginalPhoto, in outings: [Outing]) -> OriginalPlacement {
        place(date: photo.date, seconds: photo.seconds, latitude: photo.latitude, longitude: photo.longitude, in: outings)
    }

    /// The same rule for anything with a shooting time and perhaps a position, such as a finished JPEG.
    public static func place(date: String?, seconds: Double?, latitude: Double?, longitude: Double?, in outings: [Outing]) -> OriginalPlacement {
        guard let date else { return .noDate }
        let same = outings.filter { $0.date == date }
        guard !same.isEmpty else { return .noOuting }
        func distance(_ outing: Outing) -> Double? {
            guard let a = latitude, let b = longitude, let c = outing.latitude, let d = outing.longitude else { return nil }
            return Outing.kilometers((a, b), (c, d))
        }
        let near = same.filter { distance($0).map { $0 <= nearKilometers } ?? true }
        if near.isEmpty { return .undecided(same.map(\.id)) }
        if near.count == 1 { return .placed(near[0].id) }
        // Several outings on one day: the checklist the shot falls in, or the one clearly nearest in time within half an
        // hour (back-to-back lists overlap by that margin, so the nearer one wins); then a clearly nearest place.
        if let seconds {
            let minute = Int(seconds / 60)
            func gap(_ outing: Outing) -> Int? {
                outing.timeWindows.map { minute < $0.lowerBound ? $0.lowerBound - minute : minute > $0.upperBound ? minute - $0.upperBound : 0 }.min()
            }
            let gaps = near.compactMap { outing in gap(outing).map { (outing.id, $0) } }.sorted { $0.1 < $1.1 }
            let clear = gaps.first.flatMap { best in gaps.count == 1 || gaps[1].1 > best.1 ? best : nil }
            if let clear, clear.1 <= marginMinutes { return .placed(clear.0) }
            // Several checklists at one place: a shot between them belongs to the nearer in time.
            if let clear, gaps.count == near.count, Set(near.map(\.id.place)).count == 1 { return .placed(clear.0) }
        }
        let ranked = near.compactMap { outing in distance(outing).map { (outing.id, $0) } }.sorted { $0.1 < $1.1 }
        if ranked.count == near.count, ranked[0].1 + 0.2 < ranked[1].1, ranked[0].1 * 2 < ranked[1].1 { return .placed(ranked[0].0) }
        return .undecided(near.map(\.id))
    }

    /// Seconds since midnight of a camera time, yyyy-MM-ddTHH:mm:ss, with its fraction when there is one.
    public static func seconds(_ capturedAt: String?, subsecond: String? = nil) -> Double? {
        guard let capturedAt, capturedAt.count >= 19 else { return nil }
        let t = capturedAt.dropFirst(11).prefix(8).split(separator: ":").compactMap { Double($0) }
        guard t.count == 3 else { return nil }
        return t[0] * 3600 + t[1] * 60 + t[2] + (subsecond.flatMap { Double("0." + $0) } ?? 0)
    }

    /// Consecutive shots no more than two seconds apart.
    public static func bursts(_ photos: [OriginalPhoto]) -> [[OriginalPhoto]] {
        var groups: [[OriginalPhoto]] = []
        for photo in photos {
            if let last = groups.last?.last, last.date == photo.date, last.folder == photo.folder, let a = last.seconds, let b = photo.seconds, (0...2).contains(b - a) { groups[groups.count - 1].append(photo) }
            else { groups.append([photo]) }
        }
        return groups
    }
}
