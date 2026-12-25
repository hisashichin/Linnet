import Foundation

/// The originals of one member whose time was put right, by what their cameras said and by their names.
struct CorrectedOriginals: Sendable {
    struct One: Sendable, Equatable { let stem: String; let camera: String; let time: String; let fraction: String; var model: String? = nil; let offset: Int64? }
    let byCameraTime: [String: [One]]
    let byStem: [String: [One]]
    private let byFraction: [String: [One]]
    init(_ all: [One]) {
        byCameraTime = Dictionary(grouping: all, by: \.camera); byStem = Dictionary(grouping: all, by: \.stem)
        byFraction = Dictionary(grouping: all.filter { !$0.fraction.isEmpty && $0.model != nil }, by: \.fraction)
    }

    /// The one a finished photo named `name`, whose file says `time`, was made from (see `ShotMatch`).
    func original(of name: String, at time: String, fraction: String, camera: String?) -> One? {
        let name = name.precomposedStringWithCanonicalMapping
        func isWork(_ one: One) -> Bool { OriginalIdentity.isWork(named: name, fraction: fraction, of: one.stem, fraction: one.fraction) }
        if let one = byCameraTime[time]?.first(where: isWork) { return one }
        guard !fraction.isEmpty, let camera = ShotMatch.camera(camera) else { return nil }
        let near = (byFraction[fraction] ?? []).filter { $0.model == camera && ShotMatch.isNear(time, [$0.camera, $0.time]) && isWork($0) }
        return near.count == 1 ? near[0] : nil
    }
}

/// A time to be written into the .xmp beside a RAW, kept until it is: the disk may be away, or the app stopped before.
public struct PendingCaptureTime: Codable, Equatable, Sendable {
    /// Under the member's originals folder (or from the top of the disk, for a folder chosen for an outing).
    public let path: String
    /// yyyy-MM-ddTHH:mm:ss; nil when the camera recorded none and the correction was taken back.
    public let time: String?
    public let offset: Int64?
    /// Back to what the camera recorded: nothing is written where there is no .xmp.
    public let restores: Bool
    /// The zone there now was said here, and goes as well.
    public var forgetsZone: Bool? = nil
}

/// A shot has one time. It is put right on its original, and the finished photos made from it show that time as well,
/// whatever their files say; no picture file is changed.
extension LibraryStore {
    private static let followPrefix = "work.time.v1."
    private static let pendingPrefix = "original.time.pending.v1."
    /// What a finished photo shows because of its original, and what a person had said of it before.
    private struct Followed: Codable { var shown: String?; var was: String?; var wasOffset: Int64? }

    func correctedOriginals(personID: UUID) throws -> CorrectedOriginals {
        if let known = correctedReads[personID] { return known }
        let all = try originalPlaces(personID: personID).compactMap { key, note -> CorrectedOriginals.One? in
            // "dsc_1|2026-12-20T09:00:00"; an original without a time of its own has its size there instead.
            guard let time = note.capturedAt, let bar = key.text.lastIndex(of: "|") else { return nil }
            let camera = String(key.text[key.text.index(after: bar)...])
            return CaptureClock.seconds(camera) == nil ? nil : .init(stem: String(key.text[..<bar]), camera: camera, time: time, fraction: note.fraction ?? "", model: note.camera, offset: note.offset)
        }
        let read = CorrectedOriginals(all); correctedReads[personID] = read
        return read
    }

    /// What was said before of photos now about to be added.
    public func captureCorrections(personID: UUID) throws -> CaptureCorrections { CaptureCorrections(known: try correctedOriginals(personID: personID)) }
    /// Keeps the times a copy is about to be made with, by the names the photos get in the folder: before the first of them is
    /// there, so that a photo is never seen with its camera's wrong time, and a copy that was stopped can go on as it began.
    /// How many have one.
    @discardableResult
    public func keepCaptureTimes(of plan: OriginalsCopyPlan, personID: UUID) throws -> Int {
        let said = try originalPlaces(personID: personID)
        var notes: [OriginalNoteKey: (photo: OriginalPhoto, note: OriginalPlaceNote?)] = [:]
        // A RAW stands for the picture beside it as well: its .xmp is the one to write.
        for item in plan.items.sorted(by: { OriginalsCopier.isRaw($0.source) && !OriginalsCopier.isRaw($1.source) }) {
            guard let facts = plan.facts[item.source], facts.time != nil else { continue }
            let photo = OriginalPhoto(path: item.folder + "/" + item.name, fileSize: item.size, modified: 0, capturedAt: facts.time, subsecond: facts.subsecond, camera: facts.model), key = OriginalNoteKey(photo)
            guard notes[key] == nil, said[key]?.capturedAt != item.corrected else { continue }
            notes[key] = (photo, OriginalPlaceNote(capturedAt: item.corrected, outing: said[key]?.outing))
        }
        if !notes.isEmpty { try setOriginalPlaces(Array(notes.values), personID: personID) }
        return plan.items.filter { $0.corrected != nil }.count
    }

