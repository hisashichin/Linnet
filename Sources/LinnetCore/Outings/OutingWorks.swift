import Foundation

/// A finished photo as the outings count it: when and where it was taken, and what it was named.
public struct OutingWork: Equatable, Sendable, Identifiable {
    public struct Species: Equatable, Sendable {
        public let taxonID: UUID
        public let taxon: TaxonFields
        public let ebirdCode: String?
        public init(taxonID: UUID, taxon: TaxonFields, ebirdCode: String?) { self.taxonID = taxonID; self.taxon = taxon; self.ebirdCode = ebirdCode }
    }
    public let photoID: UUID
    /// Its file name without the extension.
    public let stem: String
    /// yyyy-MM-ddTHH:mm:ss, the corrected time when it has one.
    public let capturedAt: String?
    public let subsecond: String?
    /// What the file itself says, where `capturedAt` was corrected; and the camera it names.
    public let fileTime: String?
    public let camera: String?
    public let latitude: Double?
    public let longitude: Double?
    public let species: [Species]
    /// Marked in the app as not showing a bird.
    public let isNonBird: Bool
    public var id: UUID { photoID }
    public var date: String? { capturedAt.map { String($0.prefix(10)) } }
    /// Nothing is left to say about what it shows.
    public var isNamed: Bool { isNonBird || !species.isEmpty }
    public init(photoID: UUID, stem: String, capturedAt: String?, subsecond: String? = nil, fileTime: String? = nil, camera: String? = nil, latitude: Double? = nil, longitude: Double? = nil, species: [Species] = [], isNonBird: Bool = false) {
        self.photoID = photoID; self.stem = stem; self.capturedAt = capturedAt; self.subsecond = subsecond
        self.fileTime = fileTime ?? capturedAt; self.camera = camera
        self.latitude = latitude; self.longitude = longitude; self.species = species; self.isNonBird = isNonBird
    }
    /// The seconds it may have been taken in, for finding its original: what its file says, then what was said by hand.
    var seconds: [String] {
        let file = fileTime.map { String($0.prefix(19)) }, said = capturedAt.map { String($0.prefix(19)) }
        return [file, said == file ? nil : said].compactMap { $0 }
    }
}

/// Finds the original a finished photo was made from (see `ShotMatch`), as a species is carried over to it.
struct WorkOriginals: Sendable {
    private var found: [UUID: OriginalPhoto] = [:]
    init(_ photos: [OriginalPhoto], of works: [OutingWork]) {
        let wanted = Set(works.flatMap(\.seconds))
        guard !wanted.isEmpty, !photos.isEmpty else { return }
        // Only originals of a second some work was taken in are kept: a folder may hold tens of thousands.
        var bySecond: [String: [OriginalPhoto]] = [:]
        for photo in photos {
            let now = photo.capturedAt, camera = photo.cameraTime
            if let now, wanted.contains(now) { bySecond[now, default: []].append(photo) }
            if let camera, camera != now, wanted.contains(camera) { bySecond[camera, default: []].append(photo) }
        }
        var left: [String: [(work: OutingWork, seconds: [Int], camera: String)]] = [:]
        for work in works {
            let fraction = work.subsecond.map(OriginalIdentity.fraction) ?? ""
            if let photo = work.seconds.lazy.compactMap({ time in bySecond[time]?.first { OriginalIdentity.isWork(named: work.stem, fraction: fraction, of: $0.stem, fraction: $0.subsecond ?? "") } }).first { found[work.photoID] = photo }
            else if !fraction.isEmpty, let camera = ShotMatch.camera(work.camera) { left[fraction, default: []].append((work, work.seconds.compactMap(CaptureClock.seconds), camera)) }
        }
        guard !left.isEmpty else { return }
        // Years of originals are gone through here: what is a number is compared before any name.
        var near: [UUID: [OriginalPhoto]] = [:], parts: [String: String] = [:], cameras: [String: String?] = [:]
        for photo in photos {
            guard let part = photo.subsecond, let model = photo.camera else { continue }
            let fraction = parts[part] ?? { let read = OriginalIdentity.fraction(part); parts[part] = read; return read }()
            guard let some = left[fraction] else { continue }
            guard let now = photo.capturedAt.flatMap(CaptureClock.seconds) ?? photo.cameraTime.flatMap(CaptureClock.seconds) else { continue }
            let clock = photo.isTimeCorrected ? photo.cameraTime.flatMap(CaptureClock.seconds) ?? now : now
            var camera: String?, stem: String?
            for (work, seconds, theirs) in some where seconds.contains(where: { abs($0 - now) <= ShotMatch.farthest || abs($0 - clock) <= ShotMatch.farthest }) {
                if camera == nil { camera = cameras[model] ?? { let read = ShotMatch.camera(model); cameras[model] = .some(read); return read }() }
                guard camera == theirs else { continue }
                let name = stem ?? photo.stem; stem = name
                // An export under the original's own name ends as it does.
                if work.stem.utf8.count == name.utf8.count, work.stem.utf8.last != name.utf8.last { continue }
                if OriginalIdentity.isWork(named: work.stem, fraction: fraction, of: name, fraction: fraction) { near[work.photoID, default: []].append(photo) }
            }
        }
        // A copy of the same original in another folder is no second answer.
        for (id, list) in near where Set(list.map(OriginalIdentity.init)).count == 1 { found[id] = list[0] }
    }
    func original(of work: OutingWork) -> OriginalPhoto? { found[work.photoID] }
}

