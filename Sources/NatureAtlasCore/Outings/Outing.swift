import Foundation

/// One person, one day, one eBird location. Two people out together each have their own.
/// One outing is one eBird checklist of one person, so the outings match the checklists eBird counts (a morning and an
/// afternoon list at one place are two outings). Records without a checklist (other sources) still go by day and place.
public struct OutingKey: Hashable, Codable, Sendable {
    public let personID: UUID
    public let date: String
    public let place: String
    /// The eBird Submission ID ("S…"), or empty for records without a checklist.
    public let checklist: String
    public init(personID: UUID, date: String, place: String, checklist: String = "") {
        self.personID = personID; self.date = date; self.place = place; self.checklist = checklist
    }
}

public struct OutingChecklist: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let submissionID: String
    public let startTime: String?
    public let durationMinutes: Double?
    public let distanceKilometers: Double?
    /// eBird "All Obs Reported": every species identified was reported, which eBird calls a complete checklist.
    public var isComplete = false
}

public struct OutingSpecies: Equatable, Sendable, Identifiable {
    public let id: String
    public let taxonID: UUID?
    public let taxon: TaxonFields?
    public let originalName: String
    public let scientificName: String
    public let ebirdCode: String?
    /// Sum of exact counts; nil when no checklist recorded a number.
    public let count: Int64?
    public let hasUncounted: Bool
    public var countText: String { count.map { String($0) + (hasUncounted ? "+" : "") } ?? (hasUncounted ? "X" : "—") }
}

public struct Outing: Equatable, Sendable, Identifiable {
    public let id: OutingKey
    public let person: Person
    public let placeName: String
    public let latitude: Double?
    public let longitude: Double?
    /// eBird province or country, such as JP-12. Nothing finer is ever sent to eBird.
    public let regionCode: String?
    public let checklists: [OutingChecklist]
    public let species: [OutingSpecies]
    public var date: String { id.date }
    public var isComplete: Bool { checklists.contains(where: \.isComplete) }
    /// The latest complete checklist among outings listed newest first, or the latest of all when none is complete: an
    /// incomplete one is mostly a species or two noted in passing, seldom with photos.
    public static func latestComplete(_ outings: [Outing]) -> Outing? { outings.first(where: \.isComplete) ?? outings.first }
    /// Complete checklists among the outing's, each counted: a morning and an afternoon list at one place are two.
    public var completeChecklistCount: Int { checklists.filter(\.isComplete).count }
    public var distanceKilometers: Double? {
        let values = checklists.compactMap(\.distanceKilometers); return values.isEmpty ? nil : values.reduce(0, +)
    }
    /// Minutes since midnight covered by checklists that recorded a start.
    /// A duration over a day (only in libraries imported before the limit) counts as a day, so it cannot trap.
    public var timeWindows: [ClosedRange<Int>] {
        checklists.compactMap { item in
            guard let start = item.startTime.flatMap(Self.minutes) else { return nil }
            let duration = item.durationMinutes.map { $0.isFinite ? min(max($0, 0), ObservationLimits.maxDurationMinutes) : 0 } ?? 0
            return start...(start + Int(duration))
        }
    }
    static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }
    static func kilometers(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let r = Double.pi / 180, dLat = (b.0 - a.0) * r, dLon = (b.1 - a.1) * r
        let h = pow(sin(dLat / 2), 2) + cos(a.0 * r) * cos(b.0 * r) * pow(sin(dLon / 2), 2)
        return 12_742 * asin(min(1, sqrt(h)))
    }
}

