import CoreGraphics
import Foundation

/// The part of a picture a person chose to show where it is cut to a card or a banner, as fractions of the picture. The
/// picture's file is never touched.
public struct CoverCrop: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Width by height of the picture it was chosen in.
    public var aspect: Double
    public init(x: Double, y: Double, width: Double, height: Double, aspect: Double) { self.x = x; self.y = y; self.width = width; self.height = height; self.aspect = aspect }
    /// The rectangle in a picture of `size`.
    public init(_ rect: CGRect, in size: CGSize) {
        self.init(x: rect.minX / size.width, y: rect.minY / size.height, width: rect.width / size.width, height: rect.height / size.height, aspect: size.width / size.height)
    }
    public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// Whether the picture still has the shape it was chosen in: a work cropped otherwise in Lightroom and exported again is
    /// another picture as far as places in it go.
    public func fits(_ size: CGSize) -> Bool { size.height > 0 && abs(size.width / size.height - aspect) <= aspect * 0.01 }

    /// The same part of an original as it is shown now. Up to 1.2.5 a RAW taken with the camera on its side was cut lying down;
    /// such a cut is wider than high in a picture that stands, and is turned with it.
    public func standing(in url: URL) -> CoverCrop {
        guard aspect > 1, OriginalScanner.rawExtensions.contains(url.pathExtension.lowercased()), let mark = BirdIdentifier.turn(of: url), mark >= 5 else { return self }
        return turned(mark)
    }
    /// Turned as a picture whose mark is 5 to 8 (EXIF) is turned to be looked at.
    func turned(_ mark: Int) -> CoverCrop {
        let left = mark == 5 || mark == 8 ? y : 1 - y - height, top = mark == 5 || mark == 6 ? x : 1 - x - width
        return CoverCrop(x: left, y: top, width: height, height: width, aspect: 1 / aspect)
    }

    /// What a box of another shape shows: around the same middle, all of the chosen part where the picture has room for it.
    public func cut(_ size: CGSize, aspect box: CGFloat) -> CGRect {
        let chosen = CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
        guard box > 0, chosen.width > 0, chosen.height > 0 else { return CGRect(origin: .zero, size: size) }
        var wide = max(chosen.width, chosen.height * box), high = wide / box
        if wide > size.width { wide = size.width; high = wide / box }
        if high > size.height { high = size.height; wide = high * box }
        return CGRect(x: min(max(chosen.midX - wide / 2, 0), size.width - wide), y: min(max(chosen.midY - high / 2, 0), size.height - high), width: wide, height: high)
    }

    /// A part of `size` with the shape `box`, `zoom` times closer than the most that fits, around `center` (fractions), kept
    /// inside the picture: what dragging and zooming in the window of 封面和裁切 comes to.
    public static func framed(_ size: CGSize, box: CGFloat, zoom: CGFloat, center: CGPoint) -> CoverCrop {
        let most = min(size.width, size.height * box), wide = most / max(zoom, 1), high = wide / box
        let x = min(max(center.x * size.width - wide / 2, 0), size.width - wide), y = min(max(center.y * size.height - high / 2, 0), size.height - high)
        return CoverCrop(CGRect(x: x, y: y, width: wide, height: high), in: size)
    }
}

/// The picture chosen to stand for a species or an outing, and how it is cut. Kept in `library_metadata` with the library.
public struct CoverChoice: Codable, Equatable, Sendable {
    public enum Picture: Codable, Equatable, Hashable, Sendable {
        case work(UUID)
        /// An original, by its name and camera time (`OriginalNoteKey`), so it is found again after its folder moved.
        case original(String)
    }
    public var picture: Picture
    /// Nil: cut by the app itself, around the bird.
    public var crop: CoverCrop?
    public init(picture: Picture, crop: CoverCrop?) { self.picture = picture; self.crop = crop }
}

extension LibraryStore {
    private static let speciesCovers = "cover.species.v1.", outingCovers = "cover.outing.v1."

    /// What each of these members chose for species, by taxon.
    public func speciesCoverChoices(personIDs: [UUID]) throws -> [UUID: [UUID: CoverChoice]] {
        var result: [UUID: [UUID: CoverChoice]] = [:]
        for person in personIDs {
            for (name, choice) in try covers(Self.speciesCovers + person.uuidString + "|") { if let taxon = UUID(uuidString: name) { result[person, default: [:]][taxon] = choice } }
        }
        return result
    }
    public func setSpeciesCoverChoice(_ choice: CoverChoice?, personID: UUID, taxonID: UUID) throws {
        try setCover(Self.speciesCovers + personID.uuidString + "|" + taxonID.uuidString, choice)
    }

    /// What was chosen for one outing, by what it is for: a species' code or name, or "banner". `keys`: the outing's own, and
    /// those of the checklists shown together with it.
    public func outingCoverChoices(_ keys: [OutingKey]) throws -> [String: CoverChoice] {
        try keys.reduce(into: [:]) { result, key in result.merge(try covers(Self.outingPrefix(key))) { own, _ in own } }
    }
    /// Every picture chosen for one of these members' outings, by outing and by what it is for.
    public func outingCovers(personIDs: [UUID]) throws -> [OutingKey: [String: CoverChoice]] {
        var result: [OutingKey: [String: CoverChoice]] = [:]
        for person in personIDs {
            for (name, choice) in try covers(Self.outingCovers + person.uuidString + "|") {
                // date | place | checklist | what for; a place's own name may hold a bar.
                let parts = name.components(separatedBy: "|")
                guard parts.count >= 4, let slot = parts.last, let date = parts.first else { continue }
                result[OutingKey(personID: person, date: date, place: parts[1..<(parts.count - 2)].joined(separator: "|"), checklist: parts[parts.count - 2]), default: [:]][slot] = choice
            }
        }
        return result
    }
    public func setOutingCoverChoice(_ choice: CoverChoice?, outing keys: [OutingKey], slot: String) throws {
        guard let own = keys.first else { return }
        for other in keys.dropFirst() { try setCover(Self.outingPrefix(other) + slot, nil) }
        try setCover(Self.outingPrefix(own) + slot, choice)
    }
    private static func outingPrefix(_ key: OutingKey) -> String { outingCovers + [key.personID.uuidString, key.date, key.place, key.checklist].joined(separator: "|") + "|" }

    /// `|` ends the part of the key before the name; `}` comes right after it.
    private func covers(_ lead: String) throws -> [String: CoverChoice] {
        var result: [String: CoverChoice] = [:]
        for row in try connection().query("SELECT key,value FROM library_metadata WHERE key>=? AND key<?", [.text(lead), .text(String(lead.dropLast()) + "}")]) {
            if let choice = try? JSONDecoder().decode(CoverChoice.self, from: Data(row.string("value").utf8)) { result[String(try row.string("key").dropFirst(lead.count))] = choice }
        }
        return result
    }
    private func setCover(_ key: String, _ choice: CoverChoice?) throws {
        let db = try connection()
        guard let choice else { try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(key)]); return }
        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(try ImportCanonical.json(choice))])
    }
}
