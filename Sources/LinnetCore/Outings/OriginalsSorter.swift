import Foundation

/// The camera's own time of an original whose time was corrected in the app; nil inside when it recorded none.
public struct CameraClock: Codable, Hashable, Sendable { public let time: String? }

/// What a person said of an original's place among the outings, kept in the library: the file is never changed.
public struct OriginalPlaceNote: Codable, Equatable, Sendable {
    /// When it was really taken, yyyy-MM-ddTHH:mm:ss: the camera's clock was wrong, or it recorded no time.
    public var capturedAt: String?
    /// The outing it belongs to whatever its time and position.
    public var outing: OutingKey?
    /// With a corrected time: its zone in minutes, when that was said too, and the part of the second the camera recorded and
    /// its model, by which exports are told that name another time.
    public var offset: Int64?
    public internal(set) var fraction: String?
    public internal(set) var camera: String?
    public init(capturedAt: String? = nil, outing: OutingKey? = nil, offset: Int64? = nil) { self.capturedAt = capturedAt; self.outing = outing; self.offset = offset }
}

/// Sorts a member's originals into their outings: what a person said first, then the shooting time and position.
public struct OriginalsSorter: Sendable {
    private let days: [String: [Outing]]
    private let index: OutingIndex
    private let notes: [OriginalNoteKey: OriginalPlaceNote]
    public init(outings: [Outing], notes: [OriginalNoteKey: OriginalPlaceNote] = [:]) {
        days = Dictionary(grouping: outings, by: \.date); index = OutingIndex(outings); self.notes = notes
    }
    public struct Sorted: Sendable {
        /// With its corrected time, when it has one.
        public let photo: OriginalPhoto
        public let placement: OriginalPlacement
        /// A person gave it its time or its outing.
        public let byHand: Bool
        /// A person put it there, or gave it a time where its camera recorded none. (A clock put right is said and taken back for
        /// the whole camera.)
        public let isPlacedByHand: Bool
    }
    public func sort(_ photo: OriginalPhoto) -> Sorted {
        let note = notes.isEmpty ? nil : notes[OriginalNoteKey(photo)]
        let photo = note?.capturedAt.map(photo.corrected) ?? photo
        // An outing that is there no more (its checklist withdrawn, or an eBird checklist took the place of one made from
        // photos) gives way to the usual rule.
        if let outing = note?.outing.flatMap({ index[$0] }) { return Sorted(photo: photo, placement: .placed(outing), byHand: true, isPlacedByHand: true) }
        return Sorted(photo: photo, placement: place(photo), byHand: note?.capturedAt != nil, isPlacedByHand: note?.capturedAt != nil && photo.cameraTime == nil)
    }
    private func place(_ photo: OriginalPhoto) -> OriginalPlacement {
        guard let date = photo.date else { return .noDate }
        return days[date].map { OutingPlacer.place(photo, in: $0) } ?? .noOuting
    }
}

extension OriginalPhoto {
    /// The same file, taken at another time than its camera says.
    public func corrected(to time: String) -> OriginalPhoto {
        var photo = OriginalPhoto(path: path, fileSize: fileSize, modified: modified, capturedAt: time, subsecond: subsecond, latitude: latitude, longitude: longitude, camera: camera)
        photo.cameraClock = cameraClock ?? CameraClock(time: capturedAt)
        return photo
    }
    public var isTimeCorrected: Bool { cameraClock != nil }
    /// What its camera recorded, whatever was corrected.
    public var cameraTime: String? { cameraClock.map(\.time) ?? capturedAt }
}