    /// Shows a finished photo at its original's corrected time, or (nil) at what was there before.
    @discardableResult
    func followOriginalTime(_ photo: SQLiteRow, _ original: (time: String, offset: Int64?)?, database db: SQLiteConnection) throws -> Bool {
        let id = try photo.uuid("id"), key = SQLiteValue.text(Self.followPrefix + id.uuidString)
        let note = try db.query("SELECT value FROM library_metadata WHERE key=?", [key]).first.flatMap { try? JSONDecoder().decode(Followed.self, from: Data($0.string("value").utf8)) }
        guard original != nil || note != nil else { return false }
        let now = try photo.optionalString("corrected_capture_local"), offset = try photo.optionalInteger("corrected_offset_minutes")
        // Changed by hand since: that stands, and is what to go back to.
        let follows = note != nil && note?.shown == now
        var fields = try PhotoFields(row: photo)
        if let original {
            let file = try photo.optionalString("capture_local"), shown = original.time == file ? nil : original.time
            fields.correctedCaptureLocal = shown
            fields.correctedOffsetMinutes = shown == nil ? nil : try original.offset ?? photo.optionalInteger("utc_offset_minutes")
            let kept = Followed(shown: shown, was: follows ? note?.was : now, wasOffset: follows ? note?.wasOffset : offset)
            try taxonomyMetadata(Self.followPrefix + id.uuidString, value: ImportCanonical.json(kept), database: db)
        } else {
            try db.execute("DELETE FROM library_metadata WHERE key=?", [key])
            guard follows else { return false }
            fields.correctedCaptureLocal = note?.was; fields.correctedOffsetMinutes = note?.was == nil ? nil : note?.wasOffset
        }
        guard fields.correctedCaptureLocal != now || fields.correctedOffsetMinutes != offset else { return false }
        _ = try updateImportedFields(fields, id: id, revision: photo.integer("revision"), database: db)
        return true
    }
    /// A finished photo just read, or read again with another time in it.
    func followOriginalTime(photoID: UUID, database db: SQLiteConnection) throws {
        guard let photo = try db.query("SELECT * FROM photos WHERE id=? AND deleted_at IS NULL AND media_role='personal'", [.text(photoID.uuidString)]).first,
              let person = try photo.optionalUUID("photographer_person_id"), let time = try photo.optionalString("capture_local") else { return }
        let name = ((try photo.string("original_filename")) as NSString).deletingPathExtension
        let original = try correctedOriginals(personID: person).original(of: name, at: time, fraction: OriginalIdentity.fraction(try photo.optionalString("subsecond") ?? ""), camera: JPEGMetadata.cameraModel(inJSON: photo.string("exif_json")))
        try followOriginalTime(photo, original.map { ($0.time, $0.offset) }, database: db)
    }
    /// Every finished photo of the originals whose time was just put right, or put back. A whole card may be put right at
    /// once: the finished photos are looked through once for all of it. Which of the originals have any.
    func followOriginalTimes(_ originals: [(photo: OriginalPhoto, note: OriginalPlaceNote?, was: OriginalPlaceNote?)], personID: UUID, database db: SQLiteConnection) throws -> Set<Int> {
        guard !originals.isEmpty else { return [] }
        let rows = try db.query("SELECT id,original_filename,subsecond,capture_local FROM photos WHERE deleted_at IS NULL AND media_role='personal' AND photographer_person_id=? AND capture_local IS NOT NULL", [.text(personID.uuidString)])
        guard !rows.isEmpty else { return [] }
        var bySecond: [String: [SQLiteRow]] = [:], byFraction: [String: [(row: SQLiteRow, at: Int)]] = [:]
        for row in rows {
            bySecond[try row.string("capture_local"), default: []].append(row)
            let fraction = OriginalIdentity.fraction(try row.optionalString("subsecond") ?? "")
            if !fraction.isEmpty, let at = CaptureClock.seconds(try row.string("capture_local")) { byFraction[fraction, default: []].append((row, at)) }
        }
        var done = Set<UUID>(), have = Set<Int>()
        for (index, (photo, note, was)) in originals.enumerated() {
            let times = Set([photo.cameraTime, was?.capturedAt, note?.capturedAt].compactMap { $0 }), part = photo.subsecond ?? "", fraction = OriginalIdentity.fraction(part)
            func isNamed(_ row: SQLiteRow) throws -> Bool {
                try OriginalIdentity.isWork(named: ((row.string("original_filename")) as NSString).deletingPathExtension, fraction: row.optionalString("subsecond") ?? "", of: photo.stem, fraction: fraction)
            }
            let same = try times.flatMap { bySecond[$0] ?? [] }.filter(isNamed), known = Set(try same.map { try $0.uuid("id") })
            let clocks = times.compactMap(CaptureClock.seconds)
            let near = ShotMatch.camera(photo.camera) == nil || fraction.isEmpty ? [] : try (byFraction[fraction] ?? []).filter { row, at in try clocks.contains { abs($0 - at) <= ShotMatch.farthest } && !known.contains(row.uuid("id")) && isNamed(row) }.map(\.row)
            for (row, sure) in same.map({ ($0, true) }) + near.map({ ($0, false) }) {
                let id = try row.uuid("id")
                guard !done.contains(id), let work = try db.query("SELECT * FROM photos WHERE id=?", [.text(id.uuidString)]).first else { continue }
                if !sure, try ShotMatch.camera(JPEGMetadata.cameraModel(inJSON: work.string("exif_json"))) != ShotMatch.camera(photo.camera) { continue }
                done.insert(id); have.insert(index)
                try followOriginalTime(work, note?.capturedAt.map { ($0, note?.offset) }, database: db)
            }
        }
        return have
    }