/// Sorts a member's finished photos into their outings. One made from an original that is there goes with it; any other by
/// what a person said, then by its own shooting time and position.
public struct WorksSorter: Sendable {
    private let days: [String: [Outing]]
    private let order: [OutingKey: Int]
    private let index: OutingIndex
    private let links: [UUID: Set<OutingKey>]
    /// `links` is what a person said (`photoOutingLinks`).
    public init(outings: [Outing], links: [UUID: Set<OutingKey>] = [:]) {
        days = Dictionary(grouping: outings, by: \.date); self.links = links
        index = OutingIndex(outings)
        order = Dictionary(outings.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    /// By itself, whatever its original.
    public func place(_ work: OutingWork) -> OriginalPlacement {
        let linked = Set((links[work.photoID] ?? []).compactMap { index[$0] }).sorted { order[$0]! < order[$1]! }
        if linked.count == 1 { return .placed(linked[0]) }
        if linked.count > 1 { return .undecided(linked) }
        guard let date = work.date else { return .noDate }
        guard let same = days[date] else { return .noOuting }
        return OutingPlacer.place(date: date, seconds: OutingPlacer.seconds(work.capturedAt, subsecond: work.subsecond), latitude: work.latitude, longitude: work.longitude, in: same)
    }

    public struct Sorted: Sendable {
        public var placed: [OutingKey: [OutingWork]] = [:]
        /// Of no outing, and without an original among the ones given that is of none either: that one stands for them both.
        public var unplaced: [(work: OutingWork, placement: OriginalPlacement)] = []
        /// Those placed that no original given was found for: they are named by themselves.
        public var alone: Set<UUID> = []
        public init() {}
    }
    /// `originals` with the outing each went to (nil for none).
    public func sort(_ works: [OutingWork], originals: [(photo: OriginalPhoto, outing: OutingKey?)]) -> Sorted {
        var result = Sorted()
        guard !works.isEmpty else { return result }
        let index = WorkOriginals(originals.map(\.photo), of: works)
        var homes: [String: OutingKey] = [:]
        for item in originals { if let outing = item.outing { homes[item.photo.id] = outing } }
        for work in works.sorted(by: OutingWork.earlier) {
            let original = index.original(of: work)
            if original == nil { result.alone.insert(work.photoID) }
            // One a person gave a time of its own, unlike its original's, is where that time puts it.
            let apart = work.fileTime != work.capturedAt && original?.capturedAt != work.capturedAt
            if !apart, let home = original.flatMap({ homes[$0.id] }) { result.placed[home, default: []].append(work); continue }
            switch place(work) {
            case .placed(let key): result.placed[key, default: []].append(work)
            case let other: if original == nil || apart { result.unplaced.append((work, other)) }
            }
        }
        return result
    }
}

extension OutingWork {
    static func earlier(_ a: OutingWork, _ b: OutingWork) -> Bool { (a.capturedAt ?? "", a.subsecond ?? "", a.stem, a.photoID.uuidString) < (b.capturedAt ?? "", b.subsecond ?? "", b.stem, b.photoID.uuidString) }
}

/// What a photo's facts say of where it was taken, kept while the photo stays as it is.
struct WorkPosition: Sendable { let revision: Int64; let latitude: Double?; let longitude: Double?; let camera: String? }

extension LibraryStore {
    /// This person's finished photos (of one day), oldest first: which originals became works, and the works that have none.
    public func outingWorks(personID: UUID, date: String? = nil) throws -> [OutingWork] {
        let db = try connection()
        return try db.readTransaction {
            let taken = "COALESCE(p.corrected_capture_local,p.capture_local)", person = SQLiteValue.text(personID.uuidString)
            let scope = "p.deleted_at IS NULL AND p.media_role='personal' AND p.file_state='ready' AND p.photographer_person_id=?" + (date == nil ? "" : " AND substr(\(taken),1,10)=?")
            let values = [person] + (date.map { [.text($0)] } ?? [])
            let rows = try db.query("SELECT p.id,p.original_filename,p.subsecond,p.revision,p.capture_local,\(taken) AS at,EXISTS(SELECT 1 FROM photo_non_birds nb WHERE nb.photo_id=p.id) AS non_bird FROM photos p WHERE " + scope, values)
            guard !rows.isEmpty else { return [] }
            // The camera's facts are long, and thousands of them take a while to read: only those of new or changed photos.
            let unknown = try rows.compactMap { row -> String? in let id = try row.uuid("id"); return try workPositions[id]?.revision == row.integer("revision") ? nil : id.uuidString }
            if !unknown.isEmpty {
                let ids = String(decoding: try JSONEncoder().encode(unknown), as: UTF8.self), gps = "json_extract(exif_json,'$.\"{GPS}\"."
                for row in try db.query("SELECT id,revision,\(gps)Latitude') AS a,\(gps)LatitudeRef') AS ar,\(gps)Longitude') AS o,\(gps)LongitudeRef') AS lr,json_extract(exif_json,'$.\"{TIFF}\".Model') AS model FROM photos WHERE id IN (SELECT value FROM json_each(?))", [.text(ids)]) {
                    func degrees(_ name: String, _ ref: String, negative: String, limit: Double) -> Double? {
                        guard let value = try? row.optionalDouble(name), value.isFinite, abs(value) <= limit else { return nil }
                        return (try? row.optionalString(ref))?.uppercased() == negative ? -abs(value) : value
                    }
                    let a = degrees("a", "ar", negative: "S", limit: 90), b = degrees("o", "lr", negative: "W", limit: 180), known = a != nil && b != nil && !(a == 0 && b == 0)
                    workPositions[try row.uuid("id")] = WorkPosition(revision: try row.integer("revision"), latitude: known ? a : nil, longitude: known ? b : nil, camera: try? row.optionalString("model"))
                }
            }
            var codes: [UUID: String] = [:], taxa: [UUID: TaxonFields] = [:], named: [UUID: [OutingWork.Species]] = [:]
            for row in try db.query("SELECT taxon_id,source_taxon_id FROM taxon_source_mappings WHERE source='ebird' AND status='confirmed' AND taxon_id IS NOT NULL AND source_taxon_id IS NOT NULL AND deleted_at IS NULL ORDER BY taxonomy_version") {
                codes[try row.uuid("taxon_id")] = try row.string("source_taxon_id")
            }
            for row in try db.query("SELECT pt.photo_id,pt.taxon_id FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL WHERE pt.deleted_at IS NULL AND " + scope + " ORDER BY pt.created_at,pt.id", values) {
                let id = try row.uuid("taxon_id")
                if taxa[id] == nil { taxa[id] = try ArchiveRepository.record(TaxonFields.self, id: id, in: db).fields }
                named[try row.uuid("photo_id"), default: []].append(.init(taxonID: id, taxon: taxa[id]!, ebirdCode: codes[id]))
            }
            return try rows.map { row in
                let id = try row.uuid("id"), position = workPositions[id]
                return OutingWork(photoID: id, stem: ((try row.string("original_filename")) as NSString).deletingPathExtension, capturedAt: try row.optionalString("at"), subsecond: try row.optionalString("subsecond"), fileTime: try row.optionalString("capture_local"), camera: position?.camera,
                                  latitude: position?.latitude, longitude: position?.longitude, species: named[id] ?? [], isNonBird: try row.integer("non_bird") == 1)
            }.sorted(by: OutingWork.earlier)
        }
    }
}