/// A member's photos that went to no outing, in the groups a person deals with them in: by day and place, and by why.
/// Originals, and finished photos without an original here.
public struct UnplacedPhotos: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// No outing that day.
        case noOuting
        /// Taken far from every outing of that day.
        case away
        /// More than one outing that day it could be of.
        case undecided([OutingKey])
        /// The camera's clock is ahead of today.
        case future
        case noTime
    }
    public struct Group: Equatable, Sendable, Identifiable {
        public let id: String
        public let reason: Reason
        /// Nil for photos without a time.
        public let date: String?
        /// Both in the order taken.
        public let originals: [OriginalPhoto]
        public let works: [OutingWork]
        public let latitude: Double?
        public let longitude: Double?
        /// "06:58" of its first and last photo.
        public let start: String?
        public let end: String?
        public var count: Int { originals.count + works.count }
        /// Those that are identified in an outing, and so have to be of one: originals, and finished photos nobody has named.
        public var waiting: Int { originals.count + works.filter { !$0.isNamed }.count }
        /// Whether an outing can be made of it.
        public var makesOuting: Bool { reason == .noOuting || reason == .away }
        fileprivate init(id: String, reason: Reason, date: String?, shots: [Shot], latitude: Double? = nil, longitude: Double? = nil) {
            func clock(_ shot: Shot?) -> String? { shot?.time.flatMap { $0.count >= 16 ? String($0.dropFirst(11).prefix(5)) : nil } }
            self.id = id; self.reason = reason; self.date = date; self.latitude = latitude; self.longitude = longitude
            originals = shots.compactMap(\.original); works = shots.compactMap(\.work); start = clock(shots.first); end = clock(shots.last)
        }
    }
    /// One photo of either kind, for sorting them together.
    fileprivate struct Shot {
        let time: String?
        let part: String
        let name: String
        let latitude: Double?
        let longitude: Double?
        var original: OriginalPhoto?
        var work: OutingWork?
        var date: String { String((time ?? "").prefix(10)) }
        init(_ photo: OriginalPhoto) { time = photo.capturedAt; part = photo.subsecond ?? ""; name = photo.path; latitude = photo.latitude; longitude = photo.longitude; original = photo }
        init(_ photo: OutingWork) { time = photo.capturedAt; part = photo.subsecond ?? ""; name = photo.stem; latitude = photo.latitude; longitude = photo.longitude; work = photo }
    }
    public var groups: [Group] = []
    public init() {}
    public var count: Int { groups.reduce(0) { $0 + $1.count } }
    /// Finished photos that have a name are seen by day whether or not they are of an outing; the others wait to be identified in one.
    public var waitingCount: Int { groups.reduce(0) { $0 + $1.waiting } }
    /// How many originals were taken on that day, or the day before or after: worth saying on an outing's page.
    public func count(near date: String) -> Int {
        guard let day = Self.day(date) else { return 0 }
        let near = Set([-1, 0, 1].map { Self.text(day.addingTimeInterval(Double($0) * 86_400)) })
        return groups.filter { $0.date.map(near.contains) ?? false && $0.reason != .future }.reduce(0) { $0 + $1.originals.count }
    }

    /// `today` as yyyy-MM-dd on this Mac: a day ahead is still another time zone, two are a wrong clock.
    public init(_ sorted: [OriginalsSorter.Sorted], works: [(work: OutingWork, placement: OriginalPlacement)] = [], outings: [Outing], today: String) {
        let limit = Self.latestDay(today), known = Dictionary(outings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var noTime: [Shot] = [], future: [String: [Shot]] = [:], none: [String: [Shot]] = [:], away: [String: [Shot]] = [:], undecided: [String: (keys: [OutingKey], shots: [Shot])] = [:]
        // A landscape among the finished photos wants no outing of its own.
        for (shot, placement) in sorted.map({ (Shot($0.photo), $0.placement) }) + works.filter({ !$0.work.isNonBird }).map({ (Shot($0.work), $0.placement) }) {
            switch placement {
            case .placed: continue
            case .noDate: noTime.append(shot)
            case .noOuting: if shot.date > limit { future[shot.date, default: []].append(shot) } else { none[shot.date, default: []].append(shot) }
            case .undecided(let keys):
                if OutingPlacer.isAway(latitude: shot.latitude, longitude: shot.longitude, from: keys.compactMap { known[$0] }) { away[shot.date, default: []].append(shot) }
                else { undecided[shot.date, default: (keys, [])].shots.append(shot) }
            }
        }
        func ordered(_ shots: [Shot]) -> [Shot] { shots.sorted { ($0.time ?? "", $0.part, $0.name) < ($1.time ?? "", $1.part, $1.name) } }
        var dated: [Group] = []
        for (reason, days) in [(Reason.noOuting, none), (.away, away)] {
            for (date, shots) in days {
                for (index, place) in Self.places(ordered(shots)).enumerated() {
                    dated.append(Group(id: "\(date)|\(reason == .away ? "away" : "none")|\(index)", reason: reason, date: date, shots: place.shots, latitude: place.center?.0, longitude: place.center?.1))
                }
            }
        }
        dated += undecided.map { Group(id: $0.key + "|undecided", reason: .undecided($0.value.keys), date: $0.key, shots: ordered($0.value.shots)) }
        dated.sort { ($0.date!, $0.start ?? "", $0.id) > ($1.date!, $1.start ?? "", $1.id) }
        groups = dated + future.sorted { $0.key > $1.key }.map { Group(id: $0.key + "|future", reason: .future, date: $0.key, shots: ordered($0.value)) }
        if !noTime.isEmpty { groups.append(Group(id: "none", reason: .noTime, date: nil, shots: ordered(noTime))) }
    }

    /// One day's photos by where they were taken: within five kilometres is one place, as for placing them; a photo without a
    /// position goes with the ones before it.
    private static func places(_ shots: [Shot]) -> [(shots: [Shot], center: (Double, Double)?)] {
        var places: [(shots: [Shot], center: (Double, Double)?)] = [], last = 0
        for shot in shots {
            if let latitude = shot.latitude, let longitude = shot.longitude {
                if let index = places.firstIndex(where: { place in place.center.map { Outing.kilometers($0, (latitude, longitude)) <= OutingPlacer.nearKilometers } ?? false }) { last = index }
                else if let index = places.firstIndex(where: { $0.center == nil }) { places[index].center = (latitude, longitude); last = index }
                else { places.append(([], (latitude, longitude))); last = places.count - 1 }
            } else if places.isEmpty { places.append(([], nil)) }
            places[last].shots.append(shot)
        }
        return places
    }
    /// The outing photos without a time are most likely of. A camera counts on, so a shot belongs with those numbered just
    /// before and after it: for each photo the nearest on both sides, within fifty, are of one outing (or on one side alone,
    /// within ten), and all of the photos say the same. Those in its own folder are asked first; a number met on several
    /// outings, as the counter starts again, says nothing.
    public static func neighbour(of photos: [OriginalPhoto], among placed: [(photo: OriginalPhoto, outing: OutingKey)]) -> OutingKey? {
        struct Name: Hashable { let folder: String, prefix: String }
        func parts(_ photo: OriginalPhoto) -> (name: Name, number: Int)? {
            let url = photo.path as NSString, stem = (url.lastPathComponent as NSString).deletingPathExtension, digits = String(stem.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
            guard (3...6).contains(digits.count), let number = Int(digits) else { return nil }
            return (Name(folder: url.deletingLastPathComponent, prefix: String(stem.dropLast(digits.count)).lowercased()), number)
        }
        let mine = photos.map(parts), prefixes = Set(mine.compactMap { $0?.name.prefix })
        guard !mine.isEmpty, mine.allSatisfy({ $0 != nil }) else { return nil }
        var beside: [Name: [Int: Set<OutingKey>]] = [:]
        for item in placed {
            guard let found = parts(item.photo), prefixes.contains(found.name.prefix) else { continue }
            beside[found.name, default: [:]][found.number, default: []].insert(item.outing)
            beside[Name(folder: "*", prefix: found.name.prefix), default: [:]][found.number, default: []].insert(item.outing)
        }
        /// Nil when none is near enough, empty when they say different things.
        func outing(_ name: Name, _ number: Int) -> Set<OutingKey>? {
            guard let numbers = beside[name] else { return nil }
            func nearest(_ range: some Sequence<Int>) -> (away: Int, outings: Set<OutingKey>)? { range.lazy.compactMap { away in numbers[number + away].map { (abs(away), $0) } }.first }
            let before = nearest((1...50).lazy.map { -$0 }), after = nearest(1...50)
            let said = [before, after].compactMap { $0 }
            guard said.count == 2 || said.first.map({ $0.away <= 10 }) ?? false else { return nil }
            let keys = Set(said.flatMap(\.outings)); return keys.count == 1 ? keys : []
        }
        let answers = mine.compactMap { $0 }.map { outing($0.name, $0.number) ?? outing(Name(folder: "*", prefix: $0.name.prefix), $0.number) ?? [] }
        guard let first = answers.first?.first, answers.allSatisfy({ $0 == [first] }) else { return nil }
        return first
    }
    private static let calendar: DateFormatter = {
        let value = DateFormatter(); value.locale = Locale(identifier: "en_US_POSIX"); value.timeZone = TimeZone(secondsFromGMT: 0); value.dateFormat = "yyyy-MM-dd"; return value
    }()
    static func day(_ text: String) -> Date? { calendar.date(from: text) }
    static func text(_ day: Date) -> String { calendar.string(from: day) }
    /// The last day a photo can have been taken on: tomorrow is still another time zone.
    static func latestDay(_ today: String) -> String { day(today).map { text($0.addingTimeInterval(86_400)) } ?? today }

    /// These times moved so that the first is `first`: a wrong clock is wrong by as much for all. Photos without a time follow one
    /// another in their order, three seconds apart, so none reads as part of a burst.
    public static func times(_ times: [String?], first: String) -> [String] {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(secondsFromGMT: 0); format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let start = format.date(from: first) else { return [] }
        let known = times.map { $0.flatMap { format.date(from: String($0.prefix(19))) } }, old = known.compactMap { $0 }.min()
        return known.enumerated().map { index, time in
            let moved = old.flatMap { old in time.map { $0.timeIntervalSince(old) } } ?? Double(index * 3)
            return format.string(from: start.addingTimeInterval(moved))
        }
    }
}
