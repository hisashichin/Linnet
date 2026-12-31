import Foundation

struct LifeDexOwnerTaxon: Hashable { let personID: UUID; let taxonID: UUID }
private struct LifeDexSourceIdentity: Hashable {
    let source: DataSource
    let version: String
    let externalID: String?
    let name: String
    init(source: DataSource, version: String, externalID: String?, name: String) {
        self.source = source; self.version = version; self.externalID = externalID
        self.name = externalID == nil ? EBirdTaxonomyReference.nameKey(name) : ""
    }
}

/// One record or photo; for originals, all of one species (the id is the species'), of which each member's first counts.
struct LifeDexRecord: Hashable { let kind: LifeDexEvidenceKind; let id: UUID; var key: String { kind.rawValue + "." + id.uuidString } }

/// What one record or photo says. It follows from the record itself, what is linked to it (observers, checklist, species,
/// its assessment) and the context (`LifeDexEvidenceQuery.Context`), and from no other record: when one changes, only
/// that one is read again.
private struct LifeDexFinding {
    var issues: [LifeDexReviewItem] = []
    /// Its provenance can be confirmed; `waitsSince`: it has not been yet, or has changed since (the day, for the order).
    var isReviewable = false
    var waitsSince: String?
    var evidence: [(species: LifeDexOwnerTaxon, item: LifeDexEvidence)] = []
    var reasons: [(species: LifeDexOwnerTaxon, reason: String)] = []
    var clocks: [(species: LifeDexOwnerTaxon, day: String, clock: String)] = []
    var covers: [(species: LifeDexOwnerTaxon, photo: Photo, isRepresentative: Bool)] = []
    var eBirdOrder: (taxon: UUID, place: Double)?
    var isEmpty: Bool { issues.isEmpty && !isReviewable && evidence.isEmpty && reasons.isEmpty && eBirdOrder == nil }
}

/// Reads existing evidence only. No inferred observers, photo identifications, dates or Checklists.
///
/// Read whole once, it is then kept and follows the changes made to the library (`follow`): with 16,000 records a whole
/// reading takes 1.6 seconds, and confirming one photo asked for three.
struct LifeDexEvidenceQuery {
    var people: [UUID: Person] { context.people }
    var taxa: [UUID: Taxon] { context.taxa }
    private(set) var photos: [UUID: Photo]
    private(set) var states: [LifeDexOwnerTaxon: LifeDexState] = [:]
    /// For the order of species first seen on one day: the earliest time that day a record or photo of each names
    /// ("08:46"), and each species' place in eBird's own order, from the checklists.
    private(set) var firstTimes: [LifeDexOwnerTaxon: String] = [:]
    private(set) var eBirdOrders: [UUID: Double] = [:]
    private(set) var reviews: [LifeDexReviewItem] = []
    private(set) var provenanceReviewable: Set<String> = []
    /// Of those, the records and photos not confirmed yet, or changed since: what automatic admission confirms.
    private(set) var unverified: [LifeDexEvidenceSelection] = []
    let taxonProblems: [UUID: String]

    private let personIDs: Set<UUID>
    private let context: Context
    private var findings: [LifeDexRecord: LifeDexFinding] = [:]
    /// The records behind each species' state and behind each species' place in eBird's order.
    private var behind: [LifeDexOwnerTaxon: Set<LifeDexRecord>] = [:]
    private var ordering: [UUID: Set<LifeDexRecord>] = [:]
    private var issues: [String: LifeDexReviewItem] = [:]
    private var waiting: [LifeDexRecord: String] = [:]

    static func isTestLabel(_ value: String) -> Bool {
        value.range(of: "(?i)(^|[^a-z])(TEST|DEMO|FIXTURE|PREVIEW)([^a-z]|$)|测试|演示|临时展示", options: .regularExpression) != nil
    }

    init(database db: SQLiteConnection, personIDs: Set<UUID>, taxonIDs: Set<UUID>? = nil) throws {
        let context = try Context(db)
        let read = try Self.read(taxonIDs.map(Scope.species) ?? .everything, context: context, personIDs: personIDs, database: db)
        self.personIDs = personIDs; self.context = context; photos = read.photos
        taxonProblems = Dictionary(uniqueKeysWithValues: context.taxa.keys.compactMap { id in context.taxonProblem(id).map { (id, $0) } })
        for (record, finding) in read.findings { insert(finding, of: record) }
        for species in behind.keys { settle(species) }
        for taxon in ordering.keys { settleOrder(taxon) }
        publish()
    }

    // MARK: Following changes

    /// The tables this reads; everything else in the library can change without changing it.
    static let tables: Set<String> = ["observations", "observation_observers", "checklists", "photos", "photo_taxa", "photo_non_birds", "lifedex_evidence_assessments",
                                      "persons", "taxa", "taxon_source_mappings", "taxonomy_reviews", "library_metadata", "lifedex_events", "lifedex_entries", "originals", "original_identifications"]
    /// More records than this are read as quickly from the start.
    private static let mostRecords = 2_000

