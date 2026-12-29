import Foundation

/// A finished photo as the year in review needs it: when it was taken, how it was rated and which species are named in it.
public struct ReviewWork: Equatable, Sendable, Identifiable {
    public let id: UUID
    /// "yyyy-MM-dd", by the corrected capture time when there is one.
    public let day: String
    public let rating: Int
    public let isFeatured: Bool
    /// Width over height; nil when the file's size is not known.
    public let aspect: Double?
    public let taxonIDs: [UUID]
    public init(id: UUID, day: String, rating: Int = 0, isFeatured: Bool = false, aspect: Double? = nil, taxonIDs: [UUID] = []) {
        self.id = id; self.day = day; self.rating = rating; self.isFeatured = isFeatured; self.aspect = aspect; self.taxonIDs = taxonIDs
    }
}

extension LibraryStore {
    /// One member's finished photos of the given years, all of them, in the order they were taken. Read-only.
    public func reviewWorks(personID: UUID, years: [Int]) throws -> [ReviewWork] {
        guard !years.isEmpty else { return [] }
        let db = try connection(), taken = "COALESCE(p.corrected_capture_local,p.capture_local)"
        let condition = "p.deleted_at IS NULL AND p.file_state='ready' AND p.media_role='personal' AND p.photographer_person_id=? AND substr(\(taken),1,4) IN (" + years.map { _ in "?" }.joined(separator: ",") + ")"
        let values = [SQLiteValue.text(personID.uuidString)] + years.map { SQLiteValue.text(String(format: "%04d", $0)) }
        return try db.readTransaction {
            var taxa: [UUID: [UUID]] = [:]
            for row in try db.query("SELECT pt.photo_id,pt.taxon_id FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id WHERE pt.deleted_at IS NULL AND \(condition) ORDER BY pt.created_at,pt.taxon_id", values) {
                taxa[try row.uuid("photo_id"), default: []].append(try row.uuid("taxon_id"))
            }
            return try db.query("SELECT p.id,\(taken) AS taken,p.rating,p.is_featured,p.pixel_width,p.pixel_height FROM photos p WHERE \(condition) ORDER BY taken,p.id", values).map { row in
                let id = try row.uuid("id"), width = try row.optionalInteger("pixel_width"), height = try row.optionalInteger("pixel_height")
                return ReviewWork(id: id, day: String(try row.string("taken").prefix(10)), rating: Int(try row.optionalInteger("rating") ?? 0), isFeatured: try row.integer("is_featured") == 1,
                                  aspect: width.flatMap { w in height.flatMap { h in w > 0 && h > 0 ? Double(w) / Double(h) : nil } }, taxonIDs: taxa[id] ?? [])
            }
        }
    }
}
