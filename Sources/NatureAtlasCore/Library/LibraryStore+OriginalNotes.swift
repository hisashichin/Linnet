import Foundation

/// An original as the library's notes know it again after its folder moved or got another name: its file name and its
/// camera time, or its size when it has no time. The camera's own time, whatever was corrected in the app.
public struct OriginalNoteKey: Hashable, Sendable {
    public let text: String
    public init(path: String, capturedAt: String?, fileSize: Int64) {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        text = stem + "|" + (capturedAt ?? "size:\(fileSize)")
    }
    public init(_ photo: OriginalPhoto) { self.init(path: photo.path, capturedAt: photo.cameraTime, fileSize: photo.fileSize) }
    init(text: String) { self.text = text }
}

/// What a person decides about an original that no file beside it can hold, kept in `library_metadata` (one row each), so
/// it is backed up with the library and the original stays as the camera wrote it.
extension LibraryStore {
    private static let marksPrefix = "original.marks.v1."
    private struct StoredMarks: Codable { var rating: Int?; var flag: String? }

    /// One member's notes of a kind. `|` ends the member's part of the key and `}` comes right after it.
    func notes<Value: Decodable>(_ prefix: String, personID: UUID, as type: Value.Type) throws -> [OriginalNoteKey: Value] {
        let lead = prefix + personID.uuidString
        var result: [OriginalNoteKey: Value] = [:]
        for row in try connection().query("SELECT key,value FROM library_metadata WHERE key>=? AND key<?", [.text(lead + "|"), .text(lead + "}")]) {
            guard let value = try? JSONDecoder().decode(type, from: Data(row.string("value").utf8)) else { continue }
            result[OriginalNoteKey(text: String(try row.string("key").dropFirst(lead.count + 1)))] = value
        }
        return result
    }
    func note<Value: Decodable>(_ prefix: String, personID: UUID, _ key: OriginalNoteKey, as type: Value.Type) throws -> Value? {
        try connection().query("SELECT value FROM library_metadata WHERE key=?", [.text(prefix + personID.uuidString + "|" + key.text)]).first
            .flatMap { try? JSONDecoder().decode(type, from: Data($0.string("value").utf8)) }
    }
    func setNote<Value: Encodable>(_ prefix: String, personID: UUID, _ key: OriginalNoteKey, _ value: Value?, database db: SQLiteConnection) throws {
        let name = prefix + personID.uuidString + "|" + key.text
        guard let value else { try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(name)]); return }
        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(name), .text(try ImportCanonical.json(value))])
    }

    /// The stars and flags of a member's JPEG and HEIF originals. A RAW's are in the .xmp beside it, where Lightroom reads
    /// them; for these Lightroom writes into the picture itself, which the app never does.
    public func originalMarks(personID: UUID) throws -> [OriginalNoteKey: XMPMarks] {
        try notes(Self.marksPrefix, personID: personID, as: StoredMarks.self).mapValues { XMPMarks(rating: $0.rating, flag: $0.flag.flatMap(XMPFlag.init)) }
    }
    /// Sets the stars (0 clears them), as `XMPRating.write` does for a RAW: with `expected`, only while they are still those.
    public func rateOriginal(_ photo: OriginalPhoto, personID: UUID, _ rating: Int, ifStill expected: XMPMarks? = nil) throws -> XMPRating.Outcome {
        guard XMPRating.range.contains(rating) else { throw XMPRatingError.outOfRange }
        return try changeMarks(photo, personID: personID, unless: { expected != nil && (expected?.rating ?? 0) != ($0.rating ?? 0) }) { $0.rating = rating == 0 ? nil : rating }
    }
    public func flagOriginal(_ photo: OriginalPhoto, personID: UUID, _ flag: XMPFlag?, ifStill expected: XMPMarks? = nil) throws -> XMPRating.Outcome {
        try changeMarks(photo, personID: personID, unless: { expected != nil && expected?.flag != $0.flag }) { $0.flag = flag }
    }
    private func changeMarks(_ photo: OriginalPhoto, personID: UUID, unless changed: (XMPMarks) -> Bool, _ change: (inout XMPMarks) -> Void) throws -> XMPRating.Outcome {
        let db = try connection(), key = OriginalNoteKey(photo)
        return try db.transaction {
            let stored = try note(Self.marksPrefix, personID: personID, key, as: StoredMarks.self), before = XMPMarks(rating: stored?.rating, flag: stored?.flag.flatMap(XMPFlag.init))
            guard !changed(before) else { return XMPRating.Outcome(before: before, written: false) }
            var after = before; change(&after)
            try setNote(Self.marksPrefix, personID: personID, key, after == XMPMarks() ? nil : StoredMarks(rating: after.rating, flag: after.flag?.rawValue), database: db)
            return XMPRating.Outcome(before: before, written: true)
        }
    }
}