    /// Brings this up to date with `changes`, reading only the records they touch. False, and nothing has changed here, when
    /// they reach further: a species, a name's mapping or a member changed, or something was deleted for good. Then it is
    /// to be read again from the start, as before.
    mutating func follow(_ changes: [SQLiteChange], database db: SQLiteConnection) throws -> Bool {
        var rows: [String: Set<Int64>] = [:], deletions = Set<String>()
        for change in changes { if change.isDeletion { deletions.insert(change.table) } else { rows[change.table, default: []].insert(change.row) } }
        for table in ["persons", "taxa", "taxon_source_mappings", "taxonomy_reviews"] where rows[table] != nil || deletions.contains(table) { return false }
        for table in ["observations", "observation_observers", "checklists", "photos", "photo_taxa", "lifedex_evidence_assessments", "lifedex_events", "lifedex_entries", "originals", "original_identifications"] where deletions.contains(table) { return false }
        func find(_ sql: String, _ table: String) throws -> [SQLiteRow] {
            guard let touched = rows[table], !touched.isEmpty else { return [] }
            return try db.query(sql, [.text("[" + touched.map(String.init).joined(separator: ",") + "]")])
        }
        let these = "rowid IN (SELECT value FROM json_each(?))"
        guard try find("SELECT 1 FROM lifedex_events WHERE kind IN ('split','merge') AND \(these) LIMIT 1", "lifedex_events").isEmpty,
              try find("SELECT 1 FROM library_metadata WHERE key LIKE '\(Context.mappingPrefix)%' AND \(these) LIMIT 1", "library_metadata").isEmpty else { return false }
        // A deleted row no longer says which it was: none of the mappings' is gone if there are as many.
        if deletions.contains("library_metadata"),
           try db.query("SELECT count(*) AS n FROM library_metadata WHERE key LIKE '\(Context.mappingPrefix)%'")[0].integer("n") != Int64(context.mappingCount) { return false }
        // A species numbered since matters only where its classification is in question (`staysMeanwhile`).
        let numbered = try rows["lifedex_entries"] == nil ? context.numbered : Context.numbered(db)
        guard !numbered.symmetricDifference(context.numbered).contains(where: { context.taxonProblem($0.taxonID) == "concept_change" }) else { return false }
        let nonBirds = try rows["photo_non_birds"] == nil && !deletions.contains("photo_non_birds") ? context.nonBirds : Context.nonBirds(db)

        var observations = try Set(find("SELECT id FROM observations WHERE \(these)", "observations").map { try $0.uuid("id") })
        try observations.formUnion(find("SELECT observation_id FROM observation_observers WHERE \(these)", "observation_observers").map { try $0.uuid("observation_id") })
        try observations.formUnion(find("SELECT id FROM observations WHERE checklist_id IN (SELECT id FROM checklists WHERE \(these))", "checklists").map { try $0.uuid("id") })
        var photos = try Set(find("SELECT id FROM photos WHERE \(these)", "photos").map { try $0.uuid("id") }).union(nonBirds.symmetricDifference(context.nonBirds))
        try photos.formUnion(find("SELECT photo_id FROM photo_taxa WHERE \(these)", "photo_taxa").map { try $0.uuid("photo_id") })
        for row in try find("SELECT kind,record_id FROM lifedex_evidence_assessments WHERE \(these)", "lifedex_evidence_assessments") {
            if try row.enumValue("kind", as: LifeDexEvidenceKind.self) == .observation { observations.insert(try row.uuid("record_id")) } else { photos.insert(try row.uuid("record_id")) }
        }
        // The species named on the originals that changed, and those no longer named on them.
        var originals = try Set(find("SELECT taxon_id FROM original_identifications WHERE taxon_id IS NOT NULL AND \(these)", "original_identifications").map { try $0.uuid("taxon_id") })
        try originals.formUnion(find("SELECT DISTINCT taxon_id FROM original_identifications WHERE taxon_id IS NOT NULL AND original_id IN (SELECT id FROM originals WHERE \(these))", "originals").map { try $0.uuid("taxon_id") })
        guard observations.count + photos.count + originals.count <= Self.mostRecords else { return false }
        let read = try observations.isEmpty && photos.isEmpty && originals.isEmpty ? (findings: [:], photos: [:])
            : Self.read(.records(observations: observations, photos: photos, originals: originals), context: context, personIDs: personIDs, database: db)

        // Nothing below can fail: what was read before stays whole until here.
        context.numbered = numbered; context.nonBirds = nonBirds
        var species = Set<LifeDexOwnerTaxon>(), taxa = Set<UUID>()
        for record in observations.map({ LifeDexRecord(kind: .observation, id: $0) }) + photos.map({ LifeDexRecord(kind: .photo, id: $0) }) + originals.map({ LifeDexRecord(kind: .original, id: $0) }) {
            for finding in [remove(record), read.findings[record]].compactMap({ $0 }) {
                species.formUnion(finding.evidence.map(\.species)); if let order = finding.eBirdOrder { taxa.insert(order.taxon) }
            }
            if let finding = read.findings[record] { insert(finding, of: record) }
        }
        for id in photos { self.photos[id] = read.photos[id] }
        for key in species { settle(key) }
        for taxon in taxa { settleOrder(taxon) }
        publish()
        return true
    }

    private mutating func insert(_ finding: LifeDexFinding, of record: LifeDexRecord) {
        findings[record] = finding
        for item in finding.evidence { behind[item.species, default: []].insert(record) }
        if let order = finding.eBirdOrder { ordering[order.taxon, default: []].insert(record) }
        for issue in finding.issues { issues[issue.id] = issue }
        if finding.isReviewable { provenanceReviewable.insert(record.key) }
        if let day = finding.waitsSince { waiting[record] = day }
    }
    private mutating func remove(_ record: LifeDexRecord) -> LifeDexFinding? {
        guard let finding = findings.removeValue(forKey: record) else { return nil }
        for item in finding.evidence { behind[item.species]?.remove(record) }
        if let order = finding.eBirdOrder { ordering[order.taxon]?.remove(record) }
        // An issue names its record, so no other record has the same one.
        for issue in finding.issues { issues[issue.id] = nil }
        provenanceReviewable.remove(record.key); waiting[record] = nil
        return finding
    }

