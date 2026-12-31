import Foundation
import ImageIO

/// When a photo file says it was taken, and with what, read from its metadata without decoding the picture.
public struct ShotFacts: Sendable, Equatable {
    /// Camera clock, yyyy-MM-ddTHH:mm:ss; nil when the file names no time.
    public let time: String?
    public let subsecond: String?
    public let make: String?
    public let model: String?
    /// Where it was taken, when the file says so.
    public let latitude: Double?
    public let longitude: Double?
    public init(time: String?, subsecond: String? = nil, make: String? = nil, model: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.time = time; self.subsecond = subsecond; self.make = make; self.model = model; self.latitude = latitude; self.longitude = longitude
    }
    init(_ url: URL) {
        let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
        let exif = properties?[kCGImagePropertyExifDictionary as String] as? [String: Any], tiff = properties?[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        var time: String?
        if let text = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String, text.count == 19 {
            let day = String(text.prefix(10)).replacingOccurrences(of: ":", with: "-")
            if day.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil, day != "0000-00-00" { time = day + "T" + text.suffix(8) }
        }
        let place = OriginalScanner.position(properties?[kCGImagePropertyGPSDictionary as String] as? [CFString: Any] ?? [:])
        self.init(time: time, subsecond: exif?[kCGImagePropertyExifSubsecTimeOriginal as String] as? String,
                  make: tiff?[kCGImagePropertyTIFFMake as String] as? String, model: tiff?[kCGImagePropertyTIFFModel as String] as? String,
                  latitude: place?.latitude, longitude: place?.longitude)
    }
    /// The camera's photos have one clock between them; files that name no camera are taken together.
    public var camera: String { ShotMatch.camera(model) ?? "" }
}

/// What the clocks of photos about to be added are put right to: what was said of the very same photos before (a copy that
/// was stopped goes on as it began), or what is said now for all of one camera's.
public struct CaptureCorrections: Sendable {
    let known: CorrectedOriginals
    /// Seconds to add, by `ShotFacts.camera`; 0 takes back what was said before.
    public var shifts: [String: Int] = [:]
    init(known: CorrectedOriginals) { self.known = known }
    public init() { known = CorrectedOriginals([]) }

    /// `stem`: the file's name; in the folder it may have a number after it ("DSC_0001 2").
    func time(of stem: String, _ facts: ShotFacts) -> String? {
        guard let time = facts.time else { return nil }
        if let shift = shifts[facts.camera] { return shift == 0 ? nil : CaptureClock.moved(time, by: shift) }
        let name = stem.precomposedStringWithCanonicalMapping.lowercased()
        return known.byCameraTime[time]?.first { one in
            one.stem == name || one.stem.hasPrefix(name + " ") && Int(one.stem.dropFirst(name.count + 1)) != nil
        }?.time
    }
}

/// One camera's photos, among those about to be added, of an outing or of a day without one, and the time they span.
public struct CameraTimes: Sendable, Equatable, Identifiable {
    /// `ShotFacts.camera`; empty for files that name none.
    public let id: String
    public let make: String
    public let model: String
    public let count: Int
    /// The first by the camera's clock, and what it says.
    public let first: First
    public let firstTime: String
    /// First and last as they will be, put right or not.
    public let start: String
    public let end: String
    /// Seconds all of them are moved by; 0 when none is. Nil when they differ, or only some are.
    public let shift: Int?

    /// A file, or a finished photo in the library.
    public struct First: Sendable, Equatable {
        public let name: String
        public let url: URL?
        public let work: UUID?
        init(url: URL) { name = url.deletingPathExtension().lastPathComponent; self.url = url; work = nil }
        init(name: String, url: URL?) { self.name = name; self.url = url; work = nil }
        init(_ photo: OutingWork) { name = photo.stem; url = nil; work = photo.photoID }
    }
    /// `id` of the camera a photo names.
    public static func key(_ model: String?) -> String { ShotMatch.camera(model) ?? "" }
    private struct Shot { let first: First; let time: String; let right: String }

    /// Photos without a time have none to put right. A RAW and the picture its camera made beside it are one photo.
    public static func of(_ plan: OriginalsCopyPlan) -> [CameraTimes] {
        var shots: [String: [Shot]] = [:], facts: [String: ShotFacts] = [:], seen = Set<String>()
        for item in plan.items {
            guard let fact = plan.facts[item.source], let time = fact.time, seen.insert(item.folder + "/" + (item.name as NSString).deletingPathExtension.lowercased()).inserted else { continue }
            shots[fact.camera, default: []].append(Shot(first: First(url: item.source), time: time, right: item.corrected ?? time)); if facts[fact.camera] == nil { facts[fact.camera] = fact }
        }
        return summed(shots) { (facts[$0]?.make ?? "", facts[$0]?.model ?? "") }
    }
    /// Of photos in the library: originals, and finished photos without one here, by what each camera recorded.
    public static func of(_ originals: [OriginalPhoto], works: [OutingWork] = [], url: (OriginalPhoto) -> URL? = { _ in nil }) -> [CameraTimes] {
        var shots: [String: [Shot]] = [:], models: [String: String] = [:]
        func add(_ camera: String?, _ first: First, _ time: String?, _ right: String?) {
            guard let time, let right else { return }
            let key = key(camera)
            shots[key, default: []].append(Shot(first: first, time: String(time.prefix(19)), right: String(right.prefix(19)))); if models[key] == nil { models[key] = camera }
        }
        for photo in originals { add(photo.camera, First(name: photo.stem, url: url(photo)), photo.cameraTime, photo.capturedAt) }
        for work in works { add(work.camera, First(work), work.fileTime, work.capturedAt) }
        return summed(shots) { ("", models[$0] ?? "") }
    }
    /// Several cameras' as one, where all are moved by as much.
    public static func together(_ cameras: [CameraTimes]) -> CameraTimes? {
        guard let first = cameras.min(by: { ($0.firstTime, $0.first.name) < ($1.firstTime, $1.first.name) }), let start = cameras.map(\.start).min(), let end = cameras.map(\.end).max() else { return nil }
        return CameraTimes(id: first.id, make: first.make, model: first.model, count: cameras.reduce(0) { $0 + $1.count }, first: first.first, firstTime: first.firstTime, start: start, end: end, shift: Set(cameras.map(\.shift)).count == 1 ? first.shift : nil)
    }
    private static func summed(_ shots: [String: [Shot]], _ camera: (String) -> (make: String, model: String)) -> [CameraTimes] {
        shots.map { key, list in
            let first = list.min { ($0.time, $0.first.name) < ($1.time, $1.first.name) }!, rights = list.map(\.right), camera = camera(key)
            let shifts = Set(list.map { shot in CaptureClock.seconds(shot.right).flatMap { right in CaptureClock.seconds(shot.time).map { right - $0 } } })
            return CameraTimes(id: key, make: camera.make, model: camera.model.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))), count: list.count, first: first.first, firstTime: first.time,
                               start: rights.min()!, end: rights.max()!, shift: shifts.count == 1 ? shifts.first! : nil)
        }.sorted { ($1.count, $0.id) < ($0.count, $1.id) }
    }
}