extension LibraryStore {
    /// Read-only. Newest first. Nothing is stored: the grouping can change without touching any record.
    public func outings(personID: UUID? = nil) throws -> [Outing] {
        let db = try connection()
        return try db.readTransaction {
            let people = try Dictionary(uniqueKeysWithValues: ConfigurationRepository.people(db).map { ($0.id, $0) })
            let locations = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM locations WHERE deleted_at IS NULL").map { (try $0.uuid("id"), try LocationFields(row: $0)) })
            let taxa = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM taxa WHERE deleted_at IS NULL").map { (try $0.uuid("id"), try TaxonFields(row: $0)) })
            var codes: [UUID: String] = [:]
            for row in try db.query("SELECT taxon_id,source_taxon_id FROM taxon_source_mappings WHERE source='ebird' AND status='confirmed' AND taxon_id IS NOT NULL AND source_taxon_id IS NOT NULL AND deleted_at IS NULL ORDER BY taxonomy_version") {
                codes[try row.uuid("taxon_id")] = try row.string("source_taxon_id")
            }
            // A species matched by name alone (a new species filled in after an import) has no code in its mapping;
            // the newest local eBird reference gives it one from the exact scientific name, so a genus moved in that
            // version (Emberiza → Schoeniclus) still meets the bird model's class, which is keyed by code.
            if let reference = (try? localEBirdReferences())?.max(by: { $0.manifest.version.compare($1.manifest.version, options: .numeric) == .orderedAscending }) {
                for (id, taxon) in taxa where codes[id] == nil && taxon.rank == .species {
                    let found = (reference.byName[EBirdTaxonomyReference.nameKey(taxon.scientificName)] ?? []).filter { $0.category == "species" }
                    if found.count == 1 { codes[id] = found[0].code }
                }
            }
            var checklists: [UUID: (OutingChecklist, UUID?)] = [:], regions: [UUID: String] = [:]
            for row in try db.query("SELECT * FROM checklists WHERE deleted_at IS NULL") {
                let id = try row.uuid("id"), fields = try ChecklistFields(row: row)
                let raw = (try? JSONDecoder().decode([String: String].self, from: Data(fields.rawPayload.utf8))) ?? [:]
                let distance = raw.first { CSVReader.normalizeHeader($0.key) == "distancetraveledkm" }.flatMap { Double($0.value.trimmingCharacters(in: .whitespaces)) }
                let complete = raw.first { CSVReader.normalizeHeader($0.key) == "allobsreported" }.map { ["1", "true", "yes"].contains($0.value.trimmingCharacters(in: .whitespaces).lowercased()) } ?? false
                if let state = raw.first(where: { CSVReader.normalizeHeader($0.key) == "stateprovince" })?.value, let code = EBirdRegionStore.normalized(state) { regions[id] = code }
                checklists[id] = (OutingChecklist(id: id, submissionID: fields.submissionID, startTime: fields.observedTime,
                    durationMinutes: fields.durationMinutes, distanceKilometers: distance, isComplete: complete), fields.locationID)
            }
            var groups: [OutingKey: (location: UUID?, entries: [ObservationFields])] = [:]
            for row in try db.query("""
                SELECT o.*,oo.person_id AS observer_id FROM observations o
                JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL
                WHERE o.deleted_at IS NULL AND NOT (o.count_kind='exact' AND o.count_value=0) ORDER BY o.observed_on,o.observed_time,o.id
                """) {
                let fields = try ObservationFields(row: row), person = try row.uuid("observer_id")
                let location = fields.checklistID.flatMap { checklists[$0]?.1 } ?? fields.locationID
                let place = location.map { id in locations[id]?.sourceLocationID.map { "source:" + $0 } ?? "location:" + id.uuidString } ?? "unknown"
                let key = OutingKey(personID: person, date: fields.observedOn, place: place, checklist: fields.checklistID.flatMap { checklists[$0]?.0.submissionID } ?? "")
                groups[key, default: (location, [])].entries.append(fields)
            }
            var all: [Outing] = []
            for (key, group) in groups {
                guard let person = people[key.personID] else { continue }
                let place = group.location.flatMap { locations[$0] }
                let species = Dictionary(grouping: group.entries) { $0.taxonID?.uuidString ?? "name:" + EBirdTaxonomyReference.nameKey($0.originalScientificName ?? "") }.map { id, entries in
                    let taxonID = entries[0].taxonID, taxon = taxonID.flatMap { taxa[$0] }
                    var total: Int64?, uncounted = false
                    for entry in entries {
                        guard case let .exact(value) = entry.count else { uncounted = true; continue }
                        // Saturates: a library imported before the count limit may hold values near Int64.max.
                        let (sum, overflow) = (total ?? 0).addingReportingOverflow(value)
                        total = overflow ? .max : sum
                    }
                    let original = entries[0].originalCommonName ?? entries[0].originalScientificName ?? "未鉴定"
                    return OutingSpecies(id: id, taxonID: taxonID, taxon: taxon, originalName: original,
                        scientificName: taxon?.scientificName ?? entries[0].originalScientificName ?? "", ebirdCode: taxonID.flatMap { codes[$0] }, count: total, hasUncounted: uncounted)
                }.sorted { ($0.scientificName, $0.id) < ($1.scientificName, $1.id) }
                let lists = Set(group.entries.compactMap(\.checklistID)).compactMap { checklists[$0]?.0 }.sorted { ($0.startTime ?? "", $0.submissionID) < ($1.startTime ?? "", $1.submissionID) }
                all.append(Outing(id: key, person: person, placeName: place?.name ?? "地点未记录", latitude: place?.latitude, longitude: place?.longitude,
                                  regionCode: lists.lazy.compactMap { regions[$0.id] }.first, checklists: lists, species: species))
            }
            return all.filter { personID == nil || $0.id.personID == personID }.sorted {
                ($0.date, $0.checklists.first?.startTime ?? "", $0.placeName, $0.id.personID.uuidString) > ($1.date, $1.checklists.first?.startTime ?? "", $1.placeName, $1.id.personID.uuidString)
            }
        }
    }