    /// A species' state from every record behind it.
    private mutating func settle(_ key: LifeDexOwnerTaxon) {
        var items: [LifeDexEvidence] = [], reasons = Set<String>(), clocks: [String: String] = [:], shots: [String: String] = [:], covers: [(photo: Photo, isRepresentative: Bool)] = []
        for record in behind[key] ?? [] {
            guard let finding = findings[record] else { continue }
            for one in finding.evidence where one.species == key { items.append(one.item) }
            for one in finding.reasons where one.species == key { reasons.insert(one.reason) }
            for one in finding.clocks where one.species == key {
                if record.kind == .original { shots[one.day] = one.clock } else { clocks[one.day] = min(clocks[one.day] ?? one.clock, one.clock) }
            }
            for one in finding.covers where one.species == key { covers.append((one.photo, one.isRepresentative)) }
        }
        guard !items.isEmpty else { behind[key] = nil; states[key] = nil; firstTimes[key] = nil; return }
        let ordered = items.sorted { ($0.localDate ?? "9999-99-99", $0.kind.rawValue, $0.recordID.uuidString) < ($1.localDate ?? "9999-99-99", $1.kind.rawValue, $1.recordID.uuidString) }
        let earliest = ordered.compactMap(\.localDate).min()
        let discovery = earliest.map { day in LifeDexDiscovery(firstKnownOn: day, evidence: ordered.filter { $0.localDate == day }, hasUndatedEvidence: ordered.contains { $0.localDate == nil }) }
        let cover = covers.sorted { a, b in
            if a.isRepresentative != b.isRepresentative { return a.isRepresentative }
            if a.photo.fields.isFeatured != b.photo.fields.isFeatured { return a.photo.fields.isFeatured }
            if a.photo.fields.rating != b.photo.fields.rating { return (a.photo.fields.rating ?? 0) > (b.photo.fields.rating ?? 0) }
            return a.photo.id.uuidString < b.photo.id.uuidString
        }.first?.photo.id
        states[key] = LifeDexState(observed: ordered.contains { $0.kind == .observation }, photographed: ordered.contains { $0.kind != .observation }, discovery: discovery, evidence: ordered, representativePhotoID: cover, reviewReasons: reasons.sorted())
        // The time an original was taken orders a species only where nothing else speaks of that day, so that naming originals never
        // moves the numbers of species that a checklist or a finished photo has.
        firstTimes[key] = earliest.flatMap { day in clocks[day] ?? (ordered.contains { $0.localDate == day && $0.kind != .original } ? nil : shots[day]) }
    }
    /// The place given by the first of its records that names one.
    private mutating func settleOrder(_ taxon: UUID) {
        let first = ordering[taxon]?.min { $0.id.uuidString < $1.id.uuidString }
        eBirdOrders[taxon] = first.flatMap { findings[$0]?.eBirdOrder?.place }
        if first == nil { ordering[taxon] = nil }
    }
    private mutating func publish() {
        // The id is built from five fields; sort by the stored key instead of rebuilding it per comparison.
        reviews = issues.sorted { $0.key < $1.key }.map(\.value)
        // The records by day, then the photos.
        unverified = waiting.sorted { ($0.key.kind == .photo ? 1 : 0, $0.value, $0.key.id.uuidString) < ($1.key.kind == .photo ? 1 : 0, $1.value, $1.key.id.uuidString) }
            .map { LifeDexEvidenceSelection(kind: $0.key.kind, recordID: $0.key.id) }
    }

    // MARK: Reading

    /// Which records to read: all of them, those of some species, or these.
    private enum Scope { case everything, species(Set<UUID>), records(observations: Set<UUID>, photos: Set<UUID>, originals: Set<UUID>) }

    /// What every record is read against: the members, the species and what is known of them.
    private final class Context {
        static let mappingPrefix = "taxonomy.mapping.v1."
        let people: [UUID: Person]
        let taxa: [UUID: Taxon]
        /// The species with a number already.
        var numbered: Set<LifeDexOwnerTaxon>
        /// The works marked as not a bird.
        var nonBirds: Set<UUID>
        private let mappingsByIdentity: [LifeDexSourceIdentity: [(id: UUID, fields: TaxonMappingFields)]]
        private let verificationValues: [String: String]
        private let conflictingConceptTaxa: Set<UUID>, blockedConcepts: Set<UUID>, ambiguousNames: Set<String>
        private var verificationCache: [UUID: TaxonomyMappingVerification?] = [:]
        private var knownProblems: [UUID: String?] = [:]
        private var validDays: [String: Bool] = [:]
        var mappingCount: Int { verificationValues.count }

