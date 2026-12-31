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
    /// Set once its time was corrected in the app (`corrected(to:)`): what the camera recorded. Never in the scan's own notes.
    public internal(set) var cameraClock: CameraClock?
    /// Set on a finished photo without its original, which an outing identifies in the original's place (`init(work:…)`): what is
    /// said of it is the photo's own, and there are no stars or .xmp. Never in the scan's notes.
    public private(set) var workID: UUID?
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
    public init(work: OutingWork, file: URL?) {
        let values = try? file?.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        self.init(path: Self.workFolder + "/" + work.photoID.uuidString + "/" + work.stem + "." + (file?.pathExtension ?? "jpg"), fileSize: Int64(values?.fileSize ?? 0),
                  modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0, capturedAt: work.capturedAt, subsecond: work.subsecond,
                  latitude: work.latitude, longitude: work.longitude, camera: work.camera)
        workID = work.photoID
    }
    /// No folder of a disk: the first part of such a photo's path.
    static let workFolder = "finished"
    /// Shots are one burst only within one folder; finished photos lie in one here.
    var burstFolder: String { workID == nil ? folder : Self.workFolder }
}

public enum OriginalScanner {
    /// Camera RAW files macOS reads: Nikon, Fujifilm, Canon, Sony, OM System/Olympus, Panasonic, DNG, Pentax, Hasselblad,
    /// Leica, Phase One, Samsung, Epson, Leaf. Star ratings go to an .xmp beside these.
    public static let rawExtensions: Set<String> = ["nef", "nrw", "raf", "cr2", "cr3", "crw", "arw", "srf", "sr2", "orf", "rw2", "dng",
                                                    "pef", "3fr", "fff", "rwl", "iiq", "srw", "erf", "mos"]
    /// Pictures a camera writes itself besides RAW: JPEG, and HEIF (.HIF from Canon, Sony and Fujifilm, .HEIC). Read as
    /// originals when the camera made them and nothing edited them; one beside a RAW of the same name and time is that shot.
    public static let cameraExtensions: Set<String> = ["jpg", "jpeg", "hif", "heic", "heif"]

    /// Lists originals below `root` without following links or opening photo-library packages. Known unchanged files are reused.
    public static func scan(_ root: URL, dates: Set<String>? = nil, known: [String: OriginalPhoto] = [:],
                            progress: (@Sendable (Int) -> Void)? = nil) throws -> [OriginalPhoto] {
        try look(root, dates: dates, known: { known[$0] }, progress: progress).photos
    }