    /// The finished photos made from an original (see `ShotMatch`).
    func works(of original: (stem: String, times: [String], fraction: String, camera: String?), personID: UUID, database db: SQLiteConnection) throws -> [SQLiteRow] {
        guard !original.times.isEmpty else { return [] }
        let fraction = OriginalIdentity.fraction(original.fraction), camera = ShotMatch.camera(original.camera), person = SQLiteValue.text(personID.uuidString)
        let times = Set(original.times), marks = times.map { _ in "?" }.joined(separator: ",")
        let mine = "SELECT * FROM photos WHERE deleted_at IS NULL AND media_role='personal' AND file_state='ready' AND photographer_person_id=? AND "
        func isNamed(_ row: SQLiteRow) throws -> Bool {
            try OriginalIdentity.isWork(named: ((row.string("original_filename")) as NSString).deletingPathExtension, fraction: row.optionalString("subsecond") ?? "", of: original.stem, fraction: fraction)
        }
        var found = try db.query(mine + "capture_local IN (\(marks))", [person] + times.map { .text($0) }).filter(isNamed)
        guard !fraction.isEmpty, let camera, let at = original.times.compactMap(CaptureClock.seconds).min(), let last = original.times.compactMap(CaptureClock.seconds).max() else { return found }
        let known = Set(try found.map { try $0.uuid("id") })
        for row in try db.query(mine + "capture_local BETWEEN ? AND ? AND rtrim(trim(COALESCE(subsecond,'')),'0')=?",
                                [person, .text(CaptureClock.text(at - ShotMatch.farthest)), .text(CaptureClock.text(last + ShotMatch.farthest)), .text(fraction)]) {
            guard try !known.contains(row.uuid("id")), try isNamed(row), try ShotMatch.camera(JPEGMetadata.cameraModel(inJSON: row.string("exif_json"))) == camera,
                  let time = try row.optionalString("capture_local"), ShotMatch.isNear(time, original.times) else { continue }
            found.append(row)
        }
        return found
    }

