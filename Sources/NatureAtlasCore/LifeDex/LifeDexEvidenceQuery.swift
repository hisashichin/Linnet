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

/// Reads existing evidence only. No inferred observers, photo identifications, dates or Checklists.
struct LifeDexEvidenceQuery {
    let people: [UUID: Person]
    let taxa: [UUID: Taxon]
    let photos: [UUID: Photo]
    let states: [LifeDexOwnerTaxon: LifeDexState]
    let reviews: [LifeDexReviewItem]
    let provenanceReviewable: Set<String>
    let taxonProblems: [UUID: String]

    static func isTestLabel(_ value: String) -> Bool {
        value.range(of: "(?i)(^|[^a-z])(TEST|DEMO|FIXTURE|PREVIEW)([^a-z]|$)|测试|演示|临时展示", options: .regularExpression) != nil
    }

    init(database db: SQLiteConnection, personIDs: Set<UUID>, taxonIDs: Set<UUID>? = nil) throws {
        let scope = taxonIDs.map { _ in " AND taxon_id IN (SELECT value FROM json_each(?))" } ?? ""
        let bindings: [SQLiteValue] = try taxonIDs.map { [.text(String(decoding: try JSONEncoder().encode($0.map(\.uuidString).sorted()), as: UTF8.self))] } ?? []
        let people = try Dictionary(uniqueKeysWithValues: ConfigurationRepository.people(db).map { ($0.id, $0) })
        let taxa = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM taxa").map {
            let taxon = try ArchiveRepository.decode(TaxonFields.self, $0); return (taxon.id, taxon)
        })
        let photos = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM photos WHERE deleted_at IS NULL" + (taxonIDs == nil ? "" : " AND id IN (SELECT photo_id FROM photo_taxa WHERE deleted_at IS NULL" + scope + ")"), bindings).map {
            let photo = try ArchiveRepository.decode(PhotoFields.self, $0); return (photo.id, photo)
        })
        let observations = try db.query("SELECT * FROM observations WHERE deleted_at IS NULL" + scope + " ORDER BY id", bindings)
            .map { (id: try $0.uuid("id"), fields: try ObservationFields(row: $0)) }
        let observerLinks = try db.query("SELECT * FROM observation_observers WHERE deleted_at IS NULL" + (taxonIDs == nil ? "" : " AND observation_id IN (SELECT id FROM observations WHERE deleted_at IS NULL" + scope + ")"), bindings)
            .map { (id: try $0.uuid("id"), fields: try ObserverFields(row: $0)) }
        let observers = Dictionary(grouping: observerLinks, by: { $0.fields.observationID })
        // A work marked as not a bird is never evidence, whatever species is still on it.
        let photoLinks = try db.query("SELECT * FROM photo_taxa WHERE deleted_at IS NULL AND photo_id NOT IN (SELECT photo_id FROM photo_non_birds)" + scope, bindings)
            .map { (id: try $0.uuid("id"), fields: try PhotoTaxonFields(row: $0)) }
        let linksByPhoto = Dictionary(grouping: photoLinks, by: { $0.fields.photoID })
        let observationFingerprints = try Self.sourceFingerprints(.observation, ids: observations.map(\.id), database: db)
        let photoFingerprints = try Self.sourceFingerprints(.photo, ids: Array(photos.keys), database: db)
        let checklistRows = try db.query("SELECT id,observed_on,deleted_at FROM checklists" + (taxonIDs == nil ? "" : " WHERE id IN (SELECT checklist_id FROM observations WHERE deleted_at IS NULL" + scope + ")"), bindings)
        let checklists = try Dictionary(uniqueKeysWithValues: checklistRows.map { (try $0.uuid("id"), $0) })
        let verificationRows = try db.query("SELECT key,value FROM library_metadata WHERE key LIKE 'taxonomy.mapping.v1.%'")
        let verificationValues = try Dictionary(uniqueKeysWithValues: verificationRows.map { (try $0.string("key"), try $0.string("value")) })
        var verificationCache: [UUID: TaxonomyMappingVerification] = [:]
        func verification(_ id: UUID) throws -> TaxonomyMappingVerification? {
            if let cached = verificationCache[id] { return cached }
            let value = try verificationValues["taxonomy.mapping.v1." + id.uuidString].map { try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data($0.utf8)) }
            verificationCache[id] = value
            return value
        }
        let mappings = try db.query("SELECT * FROM taxon_source_mappings WHERE deleted_at IS NULL")
            .map { (id: try $0.uuid("id"), fields: try TaxonMappingFields(row: $0)) }
        let mappingsByIdentity = Dictionary(grouping: mappings) {
            LifeDexSourceIdentity(source: $0.fields.source, version: $0.fields.taxonomyVersion,
                                  externalID: $0.fields.sourceTaxonID, name: $0.fields.originalScientificName)
        }
        var conceptsByTaxon: [UUID: Set<String>] = [:], taxaByConcept: [String: Set<UUID>] = [:]
        for mapping in mappings where mapping.fields.status == .confirmed {
            guard let target = mapping.fields.taxonID,
                  let verification = try verification(mapping.id) else { continue }
            conceptsByTaxon[target, default: []].insert(verification.taxon.conceptID)
            taxaByConcept[verification.taxon.conceptID, default: []].insert(target)
        }
        let conflictingConceptTaxa = Set(conceptsByTaxon.filter { $0.value.count > 1 }.map(\.key))
            .union(taxaByConcept.filter { $0.value.count > 1 }.flatMap(\.value))
        let assessmentScope = taxonIDs == nil ? "" : " WHERE (kind='observation' AND record_id IN (SELECT id FROM observations WHERE deleted_at IS NULL" + scope + ")) OR (kind='photo' AND record_id IN (SELECT photo_id FROM photo_taxa WHERE deleted_at IS NULL" + scope + "))"
        let assessments = try Dictionary(uniqueKeysWithValues: db.query("SELECT * FROM lifedex_evidence_assessments" + assessmentScope, bindings + bindings).map { row in
            let assessment = try Self.assessment(row); return (assessment.kind.rawValue + assessment.recordID.uuidString, assessment)
        })
        let changes = try Self.conceptChanges(db)
        let scientificConflicts = try db.query("SELECT DISTINCT taxon_id FROM taxonomy_reviews WHERE " + LibraryStore.reviewBlocks + " AND taxon_id IS NOT NULL").map { try $0.uuid("taxon_id") }
        let blockedConcepts = Set(changes.flatMap { $0.fromTaxonIDs + $0.toTaxonIDs }).union(scientificConflicts)
        let duplicates = Dictionary(grouping: taxa.values.filter { $0.metadata.deletedAt == nil && $0.fields.status == .accepted && $0.fields.rank == .species }, by: { EBirdTaxonomyReference.nameKey($0.fields.scientificName) })
        var issues: [String: LifeDexReviewItem] = [:]
        var evidence: [LifeDexOwnerTaxon: [LifeDexEvidence]] = [:]
        var reasons: [LifeDexOwnerTaxon: Set<String>] = [:]
        var covers: [LifeDexOwnerTaxon: [(Photo, Bool)]] = [:]
        var reviewable = Set<String>()
        func issue(_ reason: String, owner: UUID?, taxon: UUID?, kind: LifeDexEvidenceKind?, id: UUID?) {
            let item = LifeDexReviewItem(personID: owner, taxonID: taxon, evidenceKind: kind, recordID: id, reason: reason)
            issues[item.id] = item
        }
        var knownProblems: [UUID: String?] = [:]
        func taxonProblem(_ id: UUID?) -> String? {
            guard let id else { return "taxon_unavailable" }
            if let known = knownProblems[id] { return known }
            let result = computeTaxonProblem(id); knownProblems[id] = .some(result); return result
        }
        func computeTaxonProblem(_ id: UUID) -> String? {
            guard let taxon = taxa[id], taxon.metadata.deletedAt == nil else { return "taxon_unavailable" }
            if Self.isTestLabel(taxon.fields.classificationSource) { return "test_taxon" }
            if taxon.fields.rank != .species || taxon.fields.status != .accepted { return "not_accepted_species" }
            if (duplicates[EBirdTaxonomyReference.nameKey(taxon.fields.scientificName)]?.count ?? 0) > 1 { return "taxon_identity_conflict" }
            if conflictingConceptTaxa.contains(id) { return "taxon_identity_conflict" }
            if blockedConcepts.contains(id) { return "concept_change" }
            return nil
        }
        func assessmentProblem(_ kind: LifeDexEvidenceKind, _ id: UUID, _ fingerprint: String) -> String? {
            guard let assessment = assessments[kind.rawValue + id.uuidString] else { return "provenance_unreviewed" }
            switch assessment.disposition {
            case .excludedTest: return "excluded_test"
            case .needsReview: return "provenance_review_required"
            case .verified: return assessment.sourceFingerprint == fingerprint ? nil : "evidence_changed_since_review"
            }
        }
        var validDays: [String: Bool] = [:]
        func validDay(_ value: String) -> String? {
            if let valid = validDays[value] { return valid ? value : nil }
            let result = Self.validDay(value); validDays[value] = result != nil; return result
        }
        func add(_ kind: LifeDexEvidenceKind, id: UUID, owner: UUID, taxon: UUID, fingerprint: String, date: String?, conflict: Bool) {
            let key = LifeDexOwnerTaxon(personID: owner, taxonID: taxon)
            evidence[key, default: []].append(LifeDexEvidence(kind: kind, recordID: id, localDate: date, sourceFingerprint: fingerprint))
            if date == nil {
                let reason = conflict ? "date_conflict" : "missing_date"
                reasons[key, default: []].insert(reason)
                issue(reason, owner: owner, taxon: taxon, kind: kind, id: id)
            }
        }
        for observation in observations {
            try Task.checkCancellation()
            let f = observation.fields
            if case .exact(let count) = f.count, count == 0 { continue }
            let owners = Set((observers[observation.id] ?? []).map { $0.fields.personID })
            if owners.isEmpty {
                issue("unknown_owner", owner: nil, taxon: f.taxonID, kind: .observation, id: observation.id); continue
            }
            let selectedOwners = owners.intersection(personIDs)
            if selectedOwners.isEmpty { continue }
            guard let fingerprint = observationFingerprints[observation.id] else { throw LifeDexError.missingEvidence }
            var problem: String?
            if f.identificationStatus != .confirmed { problem = "identification_unconfirmed" }
            else { problem = taxonProblem(f.taxonID) }
            if problem == nil, f.source != .manual {
                let raw = (try? JSONDecoder().decode([String: String].self, from: Data(f.rawPayload.utf8))) ?? [:]
                let versions = Set(raw.filter { CSVReader.normalizeHeader($0.key) == "taxonomyversion" }.values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                let version = versions.first ?? ""
                let matching = mappingsByIdentity[LifeDexSourceIdentity(source: f.source, version: version,
                    externalID: f.originalTaxonID, name: f.originalScientificName ?? "")] ?? []
                if versions.count > 1 || matching.contains(where: {
                    $0.fields.status == .rejected || ($0.fields.status == .confirmed && $0.fields.taxonID != f.taxonID) ||
                    EBirdTaxonomyReference.nameKey($0.fields.originalScientificName) != EBirdTaxonomyReference.nameKey(f.originalScientificName ?? "")
                }) || matching.count > 1 {
                    problem = "source_identity_conflict"
                }
                for mapping in matching where problem == nil && f.source == .ebird {
                    if let verification = try verification(mapping.id) {
                        let source = CSVObservationRow(id: 0, line: 0, raw: raw, observation: f, taxonomyVersion: version)
                        if !verification.accepts(source) { problem = "source_identity_conflict" }
                    }
                }
            }
            let identityIsValid = problem == nil
            if problem == nil { problem = assessmentProblem(.observation, observation.id, fingerprint) }
            var date = validDay(f.observedOn), conflict = false
            if let checklistID = f.checklistID {
                if let row = checklists[checklistID] {
                    conflict = try row.optionalString("deleted_at") != nil || row.string("observed_on") != f.observedOn
                } else { conflict = true }
            }
            if conflict { date = nil }
            if identityIsValid && !conflict { reviewable.insert("observation." + observation.id.uuidString) }
            for owner in selectedOwners {
                if let problem {
                    issue(problem, owner: owner, taxon: f.taxonID, kind: .observation, id: observation.id)
                    if identityIsValid && date == nil { issue(conflict ? "date_conflict" : "missing_date", owner: owner, taxon: f.taxonID, kind: .observation, id: observation.id) }
                }
                else if let taxonID = f.taxonID { add(.observation, id: observation.id, owner: owner, taxon: taxonID, fingerprint: fingerprint, date: date, conflict: conflict) }
            }
        }
        for photo in photos.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) where photo.fields.mediaRole == .personal {
            try Task.checkCancellation()
            let f = photo.fields
            guard let owner = f.photographerPersonID, let person = people[owner] else {
                issue("unknown_owner", owner: nil, taxon: nil, kind: .photo, id: photo.id); continue
            }
            if Self.isTestLabel(person.displayName) {
                issue("test_owner", owner: nil, taxon: nil, kind: .photo, id: photo.id); continue
            }
            guard personIDs.contains(owner) else { continue }
            let confirmedLinks = (linksByPhoto[photo.id] ?? []).filter { $0.fields.status == .confirmed }
            guard f.identificationStatus == .confirmed && !confirmedLinks.isEmpty else {
                issue("identification_unconfirmed", owner: owner, taxon: nil, kind: .photo, id: photo.id); continue
            }
            guard let fingerprint = photoFingerprints[photo.id] else { throw LifeDexError.missingEvidence }
            let capture = f.correctedCaptureLocal ?? f.captureLocal
            var date = capture.flatMap(Self.timestampDay), conflict = false
            if f.correctedCaptureLocal == nil, let original = f.originalEXIFDateTime, original.count >= 10,
               let originalDay = Self.validDay(String(original.prefix(10)).replacingOccurrences(of: ":", with: "-")),
               let date, date != originalDay { conflict = true }
            if conflict { date = nil }
            for link in confirmedLinks {
                let identityProblem = f.fileState != .ready ? "photo_unavailable" : taxonProblem(link.fields.taxonID)
                if identityProblem == nil && !conflict { reviewable.insert("photo." + photo.id.uuidString) }
                let problem = identityProblem ?? assessmentProblem(.photo, photo.id, fingerprint)
                if identityProblem == nil && problem != nil && date == nil { issue(conflict ? "date_conflict" : "missing_date", owner: owner, taxon: link.fields.taxonID, kind: .photo, id: photo.id) }
                if let problem { issue(problem, owner: owner, taxon: link.fields.taxonID, kind: .photo, id: photo.id); continue }
                let key = LifeDexOwnerTaxon(personID: owner, taxonID: link.fields.taxonID)
                add(.photo, id: photo.id, owner: owner, taxon: link.fields.taxonID, fingerprint: fingerprint, date: date, conflict: conflict)
                covers[key, default: []].append((photo, link.fields.isRepresentative))
            }
        }
        var states: [LifeDexOwnerTaxon: LifeDexState] = [:]
        for (key, items) in evidence {
            let ordered = items.sorted { ($0.localDate ?? "9999-99-99", $0.kind.rawValue, $0.recordID.uuidString) < ($1.localDate ?? "9999-99-99", $1.kind.rawValue, $1.recordID.uuidString) }
            let earliest = ordered.compactMap(\.localDate).min()
            let discovery = earliest.map { day in LifeDexDiscovery(firstKnownOn: day, evidence: ordered.filter { $0.localDate == day }, hasUndatedEvidence: ordered.contains { $0.localDate == nil }) }
            let cover = covers[key]?.sorted { a, b in
                if a.1 != b.1 { return a.1 }
                if a.0.fields.isFeatured != b.0.fields.isFeatured { return a.0.fields.isFeatured }
                if a.0.fields.rating != b.0.fields.rating { return (a.0.fields.rating ?? 0) > (b.0.fields.rating ?? 0) }
                return a.0.id.uuidString < b.0.id.uuidString
            }.first?.0.id
            states[key] = LifeDexState(observed: ordered.contains { $0.kind == .observation }, photographed: ordered.contains { $0.kind == .photo }, discovery: discovery, evidence: ordered, representativePhotoID: cover, reviewReasons: Array(reasons[key] ?? []).sorted())
        }
        self.people = people; self.taxa = taxa; self.photos = photos; self.states = states
        // The id is built from five fields; sort by the stored key instead of rebuilding it per comparison.
        self.reviews = issues.sorted { $0.key < $1.key }.map(\.value)
        self.provenanceReviewable = reviewable
        self.taxonProblems = Dictionary(uniqueKeysWithValues: taxa.keys.compactMap { id in taxonProblem(id).map { (id, $0) } })
    }

    func state(personID: UUID, taxonID: UUID) -> LifeDexState {
        states[LifeDexOwnerTaxon(personID: personID, taxonID: taxonID)] ?? LifeDexState(observed: false, photographed: false, discovery: nil, evidence: [], representativePhotoID: nil,
            reviewReasons: Array(Set(["no_current_verified_evidence"] + reviews.filter { $0.personID == personID && $0.taxonID == taxonID }.map(\.reason))).sorted())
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
        let orderedIDs = Array(Set(ids)).sorted { $0.uuidString < $1.uuidString }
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
                result[id] = ImportCanonical.hash(try JSONEncoder().encode(parts))
            }
        }
        return result
    }

    static func fingerprint(_ db: SQLiteConnection) throws -> String {
        let tables = ["persons", "taxa", "taxon_source_mappings", "observations", "observation_observers", "checklists", "photos", "photo_taxa", "library_metadata", "lifedex_profiles", "lifedex_entries", "lifedex_evidence_assessments", "lifedex_events", "taxonomy_reviews"]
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