    /// `twins` are the camera pictures beside a RAW that are that same shot (or no original at all): not listed, but
    /// remembered, so that their time is not read again at every look. `known` may name them too. `keep` is handed each file
    /// that had to be opened. What the system hands out for a file is let go before the next: for 296,000 files it came to
    /// more than a gigabyte by the end.
    static func look(_ root: URL, dates: Set<String>? = nil, known: (String) -> OriginalPhoto? = { _ in nil },
                     progress: ((Int) -> Void)? = nil, keep: ((OriginalPhoto) -> Void)? = nil) throws -> (photos: [OriginalPhoto], twins: [OriginalPhoto]) {
        let base = root.standardizedFileURL.path
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw BirdModelError.unreadableImage
        }
        typealias File = (path: String, size: Int64, modified: Double)
        var raws: [File] = [], cameraFiles: [File] = [], ended = false
        while !ended {
            try Task.checkCancellation()
            autoreleasepool {
                guard let next = enumerator.nextObject() else { ended = true; return }
                guard let url = next as? URL else { return }
                let kind = url.pathExtension.lowercased(), isRaw = rawExtensions.contains(kind)
                guard isRaw || cameraExtensions.contains(kind), let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true else { return }
                let full = url.standardizedFileURL.path
                guard full.hasPrefix(base + "/") else { return }
                // A string of its own: one bridged from the system holds on to more than its letters.
                var path = String(full.dropFirst(base.count + 1)); path.makeContiguousUTF8()
                let file = (path, Int64(values.fileSize ?? 0), values.contentModificationDate?.timeIntervalSince1970 ?? 0)
                if isRaw { raws.append(file) } else { cameraFiles.append(file) }
            }
        }
        func stem(_ path: String) -> String { (path as NSString).deletingPathExtension.lowercased() }
        /// When the RAW files a camera picture shares its name with were taken: RAW files are read first. Two kinds of RAW may
        /// share a name.
        let shared = Set(cameraFiles.map { stem($0.path) })
        var rawTimes: [String: [String?]] = [:]
        var result: [OriginalPhoto] = [], twins: [OriginalPhoto] = []
        result.reserveCapacity(raws.count)
        for (index, file) in (raws + cameraFiles).enumerated() {
            try Task.checkCancellation()
            if index % 10 == 0 { progress?(index) }
            autoreleasepool {
                let isRaw = index < raws.count
                let old = known(file.path).flatMap { $0.fileSize == file.size && $0.modified == file.modified ? $0 : nil }
                let photo = old ?? read(root.appendingPathComponent(file.path), path: file.path, size: file.size, modified: file.modified, isRaw: isRaw)
                if old == nil, let photo { keep?(photo) }
                if isRaw { if !shared.isEmpty { let name = stem(file.path); if shared.contains(name) { rawTimes[name, default: []].append(photo?.capturedAt) } } }
                // A camera JPEG next to its RAW is the same shot; a phone's, or another camera's, that happens to have the RAW's
                // name was taken at another time and is a photo of its own.
                else if let times = rawTimes[stem(file.path)], photo == nil || times.contains(where: { isSameShot($0, photo?.capturedAt) }) {
                    twins.append(photo ?? OriginalPhoto(path: file.path, fileSize: file.size, modified: file.modified, capturedAt: nil)); return
                }
                if let photo { result.append(photo) }
            }
        }
        let photos = result.filter { photo in dates == nil || photo.date.map(dates!.contains) == true }.sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
        return (photos, twins)
    }

    /// Whether two files of one name were taken as one shot, by their times (yyyy-MM-ddTHH:mm:ss). A camera writes both in
    /// the same second, or the next; a file that names no time is taken at its name.
    static func isSameShot(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, let one = OutingPlacer.seconds(a), let other = OutingPlacer.seconds(b) else { return true }
        return a.prefix(10) == b.prefix(10) && abs(one - other) <= 2
    }

    /// Whether a JPEG or HEIF is the camera's own: it names a camera and no editing program (Lightroom, Photoshop, ...).
    static func cameraWritten(_ tiff: [CFString: Any]) -> Bool {
        let software = (tiff[kCGImagePropertyTIFFSoftware] as? String ?? "").lowercased()
        // macOS's 照片 signs what it exports "Photos 11.1"; a phone's camera signs with its system's version alone.
        return tiff[kCGImagePropertyTIFFMake] != nil && !["photos ", "on1"].contains(where: software.hasPrefix) && !editors.contains(where: software.contains)
    }
    /// Programs that sign the pictures they export: the makers' own converters too, whose JPEG is a developed RAW.
    private static let editors = [
        "lightroom", "photoshop", "camera raw", "capture one", "affinity", "pixelmator", "photomator", "luminar", "aurora hdr", "skylum", "dxo", "snapseed",
        "nx studio", "capture nx", "viewnx", "digital photo professional", "imaging edge", "om workspace", "olympus workspace", "olympus viewer", "silkypix",
        "x raw studio", "raw file converter", "digital camera utility", "phocus", "rawtherapee", "darktable", "gimp", "imagemagick", "topaz", "acdsee",
        "exposure x", "raw power", "darkroom", "helicon", "zerene", "photoscape", "polarr", "vsco", "picsart", "meitu", "paintshop", "paint.net", "canva",
    ]

    /// The same, read from a file.
    public static func isCameraPicture(_ url: URL) -> Bool {
        guard cameraExtensions.contains(url.pathExtension.lowercased()),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return cameraWritten(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:])
    }

    /// Where a photo's GPS facts put it; nil when they say nothing, or nothing possible.
    static func position(_ gps: [CFString: Any]) -> (latitude: Double, longitude: Double)? {
        func coordinate(_ key: CFString, _ ref: CFString, negative: String) -> Double? {
            guard let value = (gps[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return (gps[ref] as? String)?.uppercased() == negative ? -abs(value) : value
        }
        guard let lat = coordinate(kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef, negative: "S"),
              let lon = coordinate(kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef, negative: "W"),
              abs(lat) <= 90, abs(lon) <= 180, !(lat == 0 && lon == 0) else { return nil }
        return (lat, lon)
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
        let place = position(gps)
        return OriginalPhoto(path: path, fileSize: size, modified: modified, capturedAt: captured,
            subsecond: exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, latitude: place?.latitude, longitude: place?.longitude,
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

    /// The shooting date must match. Time and GPS only choose between outings of that day, and a GPS far from all of them
    /// gives way to a time within one checklist; a doubt is returned, not guessed.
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
        if near.isEmpty {
            // Far from every outing by GPS, but a camera just switched on writes the last place it knew: a shot taken
            // during exactly one of the day's checklists belongs to it all the same.
            let during = same.filter { outing in seconds.map { value in outing.timeWindows.contains { $0.contains(Int(value / 60)) } } ?? false }
            return during.count == 1 ? .placed(during[0].id) : .undecided(same.map(\.id))
        }
        if near.count == 1 { return .placed(near[0].id) }
        // Several outings on one day: the checklist the shot falls in, or the one clearly nearest in time within half an
        // hour (back-to-back lists overlap by that margin, so the nearer one wins); then a clearly nearest place.
        if let seconds {
            let minute = Int(seconds / 60)
            func gap(_ outing: Outing) -> Int? {
                outing.timeWindows.map { minute < $0.lowerBound ? $0.lowerBound - minute : minute > $0.upperBound ? minute - $0.upperBound : 0 }.min()
            }
            // During a checklist a bird was noted in passing at the very minute: the shot is of the checklist.
            func rank(_ outing: Outing, _ gap: Int) -> Int { gap * 2 + (outing.isCasual ? 1 : 0) }
            let gaps = near.compactMap { outing in gap(outing).map { (outing.id, $0, rank(outing, $0)) } }.sorted { $0.2 < $1.2 }
            let clear = gaps.first.flatMap { best in gaps.count == 1 || gaps[1].2 > best.2 ? best : nil }
            if let clear, clear.1 <= marginMinutes { return .placed(clear.0) }
            // Several checklists at one place: a shot between them belongs to the nearer in time.
            if let clear, gaps.count == near.count, Set(near.map(\.id.place)).count == 1 { return .placed(clear.0) }
        }
        let ranked = near.compactMap { outing in distance(outing).map { (outing.id, $0) } }.sorted { $0.1 < $1.1 }
        if ranked.count == near.count, ranked[0].1 + 0.2 < ranked[1].1, ranked[0].1 * 2 < ranked[1].1 { return .placed(ranked[0].0) }
        return .undecided(near.map(\.id))
    }

    /// Whether a position is far from every one of these outings: whatever was taken there is of none of them.
    public static func isAway(latitude: Double?, longitude: Double?, from outings: [Outing]) -> Bool {
        guard let latitude, let longitude, !outings.isEmpty else { return false }
        return outings.allSatisfy { outing in
            guard let a = outing.latitude, let b = outing.longitude else { return false }
            return Outing.kilometers((latitude, longitude), (a, b)) > nearKilometers
        }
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
            if let last = groups.last?.last, last.date == photo.date, last.burstFolder == photo.burstFolder, let a = last.seconds, let b = photo.seconds, (0...2).contains(b - a) { groups[groups.count - 1].append(photo) }
            else { groups.append([photo]) }
        }
        return groups
    }
}