        init(_ db: SQLiteConnection) throws {
            people = try Dictionary(uniqueKeysWithValues: ConfigurationRepository.people(db).map { ($0.id, $0) })
            let taxa = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM taxa").map {
                let taxon = try ArchiveRepository.decode(TaxonFields.self, $0); return (taxon.id, taxon)
            })
            self.taxa = taxa
            let values = try Dictionary(uniqueKeysWithValues: db.query("SELECT key,value FROM library_metadata WHERE key LIKE '\(Self.mappingPrefix)%'").map { (try $0.string("key"), try $0.string("value")) })
            verificationValues = values
            let mappings = try db.query("SELECT * FROM taxon_source_mappings WHERE deleted_at IS NULL")
                .map { (id: try $0.uuid("id"), fields: try TaxonMappingFields(row: $0)) }
            mappingsByIdentity = Dictionary(grouping: mappings) {
                LifeDexSourceIdentity(source: $0.fields.source, version: $0.fields.taxonomyVersion,
                                      externalID: $0.fields.sourceTaxonID, name: $0.fields.originalScientificName)
            }
            var conceptsByTaxon: [UUID: Set<String>] = [:], taxaByConcept: [String: Set<UUID>] = [:], cache: [UUID: TaxonomyMappingVerification?] = [:]
            for mapping in mappings where mapping.fields.status == .confirmed {
                guard let target = mapping.fields.taxonID else { continue }
                let verification = try Self.decode(values[Self.mappingPrefix + mapping.id.uuidString]); cache[mapping.id] = .some(verification)
                guard let verification else { continue }
                conceptsByTaxon[target, default: []].insert(verification.taxon.conceptID)
                taxaByConcept[verification.taxon.conceptID, default: []].insert(target)
            }
            verificationCache = cache
            conflictingConceptTaxa = Set(conceptsByTaxon.filter { $0.value.count > 1 }.map(\.key))
                .union(taxaByConcept.filter { $0.value.count > 1 }.flatMap(\.value))
            let scientificConflicts = try db.query("SELECT DISTINCT taxon_id FROM taxonomy_reviews WHERE " + LibraryStore.reviewBlocks + " AND taxon_id IS NOT NULL").map { try $0.uuid("taxon_id") }
            blockedConcepts = try Set(LifeDexEvidenceQuery.conceptChanges(db).flatMap { $0.fromTaxonIDs + $0.toTaxonIDs }).union(scientificConflicts)
            ambiguousNames = Set(Dictionary(grouping: taxa.values.filter { $0.metadata.deletedAt == nil && $0.fields.status == .accepted && $0.fields.rank == .species },
                                            by: { EBirdTaxonomyReference.nameKey($0.fields.scientificName) }).filter { $0.value.count > 1 }.keys)
            numbered = try Self.numbered(db); nonBirds = try Self.nonBirds(db)
        }
        static func numbered(_ db: SQLiteConnection) throws -> Set<LifeDexOwnerTaxon> {
            try Set(db.query("SELECT person_id,taxon_id FROM lifedex_entries").map { try LifeDexOwnerTaxon(personID: $0.uuid("person_id"), taxonID: $0.uuid("taxon_id")) })
        }
        static func nonBirds(_ db: SQLiteConnection) throws -> Set<UUID> { try Set(db.query("SELECT photo_id FROM photo_non_birds").map { try $0.uuid("photo_id") }) }
        private static func decode(_ value: String?) throws -> TaxonomyMappingVerification? {
            try value.map { try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data($0.utf8)) }
        }

        func mappings(_ identity: LifeDexSourceIdentity) -> [(id: UUID, fields: TaxonMappingFields)] { mappingsByIdentity[identity] ?? [] }
        func verification(_ id: UUID) throws -> TaxonomyMappingVerification? {
            if let cached = verificationCache[id] { return cached }
            let value = try Self.decode(verificationValues[Self.mappingPrefix + id.uuidString]); verificationCache[id] = .some(value)
            return value
        }
        func taxonProblem(_ id: UUID?) -> String? {
            guard let id else { return "taxon_unavailable" }
            if let known = knownProblems[id] { return known }
            let result = computeTaxonProblem(id); knownProblems[id] = .some(result); return result
        }
        private func computeTaxonProblem(_ id: UUID) -> String? {
            guard let taxon = taxa[id], taxon.metadata.deletedAt == nil else { return "taxon_unavailable" }
            if LifeDexEvidenceQuery.isTestLabel(taxon.fields.classificationSource) { return "test_taxon" }
            if taxon.fields.rank != .species || taxon.fields.status != .accepted { return "not_accepted_species" }
            if ambiguousNames.contains(EBirdTaxonomyReference.nameKey(taxon.fields.scientificName)) { return "taxon_identity_conflict" }
            if conflictingConceptTaxa.contains(id) { return "taxon_identity_conflict" }
            if blockedConcepts.contains(id) { return "concept_change" }
            return nil
        }
        func validDay(_ value: String) -> String? {
            if let valid = validDays[value] { return valid ? value : nil }
            let result = LifeDexEvidenceQuery.validDay(value); validDays[value] = result != nil; return result
        }
    }

    private static func read(_ scope: Scope, context: Context, personIDs: Set<UUID>, database db: SQLiteConnection) throws -> (findings: [LifeDexRecord: LifeDexFinding], photos: [UUID: Photo]) {
        func list(_ ids: Set<UUID>) throws -> SQLiteValue { .text(String(decoding: try JSONEncoder().encode(ids.map(\.uuidString).sorted()), as: UTF8.self)) }
        func rows(_ sql: String, species: String, observations: String? = nil, photos: String? = nil, suffix: String = "") throws -> [SQLiteRow] {
            switch scope {
            case .everything: return try db.query(sql + suffix)
            case .species(let ids): return try db.query(sql + species.replacingOccurrences(of: "SPECIES", with: "taxon_id IN (SELECT value FROM json_each(?1))") + suffix, [try list(ids)])
            case .records(let seen, let taken, _):
                let theirs = observations ?? photos ?? ""
                return try db.query(sql + theirs.replacingOccurrences(of: "THESE", with: "IN (SELECT value FROM json_each(?1))") + suffix, [try list(observations == nil ? taken : seen)])
            }
        }
        let people = context.people
        let photos = try Dictionary(uniqueKeysWithValues: rows("SELECT * FROM photos WHERE deleted_at IS NULL", species: " AND id IN (SELECT photo_id FROM photo_taxa WHERE deleted_at IS NULL AND SPECIES)", photos: " AND id THESE").map {
            let photo = try ArchiveRepository.decode(PhotoFields.self, $0); return (photo.id, photo)
        })
        let observations = try rows("SELECT * FROM observations WHERE deleted_at IS NULL", species: " AND SPECIES", observations: " AND id THESE", suffix: " ORDER BY id")
            .map { (id: try $0.uuid("id"), fields: try ObservationFields(row: $0)) }
        let observerLinks = try rows("SELECT * FROM observation_observers WHERE deleted_at IS NULL", species: " AND observation_id IN (SELECT id FROM observations WHERE deleted_at IS NULL AND SPECIES)", observations: " AND observation_id THESE")
            .map { (id: try $0.uuid("id"), fields: try ObserverFields(row: $0)) }
        let observers = Dictionary(grouping: observerLinks, by: { $0.fields.observationID })
        // A work marked as not a bird is never evidence, whatever species is still on it.
        let photoLinks = try rows("SELECT * FROM photo_taxa WHERE deleted_at IS NULL AND photo_id NOT IN (SELECT photo_id FROM photo_non_birds)", species: " AND SPECIES", photos: " AND photo_id THESE")
            .map { (id: try $0.uuid("id"), fields: try PhotoTaxonFields(row: $0)) }
        let linksByPhoto = Dictionary(grouping: photoLinks, by: { $0.fields.photoID })
        let observationFingerprints = try sourceFingerprints(.observation, ids: observations.map(\.id), database: db)
        let photoFingerprints = try sourceFingerprints(.photo, ids: Array(photos.keys), database: db)
        let checklists = try Dictionary(uniqueKeysWithValues: rows("SELECT id,observed_on,deleted_at FROM checklists", species: " WHERE id IN (SELECT checklist_id FROM observations WHERE deleted_at IS NULL AND SPECIES)",
                                                                  observations: " WHERE id IN (SELECT checklist_id FROM observations WHERE id THESE)").map { (try $0.uuid("id"), $0) })
        var assessments: [LifeDexRecord: LifeDexEvidenceAssessment] = [:]
        for row in try rows("SELECT * FROM lifedex_evidence_assessments WHERE kind='observation'", species: " AND record_id IN (SELECT id FROM observations WHERE deleted_at IS NULL AND SPECIES)", observations: " AND record_id THESE")
            + rows("SELECT * FROM lifedex_evidence_assessments WHERE kind='photo'", species: " AND record_id IN (SELECT photo_id FROM photo_taxa WHERE deleted_at IS NULL AND SPECIES)", photos: " AND record_id THESE") {
            let assessment = try assessment(row); assessments[LifeDexRecord(kind: assessment.kind, id: assessment.recordID)] = assessment
        }

        var findings: [LifeDexRecord: LifeDexFinding] = [:]
        var record = LifeDexRecord(kind: .observation, id: UUID()), finding = LifeDexFinding()
        func begin(_ kind: LifeDexEvidenceKind, _ id: UUID) { record = LifeDexRecord(kind: kind, id: id); finding = LifeDexFinding() }
        func end() { if !finding.isEmpty { findings[record] = finding } }
        func canConfirm(day: String, _ fingerprint: String) {
            guard !finding.isReviewable else { return }
            finding.isReviewable = true
            let assessment = assessments[record]
            if assessment?.disposition != .verified || assessment?.sourceFingerprint != fingerprint { finding.waitsSince = day }
        }
        func issue(_ reason: String, owner: UUID?, taxon: UUID?) {
            finding.issues.append(LifeDexReviewItem(personID: owner, taxonID: taxon, evidenceKind: record.kind, recordID: record.id, reason: reason))
        }
        func assessmentProblem(_ fingerprint: String) -> String? {
            guard let assessment = assessments[record] else { return "provenance_unreviewed" }
            switch assessment.disposition {
            case .excludedTest: return "excluded_test"
            case .needsReview: return "provenance_review_required"
            case .verified: return assessment.sourceFingerprint == fingerprint ? nil : "evidence_changed_since_review"
            }
        }
        /// A numbered species whose classification eBird has changed keeps its records and photos while that waits for an
        /// answer; only a new number is held back (`canAllocateNumber`).
        func staysMeanwhile(_ problem: String, _ owner: UUID, _ taxon: UUID, _ fingerprint: String) -> Bool {
            let key = LifeDexOwnerTaxon(personID: owner, taxonID: taxon)
            guard problem == "concept_change", context.numbered.contains(key), !["excluded_test", "provenance_review_required"].contains(assessmentProblem(fingerprint)) else { return false }
            finding.reasons.append((key, problem)); return true
        }
        func add(owner: UUID, taxon: UUID, fingerprint: String, date: String?, time: String?, conflict: Bool) {
            let key = LifeDexOwnerTaxon(personID: owner, taxonID: taxon)
            finding.evidence.append((key, LifeDexEvidence(kind: record.kind, recordID: record.id, localDate: date, sourceFingerprint: fingerprint)))
            if let date, let time, time.count >= 5 { finding.clocks.append((key, date, String(time.prefix(5)))) }
            if date == nil {
                let reason = conflict ? "date_conflict" : "missing_date"
                finding.reasons.append((key, reason))
                issue(reason, owner: owner, taxon: taxon)
            }
        }
        for observation in observations {
            try Task.checkCancellation()
            begin(.observation, observation.id); defer { end() }
            let f = observation.fields
            if case .exact(let count) = f.count, count == 0 { continue }
            let owners = Set((observers[observation.id] ?? []).map { $0.fields.personID })
            if owners.isEmpty {
                issue("unknown_owner", owner: nil, taxon: f.taxonID); continue
            }
            let selectedOwners = owners.intersection(personIDs)
            if selectedOwners.isEmpty { continue }
            guard let fingerprint = observationFingerprints[observation.id] else { throw LifeDexError.missingEvidence }
            var problem: String?
            if f.identificationStatus != .confirmed { problem = "identification_unconfirmed" }
            else { problem = context.taxonProblem(f.taxonID) }
            if problem == nil, f.source != .manual {
                let raw = (try? JSONDecoder().decode([String: String].self, from: Data(f.rawPayload.utf8))) ?? [:]
                if let id = f.taxonID, let place = raw.first(where: { CSVReader.normalizeHeader($0.key) == "taxonomicorder" }).flatMap({ Double($0.value) }) { finding.eBirdOrder = (id, place) }
                let versions = Set(raw.filter { CSVReader.normalizeHeader($0.key) == "taxonomyversion" }.values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                let version = versions.first ?? ""
                let matching = context.mappings(LifeDexSourceIdentity(source: f.source, version: version,
                    externalID: f.originalTaxonID, name: f.originalScientificName ?? ""))
                if versions.count > 1 || matching.contains(where: {
                    $0.fields.status == .rejected || ($0.fields.status == .confirmed && $0.fields.taxonID != f.taxonID) ||
                    EBirdTaxonomyReference.nameKey($0.fields.originalScientificName) != EBirdTaxonomyReference.nameKey(f.originalScientificName ?? "")
                }) || matching.count > 1 {
                    problem = "source_identity_conflict"
                }
                for mapping in matching where problem == nil && f.source == .ebird {
                    if let verification = try context.verification(mapping.id) {
                        let source = CSVObservationRow(id: 0, line: 0, raw: raw, observation: f, taxonomyVersion: version)
                        if !verification.accepts(source) { problem = "source_identity_conflict" }
                    }
                }
            }
            let identityIsValid = problem == nil
            if problem == nil { problem = assessmentProblem(fingerprint) }
            var date = context.validDay(f.observedOn), conflict = false
            if let checklistID = f.checklistID {
                if let row = checklists[checklistID] {
                    conflict = try row.optionalString("deleted_at") != nil || row.string("observed_on") != f.observedOn
                } else { conflict = true }
            }
            if conflict { date = nil }
            if identityIsValid && !conflict { canConfirm(day: f.observedOn, fingerprint) }
            for owner in selectedOwners {
                if let problem {
                    issue(problem, owner: owner, taxon: f.taxonID)
                    if identityIsValid && date == nil { issue(conflict ? "date_conflict" : "missing_date", owner: owner, taxon: f.taxonID) }
                    if let taxonID = f.taxonID, staysMeanwhile(problem, owner, taxonID, fingerprint) {
                        add(owner: owner, taxon: taxonID, fingerprint: fingerprint, date: date, time: f.observedTime, conflict: conflict)
                    }
                }
                else if let taxonID = f.taxonID { add(owner: owner, taxon: taxonID, fingerprint: fingerprint, date: date, time: f.observedTime, conflict: conflict) }
            }
        }
        for photo in photos.values where photo.fields.mediaRole == .personal {
            try Task.checkCancellation()
            begin(.photo, photo.id); defer { end() }
            let f = photo.fields
            guard let owner = f.photographerPersonID, let person = people[owner] else {
                issue("unknown_owner", owner: nil, taxon: nil); continue
            }
            if isTestLabel(person.displayName) {
                issue("test_owner", owner: nil, taxon: nil); continue
            }
            guard personIDs.contains(owner) else { continue }
            let confirmedLinks = (linksByPhoto[photo.id] ?? []).filter { $0.fields.status == .confirmed }
            guard f.identificationStatus == .confirmed && !confirmedLinks.isEmpty else {
                issue("identification_unconfirmed", owner: owner, taxon: nil); continue
            }
            guard let fingerprint = photoFingerprints[photo.id] else { throw LifeDexError.missingEvidence }
            let capture = f.correctedCaptureLocal ?? f.captureLocal
            var date = capture.flatMap(timestampDay), conflict = false
            if f.correctedCaptureLocal == nil, let original = f.originalEXIFDateTime, original.count >= 10,
               let originalDay = validDay(String(original.prefix(10)).replacingOccurrences(of: ":", with: "-")),
               let date, date != originalDay { conflict = true }
            if conflict { date = nil }
            for link in confirmedLinks {
                let identityProblem = f.fileState != .ready ? "photo_unavailable" : context.taxonProblem(link.fields.taxonID)
                if identityProblem == nil && !conflict { canConfirm(day: "", fingerprint) }
                let problem = identityProblem ?? assessmentProblem(fingerprint)
                if identityProblem == nil && problem != nil && date == nil { issue(conflict ? "date_conflict" : "missing_date", owner: owner, taxon: link.fields.taxonID) }
                if let problem {
                    issue(problem, owner: owner, taxon: link.fields.taxonID)
                    guard staysMeanwhile(problem, owner, link.fields.taxonID, fingerprint) else { continue }
                }
                add(owner: owner, taxon: link.fields.taxonID, fingerprint: fingerprint, date: date, time: capture.map { String($0.dropFirst(11)) }, conflict: conflict)
                finding.covers.append((LifeDexOwnerTaxon(personID: owner, taxonID: link.fields.taxonID), photo, link.fields.isRepresentative))
            }
        }
        try readOriginals(scope, context: context, personIDs: personIDs, into: &findings, database: db)
        return (findings, photos)
    }

    /// The first original of each species each member has named in the identification desk. A name above species level, or one whose
    /// classification is in question, is left out without asking: the desk asked already.
    private static func readOriginals(_ scope: Scope, context: Context, personIDs: Set<UUID>, into findings: inout [LifeDexRecord: LifeDexFinding], database db: SQLiteConnection) throws {
        let only: Set<UUID>?
        switch scope { case .everything: only = nil; case .species(let ids): only = ids; case .records(_, _, let ids): only = ids }
        if let only, only.isEmpty { return }
        let list = try only.map { SQLiteValue.text(String(decoding: try JSONEncoder().encode($0.map(\.uuidString).sorted()), as: UTF8.self)) }
        let rows = try db.query("""
            SELECT o.person_id,i.taxon_id,min(o.captured_local || ' ' || o.id) AS first FROM original_identifications i JOIN originals o ON o.id=i.original_id
            WHERE i.deleted_at IS NULL AND i.kind='species' AND o.deleted_at IS NULL\(list == nil ? "" : " AND i.taxon_id IN (SELECT value FROM json_each(?))")
            GROUP BY o.person_id,i.taxon_id
            """, list.map { [$0] } ?? [])
        for row in rows {
            let owner = try row.uuid("person_id"), taxon = try row.uuid("taxon_id")
            guard personIDs.contains(owner), let person = context.people[owner], !isTestLabel(person.displayName) else { continue }
            let key = LifeDexOwnerTaxon(personID: owner, taxonID: taxon), problem = context.taxonProblem(taxon)
            guard problem == nil || problem == "concept_change" && context.numbered.contains(key) else { continue }
            let first = try row.string("first").split(separator: " ", maxSplits: 1).map(String.init)
            guard first.count == 2, let id = UUID(uuidString: first[1]), let day = timestampDay(first[0]) else { continue }
            let record = LifeDexRecord(kind: .original, id: taxon), fingerprint = ImportCanonical.hash(Data("original|\(first[1])|\(first[0])|\(taxon.uuidString)".utf8))
            findings[record, default: LifeDexFinding()].evidence.append((key, LifeDexEvidence(kind: .original, recordID: id, localDate: day, sourceFingerprint: fingerprint)))
            findings[record]?.clocks.append((key, day, String(first[0].dropFirst(11).prefix(5))))
        }
    }

    /// See `PersonalLifeDexEntry.equalPhotos`.
    func equalPhotos(personID: UUID, taxonID: UUID) -> [Photo] {
        let key = LifeDexOwnerTaxon(personID: personID, taxonID: taxonID)
        guard let top = states[key]?.representativePhotoID.flatMap({ photos[$0] }) else { return [] }
        var equal: [Photo] = []
        for record in behind[key] ?? [] {
            for one in findings[record]?.covers ?? [] where one.species == key {
                if one.isRepresentative { return [] }
                if one.photo.fields.isFeatured == top.fields.isFeatured, (one.photo.fields.rating ?? 0) == (top.fields.rating ?? 0) { equal.append(one.photo) }
            }
        }
        return equal.count > 1 ? equal : []
    }
    func state(personID: UUID, taxonID: UUID) -> LifeDexState {
        states[LifeDexOwnerTaxon(personID: personID, taxonID: taxonID)] ?? LifeDexState(observed: false, photographed: false, discovery: nil, evidence: [], representativePhotoID: nil,
            reviewReasons: Array(Set(["no_current_verified_evidence"] + reviews.filter { $0.personID == personID && $0.taxonID == taxonID }.map(\.reason))).sorted())
    }

    /// Why this species has no dated record that counts, if it has none; `reviews` are its own records' and photos' problems.
    func question(_ key: LifeDexOwnerTaxon, reviews: [LifeDexReviewItem], numbered: Bool) -> (LifeDexQuestion.Kind, UUID?)? {
        guard taxonProblems[key.taxonID] != "test_taxon" else { return nil }
        // Asked although the records still count: the species itself is in question.
        if reviews.contains(where: { $0.reason == "concept_change" }) { return (.taxonomyChanged, nil) }
        guard states[key]?.discovery == nil else { return nil }
        func photo(_ reason: String) -> UUID? { reviews.first { $0.reason == reason && $0.evidenceKind == .photo }?.recordID }
        let reasons = Set(reviews.map(\.reason))
        // A name above species level (鸭 sp.) is no species to ask about, unless it was one when it got its number.
        if !reasons.isDisjoint(with: ["not_accepted_species", "taxon_unavailable"]) { return numbered ? (.taxonomyChanged, nil) : nil }
        if !reasons.isDisjoint(with: ["taxon_identity_conflict", "source_identity_conflict", "identification_unconfirmed"]) { return (.nameMismatch, nil) }
        if let id = photo("photo_unavailable") { return (.photoMissing, id) }
        if let id = photo("date_conflict") { return (.captureDateConflict, id) }
        if let id = photo("missing_date") { return (.captureTimeMissing, id) }
        return nil
    }

    static func validDay(_ value: String) -> String? { (try? DataValidation.date(value)) == nil ? nil : value }
    static func timestampDay(_ value: String) -> String? { (try? DataValidation.localTimestamp(value)) == nil ? nil : String(value.prefix(10)) }

    static func assessment(_ row: SQLiteRow) throws -> LifeDexEvidenceAssessment {
        try LifeDexEvidenceAssessment(kind: row.enumValue("kind", as: LifeDexEvidenceKind.self), recordID: row.uuid("record_id"), disposition: row.enumValue("disposition", as: LifeDexEvidenceDisposition.self), sourceFingerprint: row.string("source_fingerprint"), reason: row.string("reason"), assessedAt: row.string("assessed_at"), revision: row.integer("revision"))
    }

    static func conceptChanges(_ db: SQLiteConnection) throws -> [LifeDexConceptChange] {
        try db.query("SELECT payload_json FROM lifedex_events WHERE kind IN ('split','merge') ORDER BY recorded_at,id").map {
            try JSONDecoder().decode(LifeDexConceptChange.self, from: Data($0.string("payload_json").utf8))
        }
    }

    static func sourceFingerprint(_ kind: LifeDexEvidenceKind, id: UUID, database db: SQLiteConnection) throws -> String {
        guard let value = try sourceFingerprints(kind, ids: [id], database: db)[id] else { throw LifeDexError.missingEvidence }
        return value
    }

    /// Same canonical JSON and relationship ordering as single-record review; bounded, read-only batches.
    static func sourceFingerprints(_ kind: LifeDexEvidenceKind, ids: [UUID], database db: SQLiteConnection) throws -> [UUID: String] {
        var result: [UUID: String] = [:]
        // An original's is made where it is read (`readOriginals`): it is never assessed.
        guard kind != .original else { return result }
        let orderedIDs = Array(Set(ids)).sorted { $0.uuidString < $1.uuidString }, encoder = JSONEncoder()
        for start in stride(from: 0, to: orderedIDs.count, by: 400) {
            try Task.checkCancellation()
            let batch = Array(orderedIDs[start..<min(start + 400, orderedIDs.count)])
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let values = batch.map { SQLiteValue.text($0.uuidString) }
            let sql: String, links: String
            switch kind {
            case .observation:
                sql = "SELECT id AS record_id,json_object('id',id,'source',source,'account',source_account_id,'record',source_record_id,'item',source_item_key,'checklist',checklist_id,'taxon',taxon_id,'status',identification_status,'name',original_scientific_name,'external',original_taxon_id,'date',observed_on,'time',observed_time,'count_kind',count_kind,'count',count_value,'raw',raw_payload,'deleted',deleted_at) AS payload FROM observations WHERE id IN (\(placeholders))"
                links = "SELECT observation_id AS record_id,json_object('person',person_id,'deleted',deleted_at) AS payload FROM observation_observers WHERE observation_id IN (\(placeholders)) ORDER BY observation_id,person_id"
            case .original: continue
            case .photo:
                sql = "SELECT id AS record_id,json_object('id',id,'hash',sha256,'role',media_role,'state',file_state,'owner',photographer_person_id,'status',identification_status,'capture',capture_local,'corrected',corrected_capture_local,'exif_date',original_exif_datetime,'deleted',deleted_at) AS payload FROM photos WHERE id IN (\(placeholders))"
                links = "SELECT photo_id AS record_id,json_object('taxon',taxon_id,'status',status,'deleted',deleted_at) AS payload FROM photo_taxa WHERE photo_id IN (\(placeholders)) ORDER BY photo_id,taxon_id"
            }
            let rows = try db.query(sql, values)
            let relations = try Dictionary(grouping: db.query(links, values), by: { try $0.uuid("record_id") })
            var checklistPayloads: [UUID: [String]] = [:]
            if kind == .observation {
                let checks = try db.query("SELECT o.id AS record_id,json_object('id',c.id,'date',c.observed_on,'deleted',c.deleted_at) AS payload FROM observations o JOIN checklists c ON c.id=o.checklist_id WHERE o.id IN (\(placeholders))", values)
                for row in checks { checklistPayloads[try row.uuid("record_id"), default: []].append(try row.string("payload")) }
            }
            for row in rows {
                let id = try row.uuid("record_id")
                let parts = [try row.string("payload")] + (try (relations[id] ?? []).map { try $0.string("payload") }) + (checklistPayloads[id] ?? [])
                result[id] = ImportCanonical.hash(try encoder.encode(parts))
            }
        }
        return result
    }

    static func fingerprint(_ db: SQLiteConnection) throws -> String {
        let tables = ["persons", "taxa", "taxon_source_mappings", "observations", "observation_observers", "checklists", "photos", "photo_taxa", "library_metadata", "lifedex_profiles", "lifedex_entries", "lifedex_evidence_assessments", "lifedex_events", "originals", "original_identifications", "taxonomy_reviews"]
        var values: [String: [[String: String]]] = [:]
        for table in tables {
            values[table] = try db.query("SELECT * FROM " + table + " ORDER BY rowid").map { row in
                row.values.mapValues { value in
                    switch value { case .null: "null"; case .integer(let n): "integer:" + String(n); case .real(let n): "real:" + String(n); case .text(let s): "text:" + s }
                }
            }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return ImportCanonical.hash(try encoder.encode(values))
    }
}
