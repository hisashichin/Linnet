import Foundation

/// Where photos were taken, as chosen for the outing made of them: the place by its name, and the country, province and city it is in.
public struct PhotoPlace: Codable, Equatable, Hashable, Sendable {
    /// Empty while only the region is known.
    public var name: String
    /// Nil for a name somebody wrote, when the photos have no position either.
    public var latitude: Double?
    public var longitude: Double?
    /// eBird's code of the country or province ("JP", "JP-12").
    public var region: String?
    public var city: String?
    /// The known place it is (`OutingKey.place`), nil for a place of its own.
    public var place: String?
    public init(name: String, latitude: Double? = nil, longitude: Double? = nil, region: String? = nil, city: String? = nil, place: String? = nil) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines); self.latitude = latitude; self.longitude = longitude; self.region = region; self.city = city; self.place = place
    }

    /// The place a photo folder is named after: "20261004 月見湿地公園", "2026-10-04_Reed Marsh" or "葦原 2026.10.4". Only beside a date:
    /// folders without one are as often "Export" or "Z8" as a place.
    public static func name(ofFolder folder: String) -> String? {
        let folder = folder.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
        for pattern in [#"^(\d{4})(\d{2})(\d{2})(?!\d)"#, #"^(\d{4})\s?[-._/年 ]\s?(\d{1,2})\s?[-._/月 ]\s?(\d{1,2})日?(?!\d)"#, #"^(\d{2})(\d{2})(\d{2})(?!\d)"#,
                        #"(?<!\d)(\d{4})(\d{2})(\d{2})$"#, #"(?<!\d)(\d{4})[-._年 ](\d{1,2})[-._月 ](\d{1,2})日?$"#] {
            guard let expression = try? NSRegularExpression(pattern: pattern), let found = expression.firstMatch(in: folder, range: NSRange(folder.startIndex..., in: folder)),
                  let whole = Range(found.range, in: folder) else { continue }
            let numbers = (1...3).compactMap { Range(found.range(at: $0), in: folder).flatMap { Int(folder[$0]) } }
            guard numbers.count == 3, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]), numbers[0] < 100 || (1990...2100).contains(numbers[0]) else { continue }
            let rest = folder.replacingCharacters(in: whole, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " _-–—·・.,，、~〜()（）[]【】").union(.whitespaces))
            return isPlace(rest) ? rest : nil
        }
        return nil
    }
    private static let others: Set<String> = ["raw", "raws", "jpg", "jpeg", "heif", "heic", "tif", "tiff", "dng", "photo", "photos", "image", "images", "original", "originals", "work", "works", "export", "exports", "exported",
        "edit", "edits", "edited", "select", "selects", "selected", "best", "final", "backup", "card", "dcim", "misc", "temp", "test", "birds", "bird", "原片", "成片", "照片", "相片", "精选", "导出", "备份", "未整理", "写真", "作品", "鳥", "鸟", "野鳥", "書き出し", "現像", "選別"]
    private static func isPlace(_ text: String) -> Bool {
        guard text.contains(where: \.isLetter), !others.contains(text.lowercased()) else { return false }
        // "Z8", "D850", "A7M4", "100NIKON": a camera or its folder.
        return !(text.count <= 8 && text.contains(where: \.isNumber) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
    }
    /// The one name most of these photos' folders give.
    public static func name(ofFolders folders: [String]) -> String? {
        let counts = Dictionary(grouping: folders, by: { $0 }).mapValues(\.count)
        let names = counts.reduce(into: [String: Int]()) { names, item in if let name = name(ofFolder: item.key) { names[name, default: 0] += item.value } }
        guard let most = names.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), most.value * 2 > folders.count else { return nil }
        return most.key
    }
}

/// Photos of one day taken within five kilometres of each other, of which one outing is made.
public struct PhotoSpot: Equatable, Sendable, Identifiable {
    /// The day, and which of its places.
    public let id: String
    public let count: Int
    /// Nil when none of them has a position.
    public let latitude: Double?
    public let longitude: Double?
    /// The place their folder is named after.
    public let folder: String?
    public init(id: String, count: Int, latitude: Double?, longitude: Double?, folder: String?) {
        self.id = id; self.count = count; self.latitude = latitude; self.longitude = longitude; self.folder = folder
    }
    public var position: (Double, Double)? { latitude.flatMap { a in longitude.map { (a, $0) } } }
    /// Whether what one is named says what the other is: within five kilometres, or, without positions, out of folders of one name.
    public func isSame(as other: PhotoSpot) -> Bool {
        if let mine = position, let its = other.position { return Outing.kilometers(mine, its) <= OutingPlacer.nearKilometers }
        return position == nil && other.position == nil && folder != nil && folder == other.folder
    }
    /// Shots in the order taken, by where: within five kilometres is one place, as for placing them; one without a position goes with
    /// those before it. The middle of their positions stands for a place.
    static func split<Shot>(_ shots: [Shot], position: (Shot) -> (Double, Double)?, seconds: (Shot) -> Int?) -> [(shots: [Shot], center: (Double, Double)?)] {
        let positions = corrected(shots.map { (position($0), seconds($0)) })
        var places: [(shots: [Shot], first: (Double, Double)?, all: [(Double, Double)])] = [], last = 0
        for (shot, here) in zip(shots, positions) {
            if let here {
                if let index = places.firstIndex(where: { place in place.first.map { Outing.kilometers($0, here) <= OutingPlacer.nearKilometers } ?? false }) { last = index }
                else if let index = places.firstIndex(where: { $0.first == nil }) { places[index].first = here; last = index }
                else { places.append(([], here, [])); last = places.count - 1 }
                places[last].all.append(here)
            } else if places.isEmpty { places.append(([], nil, [])) }
            places[last].shots.append(shot)
        }
        return places.map { ($0.shots, $0.all.isEmpty ? nil : ($0.all.map(\.0).sorted()[$0.all.count / 2], $0.all.map(\.1).sorted()[$0.all.count / 2])) }
    }
    /// A camera just switched on writes where it was last until the phone tells it better: the position then leaps, kilometres in a minute.
    /// Those before such a leap, back to a pause long enough to have travelled in, were taken where it leads to.
    static func corrected(_ shots: [(position: (Double, Double)?, seconds: Int?)]) -> [(Double, Double)?] {
        var positions = shots.map(\.position), before: Int?
        for index in shots.indices {
            guard let here = positions[index], let time = shots[index].seconds else { continue }
            defer { before = index }
            guard let from = before, let there = positions[from], let then = shots[from].seconds else { continue }
            let distance = Outing.kilometers(there, here)
            guard distance >= 2, !canTravel(distance, in: time - then) else { continue }
            var at = from, later = time
            while at >= 0 {
                guard let moment = shots[at].seconds else { at -= 1; continue }
                if canTravel(distance, in: later - moment) { break }
                if positions[at] != nil { positions[at] = here }
                later = moment; at -= 1
            }
        }
        return positions
    }
    /// Between two photos minutes apart nobody came to forty kilometres an hour on real outings, and positions from before leapt at a
    /// hundred and more. Over a longer time there are trains and planes.
    private static func canTravel(_ kilometers: Double, in seconds: Int) -> Bool {
        kilometers <= Double(seconds) / 3600 * (seconds <= 600 ? 80 : 1000)
    }
}
