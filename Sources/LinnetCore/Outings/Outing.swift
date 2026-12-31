import Foundation

/// One person, one day, one eBird location. Two people out together each have their own.
/// One outing is one eBird checklist of one person, so the outings match the checklists eBird counts (a morning and an
/// afternoon list at one place are two outings). Records without a checklist (other sources) still go by day and place.
/// Birds noted in passing are the exception: Merlin saves each as a checklist of its own, two for one photo of two birds. Those
/// of one day at one place are shown together, and still count as many outings as they are checklists (`listCount`).
public struct OutingKey: Hashable, Codable, Sendable {
    public let personID: UUID
    public let date: String
    public let place: String
    /// The eBird Submission ID ("S…"; the first of those shown together), or empty for records without a checklist.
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
    /// Noted in passing (eBird's Incidental, which is what Merlin saves): not complete, with no duration or distance.
    public var isCasual: Bool { !isComplete && (durationMinutes ?? 0) == 0 && (distanceKilometers ?? 0) == 0 }

    /// Whether a checklist's fields as downloaded say so; the headings may be of any language's download.
    static func isComplete(_ raw: [String: String]) -> Bool {
        raw.first { CSVReader.normalizeHeader($0.key) == "allobsreported" }.map { ["1", "true", "yes"].contains($0.value.trimmingCharacters(in: .whitespaces).lowercased()) } ?? false
    }
    public static func isComplete(payload: String) -> Bool { isComplete((try? JSONDecoder().decode([String: String].self, from: Data(payload.utf8))) ?? [:]) }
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
    /// Set for a name eBird counts as no species ("Anas sp.", a hybrid, one of two): listed, but not among the species.
    public var uncountedAs: EBirdUncountedName? = nil
    /// The Submission IDs of the checklists it is on, earliest first, where an outing shows several together.
    public var listedOn: [String] = []
    /// Seen but not counted: eBird's "X", said as 未计数 everywhere.
    public var isUncounted: Bool { count == nil && hasUncounted }
    public var countText: String { count.map { String($0) + (hasUncounted ? "+" : "") } ?? (hasUncounted ? L("未计数") : "—") }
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
    /// Set for an outing made from photos, without a checklist.
    public var fromPhotos: PhotoMadeOuting? = nil
    /// When it began, "08:15": its first checklist's start, or its first photo.
    public var startTime: String? { checklists.first?.startTime ?? fromPhotos?.start }
    /// How many species the checklist has, as eBird counts them.
    public var speciesCount: Int { species.filter { $0.uncountedAs == nil }.count }
    public var date: String { id.date }
    /// How many outings it counts as: one for each checklist, so that every total is eBird's.
    public var listCount: Int { max(1, checklists.count) }
    /// Only birds noted in passing, one checklist or several.
    public var isCasual: Bool { !checklists.isEmpty && checklists.allSatisfy(\.isCasual) }
    /// The starts ("08:46") of the checklists a species is on, earliest first; empty with a single checklist.
    public func times(of species: OutingSpecies) -> [String] {
        species.listedOn.compactMap { id in checklists.first { $0.submissionID == id }?.startTime.map { String($0.prefix(5)) } }
    }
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
        if let fromPhotos { return fromPhotos.minutes.map { [$0] } ?? [] }
        return checklists.compactMap { item in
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
    public static func kilometers(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let r = Double.pi / 180, dLat = (b.0 - a.0) * r, dLon = (b.1 - a.1) * r
        let h = pow(sin(dLat / 2), 2) + cos(a.0 * r) * cos(b.0 * r) * pow(sin(dLon / 2), 2)
        return 12_742 * asin(min(1, sqrt(h)))
    }
}

extension Sequence where Element == Outing {
    /// How many outings these count as (`Outing.listCount`).
    public var listCount: Int { reduce(0) { $0 + $1.listCount } }
}

/// Finds an outing by the key of any checklist it shows: what was said of a photo, a folder chosen or a link may name another of
/// them than the first.
public struct OutingIndex: Sendable {
    private var ids: [OutingKey: OutingKey] = [:]
    public init(_ outings: [Outing]) {
        for outing in outings {
            for list in outing.checklists.dropFirst() { ids[OutingKey(personID: outing.id.personID, date: outing.id.date, place: outing.id.place, checklist: list.submissionID)] = outing.id }
            ids[outing.id] = outing.id
        }
    }
    public subscript(key: OutingKey) -> OutingKey? { ids[key] }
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
            let references = (try? referencesNewestFirst()) ?? [], reference = references.first
            if let reference {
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
                let complete = OutingChecklist.isComplete(raw)
                if let state = raw.first(where: { CSVReader.normalizeHeader($0.key) == "stateprovince" })?.value, let code = EBirdRegionStore.normalized(state) { regions[id] = code }
                checklists[id] = (OutingChecklist(id: id, submissionID: fields.submissionID, startTime: fields.observedTime,
                    durationMinutes: fields.durationMinutes, distanceKilometers: distance, isComplete: complete), fields.locationID)
            }
            var groups: [OutingKey: (location: UUID?, entries: [ObservationFields])] = [:], casual: [OutingKey: [(key: OutingKey, start: String)]] = [:]
            for row in try db.query("""
                SELECT o.*,oo.person_id AS observer_id FROM observations o
                JOIN observation_observers oo ON oo.observation_id=o.id AND oo.deleted_at IS NULL
                WHERE o.deleted_at IS NULL AND NOT (o.count_kind='exact' AND o.count_value=0) ORDER BY o.observed_on,o.observed_time,o.id
                """) {
                let fields = try ObservationFields(row: row), person = try row.uuid("observer_id")
                let location = fields.checklistID.flatMap { checklists[$0]?.1 } ?? fields.locationID
                let place = location.map { id in locations[id]?.sourceLocationID.map { "source:" + $0 } ?? "location:" + id.uuidString } ?? "unknown"
                let key = OutingKey(personID: person, date: fields.observedOn, place: place, checklist: fields.checklistID.flatMap { checklists[$0]?.0.submissionID } ?? "")
                if groups[key] == nil, place != "unknown", let list = fields.checklistID.flatMap({ checklists[$0]?.0 }), list.isCasual {
                    casual[OutingKey(personID: person, date: fields.observedOn, place: place), default: []].append((key, list.startTime ?? ""))
                }
                groups[key, default: (location, [])].entries.append(fields)
            }
            // Birds noted in passing at one place on one day are seen together, under the first of their checklists.
            for lists in casual.values where lists.count > 1 {
                let ordered = lists.sorted { ($0.start, $0.key.checklist) < ($1.start, $1.key.checklist) }.map(\.key)
                for key in ordered.dropFirst() { groups[ordered[0]]!.entries += groups.removeValue(forKey: key)!.entries }
            }
            var all: [Outing] = []
            for (key, group) in groups {
                guard let person = people[key.personID] else { continue }
                let place = group.location.flatMap { locations[$0] }
                let lists = Set(group.entries.compactMap(\.checklistID)).compactMap { checklists[$0]?.0 }.sorted { ($0.startTime ?? "", $0.submissionID) < ($1.startTime ?? "", $1.submissionID) }
                let species = Dictionary(grouping: group.entries) { $0.taxonID?.uuidString ?? "name:" + EBirdTaxonomyReference.nameKey($0.originalScientificName ?? "") }.map { id, entries in
                    let taxonID = entries[0].taxonID, taxon = taxonID.flatMap { taxa[$0] }
                    var total: Int64?, uncounted = false
                    for entry in entries {
                        guard case let .exact(value) = entry.count else { uncounted = true; continue }
                        // Saturates: a library imported before the count limit may hold values near Int64.max.
                        let (sum, overflow) = (total ?? 0).addingReportingOverflow(value)
                        total = overflow ? .max : sum
                    }
                    let original = entries[0].originalCommonName ?? entries[0].originalScientificName ?? L("未鉴定")
                    // One not matched to a species is still told by its scientific name where eBird has it once: for its name in the interface's language.
                    let named = taxonID == nil ? (reference?.byName[EBirdTaxonomyReference.nameKey(entries[0].originalScientificName ?? "")] ?? []).filter { $0.category == "species" } : []
                    return OutingSpecies(id: id, taxonID: taxonID, taxon: taxon, originalName: original,
                        scientificName: taxon?.scientificName ?? entries[0].originalScientificName ?? "", ebirdCode: taxonID.flatMap { codes[$0] } ?? (named.count == 1 ? named[0].code : nil), count: total, hasUncounted: uncounted,
                        uncountedAs: taxonID == nil ? entries[0].originalScientificName.flatMap { EBirdTaxonomyReference.uncounted(name: $0, in: references) } : nil,
                        listedOn: lists.count > 1 ? lists.filter { list in entries.contains { $0.checklistID == list.id } }.map(\.submissionID) : [])
                }.map { ($0, reference?.sequence(code: $0.ebirdCode, scientificName: $0.scientificName) ?? .infinity) }
                    // In eBird's own order, as on the checklist's page there; what its list does not know comes last, by name.
                    .sorted { ($0.1, $0.0.scientificName, $0.0.id) < ($1.1, $1.0.scientificName, $1.0.id) }.map(\.0)
                all.append(Outing(id: key, person: person, placeName: place?.name ?? L("地点未记录"), latitude: place?.latitude, longitude: place?.longitude,
                                  regionCode: lists.lazy.compactMap { regions[$0.id] }.first, checklists: lists, species: species))
            }
            all += try photoOutings(beside: all, people: people, codes: codes, taxa: taxa, sequence: { reference?.sequence(code: $0, scientificName: $1) ?? .infinity }, database: db)
            return all.filter { personID == nil || $0.id.personID == personID }.sorted {
                ($0.date, $0.startTime ?? "", $0.placeName, $0.id.personID.uuidString) > ($1.date, $1.startTime ?? "", $1.placeName, $1.id.personID.uuidString)
            }
        }
    }

    /// The outings one observation belongs to, one for each of its observers, keyed as `outings(personID:)` keys them (the
    /// checklist's location first, then the observation's own) by the observation's own checklist: `OutingIndex` finds the
    /// outing that shows it. Read-only.
    public func outingKeys(observationID: UUID) throws -> [OutingKey] {
        let db = try connection()
        return try db.readTransaction { try outingKeys(observationID: observationID, database: db) }
    }

    /// The outings finished photos were put into by hand, or linked to through an observation of that outing, by photo. Such a link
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
            for (photo, outing) in try workPlaces(database: db) { links[photo] = [outing] }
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
}