    /// The decided originals a finished photo was made from: one, or none.
    func decidedOriginals(of photo: SQLiteRow, database db: SQLiteConnection) throws -> [UUID] {
        guard let personID = try photo.optionalUUID("photographer_person_id"), let time = try photo.optionalString("capture_local") else { return [] }
        let name = ((try photo.string("original_filename")) as NSString).deletingPathExtension, fraction = OriginalIdentity.fraction(try photo.optionalString("subsecond") ?? ""), person = SQLiteValue.text(personID.uuidString)
        func isNamed(_ row: SQLiteRow) throws -> Bool { try OriginalIdentity.isWork(named: name, fraction: fraction, of: row.string("stem"), fraction: row.string("subsecond")) }
        let columns = "SELECT id,stem,subsecond,camera,captured_local FROM originals WHERE person_id=? AND deleted_at IS NULL AND "
        var found = try db.query(columns + "captured_local=?", [person, .text(time)]).filter(isNamed).map { try $0.uuid("id") }
        // The file says the camera's time, and the original was put right since.
        if let one = try correctedOriginals(personID: personID).original(of: name, at: time, fraction: fraction, camera: JPEGMetadata.cameraModel(inJSON: photo.string("exif_json"))), one.time != time {
            found += try db.query(columns + "captured_local=?", [person, .text(one.time)]).filter { try $0.string("stem").precomposedStringWithCanonicalMapping.lowercased() == one.stem && isNamed($0) }.map { try $0.uuid("id") }
        }
        guard found.isEmpty, !fraction.isEmpty, let at = CaptureClock.seconds(time), let camera = try ShotMatch.camera(JPEGMetadata.cameraModel(inJSON: photo.string("exif_json"))) else { return found }
        let near = try db.query(columns + "captured_local BETWEEN ? AND ? AND subsecond=?", [person, .text(CaptureClock.text(at - ShotMatch.farthest)), .text(CaptureClock.text(at + ShotMatch.farthest)), .text(fraction)])
            .filter { try isNamed($0) && ShotMatch.camera($0.string("camera")) == camera }
        return near.count == 1 ? [try near[0].uuid("id")] : []
    }

    // MARK: the .xmp beside a RAW

    func keepPendingTime(_ photo: OriginalPhoto, _ note: OriginalPlaceNote?, was: OriginalPlaceNote?, personID: UUID, database db: SQLiteConnection) throws {
        guard OriginalScanner.rawExtensions.contains((photo.path as NSString).pathExtension.lowercased()) else { return }
        try setNote(Self.pendingPrefix, personID: personID, OriginalNoteKey(photo),
                    PendingCaptureTime(path: photo.path, time: note?.capturedAt ?? photo.cameraTime, offset: note?.offset, restores: note?.capturedAt == nil, forgetsZone: was?.offset != nil && note?.offset == nil ? true : nil), database: db)
    }
    /// The corrected times that are not in their .xmp files yet.
    public func pendingCaptureTimes(personID: UUID) throws -> [OriginalNoteKey: PendingCaptureTime] { try notes(Self.pendingPrefix, personID: personID, as: PendingCaptureTime.self) }
    /// These are written, or never can be: no longer asked for, unless something else was said of them meanwhile.
    public func settleCaptureTimes(_ done: [OriginalNoteKey: PendingCaptureTime], personID: UUID) throws {
        guard !done.isEmpty else { return }
        let db = try connection()
        try db.transaction {
            for (key, value) in done where try note(Self.pendingPrefix, personID: personID, key, as: PendingCaptureTime.self) == value { try setNote(Self.pendingPrefix, personID: personID, key, PendingCaptureTime?.none, database: db) }
        }
    }

    /// The original each of these finished photos was made from, among `photos` (all of one member's), at its corrected time.
    public func originals(of works: Set<UUID>, among photos: [OriginalPhoto], personID: UUID) throws -> [UUID: OriginalPhoto] {
        let mine = try outingWorks(personID: personID).filter { works.contains($0.photoID) }
        guard !mine.isEmpty else { return [:] }
        let notes = try originalPlaces(personID: personID), said = notes.isEmpty ? photos : photos.map { photo in notes[OriginalNoteKey(photo)]?.capturedAt.map(photo.corrected) ?? photo }
        let index = WorkOriginals(said, of: mine)
        return Dictionary(uniqueKeysWithValues: mine.compactMap { work in index.original(of: work).map { (work.photoID, $0) } })
    }
}