    /// The outings one observation belongs to, one for each of its observers, keyed exactly as `outings(personID:)` keys
    /// them (the checklist's location first, then the observation's own). Read-only.
    public func outingKeys(observationID: UUID) throws -> [OutingKey] {
        let db = try connection()
        return try db.readTransaction { try outingKeys(observationID: observationID, database: db) }
    }

    /// The outings finished photos were linked to by hand, through an observation of that outing, by photo. Such a link
    /// settles which of a day's outings a photo belongs to; time and position only decide for photos without one.
    /// Links are few (made one by one in the photo editor), so the whole library is read at once.
    public func photoOutingLinks() throws -> [UUID: Set<OutingKey>] {
        let db = try connection()
        return try db.readTransaction {
            var keys: [UUID: [OutingKey]] = [:], links: [UUID: Set<OutingKey>] = [:]
            for row in try db.query("""
                SELECT po.photo_id,po.observation_id FROM photo_observations po JOIN photos p ON p.id=po.photo_id AND p.deleted_at IS NULL
                WHERE po.deleted_at IS NULL
                """) {
                let observation = try row.uuid("observation_id")
                if keys[observation] == nil { keys[observation] = try outingKeys(observationID: observation, database: db) }
                links[try row.uuid("photo_id"), default: []].formUnion(keys[observation] ?? [])
            }
            return links.filter { !$0.value.isEmpty }
        }
    }

    private func outingKeys(observationID: UUID, database db: SQLiteConnection) throws -> [OutingKey] {
        guard let row = try db.query("SELECT * FROM observations WHERE id=? AND deleted_at IS NULL", [.text(observationID.uuidString)]).first else { return [] }
        let fields = try ObservationFields(row: row)
        var location = fields.locationID, submission = ""
        if let checklist = fields.checklistID,
           let list = try db.query("SELECT location_id,submission_id FROM checklists WHERE id=? AND deleted_at IS NULL", [.text(checklist.uuidString)]).first {
            submission = (try? list.string("submission_id")) ?? ""
            if let id = try list.optionalUUID("location_id") { location = id }
        }
        let place = try location.map { id -> String in
            let source = try db.query("SELECT * FROM locations WHERE id=? AND deleted_at IS NULL", [.text(id.uuidString)]).first.map { try LocationFields(row: $0) }?.sourceLocationID
            return source.map { "source:" + $0 } ?? "location:" + id.uuidString
        } ?? "unknown"
        return try db.query("SELECT person_id FROM observation_observers WHERE observation_id=? AND deleted_at IS NULL ORDER BY person_id", [.text(observationID.uuidString)])
            .map { OutingKey(personID: try $0.uuid("person_id"), date: fields.observedOn, place: place, checklist: submission) }
    }

    /// Finished photos of this person on this day, used to mark which originals became works.
    public func outingWorks(personID: UUID, date: String) throws -> [OutingWork] {
        try connection().query("""
            SELECT id,original_filename,subsecond,COALESCE(corrected_capture_local,capture_local) AS at FROM photos
            WHERE deleted_at IS NULL AND media_role='personal' AND photographer_person_id=? AND substr(COALESCE(corrected_capture_local,capture_local),1,10)=?
            """, [.text(personID.uuidString), .text(date)]).map {
            OutingWork(photoID: try $0.uuid("id"), stem: ((try $0.string("original_filename")) as NSString).deletingPathExtension, capturedAt: try $0.string("at"), subsecond: try $0.optionalString("subsecond"))
        }
    }
}

public struct OutingWork: Equatable, Sendable {
    public let photoID: UUID
    public let stem: String
    public let capturedAt: String
    public let subsecond: String?
    public init(photoID: UUID, stem: String, capturedAt: String, subsecond: String? = nil) { self.photoID = photoID; self.stem = stem; self.capturedAt = capturedAt; self.subsecond = subsecond }
}
