import Foundation

/// The photos about to be added that were taken on one day, and where they go: the page that checks them speaks of days and
/// outings, not of files and folders.
public struct AddedDay: Sendable, Equatable, Identifiable {
    public struct Placed: Sendable, Equatable {
        public let outing: OutingKey
        public let count: Int
        public init(outing: OutingKey, count: Int) { self.outing = outing; self.count = count }
    }
    /// What becomes of the photos that belong to no outing by themselves.
    public enum Choice: Sendable, Equatable {
        /// An outing is made of them.
        case create
        case outing(OutingKey)
        /// They wait among the photos of no outing.
        case later
    }
    /// yyyy-MM-dd; nil for photos that name no time.
    public let date: String?
    public var id: String { date ?? "" }
    /// One file for each photo, in the order taken: a RAW stands for the camera's JPEG beside it.
    public let files: [URL]
    /// How many of them are finished pictures.
    public let works: Int
    /// "11:46" of the first and the last.
    public let start: String?
    public let end: String?
    /// Where time and place put them, the outing with most first.
    public let placed: [Placed]
    /// The outings of that day.
    public let outings: [OutingKey]
    /// Taken far from every one of those.
    public let away: Int
    /// The camera's clock is ahead of today.
    public let isFuture: Bool
    /// The clocks of its cameras are to be put right first: ahead for all they took. Where only some of a camera's photos are
    /// ahead of today, that would move the right ones too, and those are dated by themselves later.
    public var clockIsOff = false
    /// The places an outing each would be made of: of all its photos on a day without one, else of those taken far from the day's outings.
    public var spots: [PhotoSpot] = []

    public var count: Int { files.count }
    public var left: Int { count - placed.reduce(0) { $0 + $1.count } }
    /// Whether an outing can be made of what is left: photos of a day without one, or taken somewhere else.
    public var makesOuting: Bool { date != nil && !isFuture && left > 0 && (outings.isEmpty || away > 0) }
    /// A day without a checklist is an outing of its own, unless the person says otherwise.
    public var preset: Choice { makesOuting && outings.isEmpty ? .create : .later }

    /// The photos of a plan by day, the latest first, those without a time last. `pairs`: the camera's JPEG/HEIF beside a RAW.
    public static func sort(originals: OriginalsCopyPlan, pairs: [URL], works: [URL], outings: [Outing], today: String) -> [AddedDay] {
        /// `camera`: nil for a finished picture, whose clock is not put right here.
        struct Shot {
            let file: URL; let time: String?; let part: String; let latitude: Double?; let longitude: Double?; let camera: String?
            var isWork: Bool { camera == nil }
            var date: String? { time.map { String($0.prefix(10)) } }
        }
        let companions = originals.companions(among: pairs)
        var shots = originals.items.filter { !companions.contains($0.source) }.map { item in
            let facts = originals.facts[item.source] ?? ShotFacts(item.source)
            return Shot(file: item.source, time: item.corrected ?? facts.time, part: facts.subsecond ?? "", latitude: facts.latitude, longitude: facts.longitude, camera: facts.camera)
        }
        shots += works.map { file in
            let facts = ShotFacts(file)
            return Shot(file: file, time: facts.time, part: facts.subsecond ?? "", latitude: facts.latitude, longitude: facts.longitude, camera: nil)
        }
        let days = Dictionary(grouping: outings, by: \.date), limit = UnplacedPhotos.latestDay(today)
        let right = Set(shots.filter { $0.date.map { $0 <= limit } ?? false }.compactMap(\.camera))
        return Dictionary(grouping: shots, by: \.date).map { date, shots in
            let shots = shots.sorted { ($0.time ?? "", $0.part, $0.file.path) < ($1.time ?? "", $1.part, $1.file.path) }
            let same = date.flatMap { days[$0] } ?? []
            var counts: [OutingKey: Int] = [:], away = 0, lone: [Shot] = []
            for shot in shots {
                switch OutingPlacer.place(date: date, seconds: OutingPlacer.seconds(shot.time, subsecond: shot.part), latitude: shot.latitude, longitude: shot.longitude, in: same) {
                case .placed(let key): counts[key, default: 0] += 1
                case .undecided(let keys): if OutingPlacer.isAway(latitude: shot.latitude, longitude: shot.longitude, from: same.filter { keys.contains($0.id) }) { away += 1; lone.append(shot) }
                case .noOuting: lone.append(shot)
                case .noDate: break
                }
            }
            let isFuture = date.map { $0 > limit } ?? false, cameras = Set(shots.compactMap(\.camera))
            func clock(_ shot: Shot?) -> String? { shot?.time.flatMap { $0.count >= 16 ? String($0.dropFirst(11).prefix(5)) : nil } }
            // Those of a day in the order the outings list has them, unless one got more.
            let placed = same.compactMap { outing in counts[outing.id].map { Placed(outing: outing.id, count: $0) } }.enumerated()
                .sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)
            let spots = isFuture ? [] : PhotoSpot.split(lone, position: { shot in shot.latitude.flatMap { a in shot.longitude.map { (a, $0) } } }, seconds: { $0.time.flatMap(CaptureClock.seconds) }).enumerated().map { index, place in
                PhotoSpot(id: "\(date ?? "")|\(index)", count: place.shots.count, latitude: place.center?.0, longitude: place.center?.1,
                          folder: PhotoPlace.name(ofFolders: place.shots.map { $0.file.deletingLastPathComponent().lastPathComponent }))
            }
            return AddedDay(date: date, files: shots.map(\.file), works: shots.filter(\.isWork).count, start: clock(shots.first), end: clock(shots.last),
                            placed: placed, outings: same.map(\.id), away: away, isFuture: isFuture, clockIsOff: isFuture && !cameras.isEmpty && cameras.isDisjoint(with: right), spots: spots)
        }.sorted { ($0.date ?? "") > ($1.date ?? "") }
    }
}

extension OriginalsCopyPlan {
    /// Of these camera pictures, those copied with their RAW: one photo in two files. One whose RAW is there already comes as itself.
    public func companions(among pairs: [URL]) -> Set<URL> {
        let pairs = Set(pairs), raws = Set(items.filter { !pairs.contains($0.source) }.map { $0.source.deletingPathExtension().path.lowercased() })
        return Set(items.map(\.source).filter { pairs.contains($0) && raws.contains($0.deletingPathExtension().path.lowercased()) })
    }
}
