import Foundation

struct TaxonomyAppliedEvent: Codable {
    let preview: TaxonomySyncPreview
    let receipt: TaxonomySyncReceipt
    let actualTaxonIDs: [UUID: UUID]
}

extension LibraryStore {
    public func taxonomySyncSettings() throws -> TaxonomySyncSettings {
        guard let row = try connection().query("SELECT value FROM library_metadata WHERE key='taxonomy.sync.settings'").first else { return TaxonomySyncSettings() }
        return try JSONDecoder().decode(TaxonomySyncSettings.self, from: Data(row.string("value").utf8))
    }

    public func setTaxonomySyncSettings(_ settings: TaxonomySyncSettings) throws {
        try taxonomyMetadata("taxonomy.sync.settings", value: ImportCanonical.json(settings), database: connection())
    }

    public func taxonomySourceStatus() throws -> [TaxonomySourceStatus] {
        let db = try connection()
        return try TaxonomyProvider.allCases.map { provider in
            let docs = try db.query("SELECT DISTINCT taxonomy_version FROM taxonomy_documents WHERE provider=? ORDER BY taxonomy_version", [.text(provider.rawValue)])
            // Each fetch keeps its own snapshot (the history is never rewritten), so the species are the distinct identities,
            // not the snapshots: counting rows grew with every check (281, then 449, for 165 species).
            let counts = try db.query("SELECT COUNT(DISTINCT external_id) n,MAX(fetched_at) last FROM taxonomy_documents WHERE provider=?", [.text(provider.rawValue)])[0]
            return try TaxonomySourceStatus(provider: provider, versions: docs.map { try $0.string("taxonomy_version") },
                lastFetchedAt: db.query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.lastFetched." + provider.rawValue)]).first?.string("value") ?? counts.optionalString("last"), cachedRecords: Int(counts.integer("n")),
                bindings: Int(db.query("SELECT COUNT(*) n FROM taxonomy_bindings WHERE provider=?", [.text(provider.rawValue)])[0].integer("n")),
                pendingReviews: Int(db.query("SELECT COUNT(DISTINCT coalesce(r.taxon_id,r.external_id)||r.kind) n FROM taxonomy_reviews r WHERE r.provider=? AND " + Self.reviewStillApplies, [.text(provider.rawValue)])[0].integer("n")))
        }
    }

    /// Discovered taxa and unresolved imported identities only; never enumerates a global catalog.
    public func taxonomySyncTargets() throws -> [TaxonomySyncTarget] {
        let db = try connection()
        let discoveries = try Set(db.query("SELECT taxon_id FROM lifedex_entries UNION SELECT taxon_id FROM observations WHERE deleted_at IS NULL AND taxon_id IS NOT NULL UNION SELECT taxon_id FROM photo_taxa WHERE deleted_at IS NULL AND status='confirmed'").map { try $0.uuid("taxon_id") })
        let mappings = try db.query("SELECT * FROM taxon_source_mappings WHERE deleted_at IS NULL AND status='confirmed'").map { try ArchiveRepository.decode(TaxonMappingFields.self, $0) }
        let references = try localEBirdReferences()
        let latestReference = references.sorted { $0.manifest.version.compare($1.manifest.version, options: .numeric) == .orderedAscending }.last
        var targets: [String: TaxonomySyncTarget] = [:]
        for id in discoveries.sorted(by: { $0.uuidString < $1.uuidString }) {
            let taxon = try ArchiveRepository.record(TaxonFields.self, id: id, in: db)
            guard taxon.metadata.deletedAt == nil, !LifeDexEvidenceQuery.isTestLabel(taxon.fields.classificationSource), taxon.fields.rank == .species else { continue }
            var found = false
            for mapping in mappings where mapping.fields.taxonID == id && mapping.fields.source != .manual {
                let f = mapping.fields
                if f.source == .ebird, let row = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.mapping.v1." + mapping.id.uuidString)]).first {
                    let verified = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("value").utf8))
                    let newer = latestReference?.byCode[verified.taxon.code]
                    var lineage = taxon.fields.lineage; lineage.className = "Aves"; lineage.orderName = verified.taxon.order
                    lineage.family = verified.taxon.family.components(separatedBy: " (")[0]
                    if let newer { lineage.orderName = newer.order; lineage.family = newer.family.components(separatedBy: " (")[0] }
                    let target = TaxonomySyncTarget(provider: .ebird, externalID: verified.taxon.code, version: latestReference?.manifest.version ?? verified.reference.version,
                        conceptID: newer?.conceptID ?? verified.taxon.conceptID, scientificName: newer?.scientificName ?? verified.taxon.scientificName, lineage: lineage, taxonID: id)
                    targets[target.id] = target; found = true
                } else if f.source == .inaturalist, let external = f.sourceTaxonID {
                    let target = TaxonomySyncTarget(provider: .inaturalist, externalID: external, version: "unversioned-api-v1", scientificName: f.originalScientificName, lineage: taxon.fields.lineage, taxonID: id)
                    targets[target.id] = target; found = true
                }
            }
            for row in try db.query("SELECT * FROM taxonomy_bindings WHERE taxon_id=? ORDER BY created_at DESC", [.text(id.uuidString)]) {
                let provider = try row.enumValue("provider", as: TaxonomyProvider.self)
                guard !provider.isAuxiliary else { continue }
                let target = try TaxonomySyncTarget(provider: provider, externalID: row.string("external_id"), version: row.string("taxonomy_version"), conceptID: row.optionalString("concept_id"), scientificName: taxon.fields.scientificName, lineage: taxon.fields.lineage, taxonID: id)
                let alreadyHasProvider = targets.values.contains { $0.taxonID == id && $0.provider == provider }
                if !alreadyHasProvider { targets[target.id] = target }; found = true
            }
            if !found {
                let target = TaxonomySyncTarget(provider: .inaturalist, externalID: nil, version: "unversioned-api-v1", scientificName: taxon.fields.scientificName, lineage: taxon.fields.lineage, taxonID: id)
                targets[target.id] = target
            }
        }
        for row in try db.query("SELECT * FROM observations WHERE source IN ('ebird','inaturalist') AND deleted_at IS NULL AND identification_status!='confirmed' ORDER BY id") {
            let observation = try ArchiveRepository.decode(ObservationFields.self, row), f = observation.fields
            guard let name = f.originalScientificName, !name.isEmpty else { continue }
            if f.source == .inaturalist, let external = f.originalTaxonID {
                let target = TaxonomySyncTarget(provider: .inaturalist, externalID: external, version: "unversioned-api-v1", scientificName: name, lineage: TaxonomicLineage(), taxonID: nil)
                if targets[target.id] == nil { targets[target.id] = target }
            } else if f.source == .ebird {
                for reference in references {
                    let match = reference.match(observation)
                    guard match.decision == .automatic, let candidate = match.candidates.first else { continue }
                    var lineage = TaxonomicLineage(); lineage.kingdom = "Animalia"; lineage.phylum = "Chordata"; lineage.className = "Aves"
                    lineage.orderName = candidate.order; lineage.family = candidate.family.components(separatedBy: " (")[0]
                    let target = TaxonomySyncTarget(provider: .ebird, externalID: candidate.code, version: reference.manifest.version, conceptID: candidate.conceptID, scientificName: candidate.scientificName, lineage: lineage, taxonID: nil)
                    if targets[target.id] == nil { targets[target.id] = target }
                }
            }
        }
        return targets.values.sorted { $0.id < $1.id }
    }

    public func cachedTaxonomyRecord(for target: TaxonomySyncTarget, allowExpired: Bool = false) throws -> TaxonomyRemoteRecord? {
        let db = try connection()
        let rows: [SQLiteRow]
        if let external = target.externalID {
            rows = try db.query("SELECT record_json FROM taxonomy_documents WHERE provider=? AND external_id=? AND taxonomy_version=? ORDER BY fetched_at DESC LIMIT 1", [.text(target.provider.rawValue), .text(external), .text(target.version)])
        } else {
            rows = try db.query("SELECT record_json FROM taxonomy_documents WHERE provider=? AND taxonomy_version=? AND json_extract(record_json,'$.scientificName')=? ORDER BY fetched_at DESC", [.text(target.provider.rawValue), .text(target.version), .text(target.scientificName)])
            let ids = try Set(rows.map { try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data($0.string("record_json").utf8)).externalID })
            guard ids.count == 1 else { return nil }
        }
        guard let row = rows.first else { return nil }
        let record = try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data(row.string("record_json").utf8))
        let key = "taxonomy.fresh." + ImportCanonical.hash(Data((record.provider.rawValue + ":" + record.externalID + ":" + record.version).utf8))
        let expires = try connection().query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first?.string("value") ?? record.expiresAt
        guard try allowExpired || RecordTimestamp.decode(expires) > Date() else { return nil }
        return record
    }

    @discardableResult
    public func cacheTaxonomyRecord(_ record: TaxonomyRemoteRecord) throws -> String {
        try validateScientificRecord(record)
        let db = try connection(), json = try ImportCanonical.json(record)
        try db.execute("INSERT OR IGNORE INTO taxonomy_documents(id,provider,external_id,taxonomy_version,fetched_at,expires_at,source_url,license,sha256,record_json) VALUES (?,?,?,?,?,?,?,?,?,?)", [.text(record.id), .text(record.provider.rawValue), .text(record.externalID), .text(record.version), .text(record.fetchedAt), .text(record.expiresAt), .text(record.sourceURL.absoluteString), .text(record.license), .text(record.payloadSHA256), .text(json)])
        let key = "taxonomy.fresh." + ImportCanonical.hash(Data((record.provider.rawValue + ":" + record.externalID + ":" + record.version).utf8))
        let old = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first?.string("value")
        if old == nil || old! < record.expiresAt { try taxonomyMetadata(key, value: record.expiresAt, database: db) }
        let fetchedKey = "taxonomy.lastFetched." + record.provider.rawValue
        let fetched = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(fetchedKey)]).first?.string("value")
        if fetched == nil || fetched! < record.fetchedAt { try taxonomyMetadata(fetchedKey, value: record.fetchedAt, database: db) }
        return record.id
    }

    public func previewTaxonomySync(_ candidates: [TaxonomySyncCandidate], warnings: [String] = []) throws -> TaxonomySyncPreview {
        guard candidates.count <= 10_000 else { throw AtlasDataError.invalidField("taxonomyBatch") }
        let db = try connection()
        var unique: [String: TaxonomySyncCandidate] = [:]
        for candidate in candidates {
            try cacheTaxonomyRecord(candidate.record)
            let key = candidate.target.id
            if let previous = unique[key], previous.record != candidate.record { throw TaxonomySyncError.unsafeIdentity }
            unique[key] = candidate
        }
        return try db.readTransaction {
            TaxonomySyncPreview(id: UUID(), libraryID: manifest.libraryID, fingerprint: try taxonomySyncFingerprint(db), createdAt: RecordTimestamp.encode(Date()),
                rows: try taxonomyDifferences(unique.keys.sorted().map { unique[$0]! }, database: db), warnings: warnings)
        }
    }

    /// A safety snapshot of the database and revalidation precede a single atomic scientific-data transaction.
    /// No assessment, LifeDex allocation, photo association or original payload is changed here.
    public func applyTaxonomySync(_ preview: TaxonomySyncPreview) throws -> TaxonomySyncReceipt {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        if let saved = try taxonomyEvent(preview.id, database: db) {
            var receipt = saved.receipt; receipt.wasAlreadyApplied = true; return receipt
        }
        guard preview.libraryID == manifest.libraryID, preview.fingerprint == (try taxonomySyncFingerprint(db)) else { throw TaxonomySyncError.stalePreview }
        // The caller cannot forge an applicable row by editing the preview's proposed fields.
        let refreshed = try taxonomyDifferences(preview.rows.map(\.candidate), database: db)
        for (row, fresh) in zip(preview.rows, refreshed) {
            guard fresh.kind == row.kind, fresh.before == row.before, fresh.after == row.after, fresh.taxonID == row.taxonID,
                  fresh.isSafe == row.isSafe, fresh.freezesIdentity == row.freezesIdentity else { throw TaxonomySyncError.stalePreview }
        }
        let snapshot = try safetySnapshot("taxonomy-update")
        return try db.transaction {
            guard preview.fingerprint == (try taxonomySyncFingerprint(db)) else { throw TaxonomySyncError.stalePreview }
            var updated = 0, created = 0, associated = 0, names = 0, reviews = 0, ids: [UUID: UUID] = [:]
            let references = try localEBirdReferences(), waiting = try waitingScientificObservations(database: db)
            for row in preview.rows {
                let record = row.candidate.record
                if row.isSafe, let fields = row.after {
                    let taxon: Taxon
                    if let id = row.taxonID {
                        let old = try ArchiveRepository.record(TaxonFields.self, id: id, in: db)
                        taxon = old.fields == fields ? old : try updateImportedFields(fields, id: id, revision: old.metadata.revision, database: db)
                        if old.fields != fields { updated += 1 }
                    } else { taxon = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID); created += 1 }
                    ids[row.id] = taxon.id
                    try bindScientificIdentity(record, taxonID: taxon.id, database: db)
                    if let before = row.before, before.scientificName != fields.scientificName {
                        let source = "historical-scientific-name|" + preview.id.uuidString + "|" + before.classificationSource
                        _ = try ArchiveRepository.insert(TaxonNameFields(taxonID: taxon.id, name: before.scientificName, language: "und", kind: .scientific, source: source), into: db, origin: manifest.originDeviceID)
                        names += 1
                    }
                    for name in record.names {
                        let source = "taxonomy|" + record.provider.rawValue + "|" + record.externalID + "|" + record.version
                        if try db.query("SELECT id FROM taxon_names WHERE taxon_id=? AND name=? AND language=? AND kind='common' AND source=? AND deleted_at IS NULL", [.text(taxon.id.uuidString), .text(name.name), .text(name.language), .text(source)]).isEmpty {
                            let saved = try ArchiveRepository.insert(TaxonNameFields(taxonID: taxon.id, name: name.name, language: name.language, kind: .common, source: source), into: db, origin: manifest.originDeviceID)
                            try taxonomyMetadata("taxonomy.name.source." + saved.id.uuidString, value: record.id, database: db)
                            names += 1
                        }
                    }
                    for language in ["zh-Hans", "ja", "en"] {
                        let before = row.before.map { taxonomyName($0, language: language) } ?? nil
                        if taxonomyName(fields, language: language) != before, let value = taxonomyName(fields, language: language) {
                            try taxonomyMetadata("taxonomy.managedName." + taxon.id.uuidString + "." + language, value: value, database: db)
                        }
                    }
                    associated += try associateScientificObservations(row.candidate, taxonID: taxon.id, waiting: waiting, references: references, database: db)
                } else if ![.auxiliary, .unchanged].contains(row.kind) {
                    let key = (row.taxonID?.uuidString ?? "unbound") + ":" + record.id + ":" + row.kind.rawValue
                    try db.execute("INSERT OR IGNORE INTO taxonomy_reviews(id,taxon_id,provider,external_id,kind,reason,document_id,blocks_identity,created_at) VALUES (?,?,?,?,?,?,?,?,?)", [.text(key), .optional(row.taxonID), .text(record.provider.rawValue), .text(record.externalID), .text(row.kind.rawValue), .text(row.reason), .text(record.id), .boolean(row.freezesIdentity), .text(RecordTimestamp.encode(Date()))])
                    reviews += db.changedRowCount
                }
            }
            // A split this sync holds back may already be decided by the records' own source.
            reviews = max(0, reviews - (try settleSplitsNamedBySource(database: db)))
            let receipt = TaxonomySyncReceipt(id: preview.id, appliedAt: RecordTimestamp.encode(Date()), appliedTaxa: updated, createdTaxa: created, associatedObservations: associated, storedNames: names, pendingReviews: reviews, backupPath: snapshot.path)
            let event = TaxonomyAppliedEvent(preview: preview, receipt: receipt, actualTaxonIDs: ids)
            try db.execute("INSERT INTO taxonomy_sync_events(id,kind,created_at,payload_json) VALUES (?,'apply',?,?)", [.text(preview.id.uuidString), .text(receipt.appliedAt), .text(try ImportCanonical.json(event))])
            return receipt
        }
    }

    public func taxonomyNameOptions(taxonID: UUID) throws -> [TaxonomyNameOption] {
        let db = try connection(), taxon = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
        return try db.query("SELECT * FROM taxon_names WHERE taxon_id=? AND kind='common' AND deleted_at IS NULL ORDER BY language,source,name", [.text(taxonID.uuidString)]).map {
            let record = try ArchiveRepository.decode(TaxonNameFields.self, $0), f = record.fields
            let documentID = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.name.source." + record.id.uuidString)]).first?.string("value")
            let document = try documentID.flatMap { try db.query("SELECT record_json FROM taxonomy_documents WHERE id=?", [.text($0)]).first?.string("record_json") }
            let source = try document.map { try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data($0.utf8)) }
            var sourceURL = source?.sourceURL
            if source?.provider == .ebird, var url = sourceURL.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }),
               let locale = ["zh-Hans": "zh_SIM", "ja": "ja", "en": "en"][f.language], url.queryItems?.contains(where: { $0.name == "locale" }) == true {
                url.queryItems = url.queryItems?.map { $0.name == "locale" ? URLQueryItem(name: "locale", value: locale) : $0 }; sourceURL = url.url
            }
            return TaxonomyNameOption(id: record.id, name: f.name, language: f.language, source: f.source, isPreferred: taxonomyName(taxon.fields, language: f.language) == f.name,
                                      sourceURL: sourceURL, license: source?.license, fetchedAt: source?.fetchedAt)
        }
    }

    public func preferTaxonomyName(id: UUID) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection(), name = try ArchiveRepository.record(TaxonNameFields.self, id: id, in: db)
        guard ["zh-Hans", "ja", "en"].contains(name.fields.language), name.metadata.deletedAt == nil, name.fields.kind == .common else { throw AtlasDataError.invalidField("nameLanguage") }
        let before = try ArchiveRepository.record(TaxonFields.self, id: name.fields.taxonID, in: db)
        let snapshot = try safetySnapshot("preferred-name")
        try db.transaction {
            let current = try ArchiveRepository.record(TaxonFields.self, id: before.id, in: db)
            guard current.metadata.revision == before.metadata.revision else { throw TaxonomySyncError.stalePreview }
            var fields = current.fields; setTaxonomyName(&fields, language: name.fields.language, value: name.fields.name)
            _ = try updateImportedFields(fields, id: current.id, revision: current.metadata.revision, database: db)
            try taxonomyMetadata("taxonomy.name.lock." + current.id.uuidString + "." + name.fields.language, value: id.uuidString, database: db)
            try db.execute("INSERT INTO taxonomy_sync_events(id,kind,created_at,payload_json) VALUES (?,'preferredName',?,?)", [.text(UUID().uuidString), .text(RecordTimestamp.encode(Date())), .text(try ImportCanonical.json(["taxonID": current.id.uuidString, "nameID": id.uuidString, "backup": snapshot.path]))])
        }
    }

    /// A person's own name for a species in a language that has no official one: kept with the source "manual", made the one
    /// in use, and locked so a later update does not replace it. A language with an official name is refused — the official
    /// name is not overridden by hand.
    public func setCustomTaxonomyName(taxonID: UUID, language: String, name: String) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        guard ["zh-Hans", "ja", "en"].contains(language) else { throw AtlasDataError.invalidField("nameLanguage") }
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 120 else { throw AtlasDataError.invalidField("name") }
        let db = try connection()
        try db.transaction {
            let current = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
            guard try db.query("SELECT 1 FROM taxon_names WHERE taxon_id=? AND language=? AND kind='common' AND source<>'manual' AND deleted_at IS NULL",
                               [.text(taxonID.uuidString), .text(language)]).isEmpty else { throw AtlasDataError.invalidField("officialNameExists") }
            let found = try db.query("SELECT id, deleted_at FROM taxon_names WHERE taxon_id=? AND name=? AND language=? AND kind='common' AND source='manual'",
                                     [.text(taxonID.uuidString), .text(value), .text(language)]).first
            let nameID: UUID
            if let found {
                nameID = try found.uuid("id")
                if try found.optionalString("deleted_at") != nil {
                    try db.execute("UPDATE taxon_names SET deleted_at=NULL, updated_at=?, revision=revision+1 WHERE id=?", [.text(RecordTimestamp.encode(Date())), .text(nameID.uuidString)])
                }
            } else {
                nameID = try ArchiveRepository.insert(TaxonNameFields(taxonID: taxonID, name: value, language: language, kind: .common, source: "manual"),
                                                      into: db, origin: manifest.originDeviceID).id
            }
            var fields = current.fields; setTaxonomyName(&fields, language: language, value: value)
            _ = try updateImportedFields(fields, id: current.id, revision: current.metadata.revision, database: db)
            try taxonomyMetadata("taxonomy.name.lock." + current.id.uuidString + "." + language, value: nameID.uuidString, database: db)
        }
    }

    /// Reviews are kept for good, but one only waits on the person while records still use its species: once the
    /// sighting is changed in eBird and imported again, its species has none left and the review is settled. A review
    /// the records' own source has decided (see `settleSplitsNamedBySource`) waits on no one either.
    static let reviewStillApplies = """
    (r.taxon_id IS NULL OR EXISTS (SELECT 1 FROM observations o WHERE o.taxon_id=r.taxon_id AND o.deleted_at IS NULL)
        OR EXISTS (SELECT 1 FROM photo_taxa p WHERE p.taxon_id=r.taxon_id AND p.deleted_at IS NULL))
        AND NOT EXISTS (SELECT 1 FROM library_metadata s WHERE s.key='taxonomy.review.settled.'||r.id)
    """

    public func taxonomyPendingReviews() throws -> [String] {
        try taxonomyPendingReviewDetails().map { [$0.scientificName, $0.kind.rawValue, $0.reason].joined(separator: " · ") }
    }

    /// The reviews still waiting, one per species and kind (the newest), each with the eBird checklists whose records
    /// use the species, so the person can open them on eBird and change the record there.
    public func taxonomyPendingReviewDetails() throws -> [TaxonomyPendingReview] {
        let db = try connection()
        let rows = try db.query("SELECT r.id,r.taxon_id,r.kind,r.reason,r.external_id,t.scientific_name,t.chinese_name FROM taxonomy_reviews r LEFT JOIN taxa t ON t.id=r.taxon_id WHERE " + Self.reviewStillApplies + " ORDER BY r.created_at DESC")
        var seen = Set<String>(), result: [TaxonomyPendingReview] = []
        for row in rows {
            let taxonID = try row.optionalString("taxon_id"), kind = try row.string("kind")
            let key = try taxonID ?? row.string("external_id")
            guard seen.insert(key + kind).inserted else { continue }
            var checklists: [TaxonomyPendingReview.Checklist] = []
            if let taxonID {
                checklists = try db.query("""
                    SELECT DISTINCT c.submission_id,c.observed_on,l.name AS place FROM observations o JOIN checklists c ON c.id=o.checklist_id
                    LEFT JOIN locations l ON l.id=c.location_id WHERE o.taxon_id=? AND o.deleted_at IS NULL AND c.deleted_at IS NULL ORDER BY c.observed_on DESC
                    """, [.text(taxonID)]).map { try TaxonomyPendingReview.Checklist(submissionID: $0.string("submission_id"), date: $0.string("observed_on"), place: $0.optionalString("place")) }
            }
            result.append(TaxonomyPendingReview(id: try row.string("id"), kind: TaxonomyDifferenceKind(rawValue: kind) ?? .unresolved, reason: try row.string("reason"),
                scientificName: try row.optionalString("scientific_name") ?? row.string("external_id"), chineseName: try row.optionalString("chinese_name"), checklists: checklists))
        }
        return result
    }

    func taxonomyMetadata(_ key: String, value: String, database db: SQLiteConnection) throws {
        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)])
    }

    func taxonomyEvent(_ id: UUID, database db: SQLiteConnection) throws -> TaxonomyAppliedEvent? {
        guard let row = try db.query("SELECT payload_json FROM taxonomy_sync_events WHERE id=? AND kind='apply'", [.text(id.uuidString)]).first else { return nil }
        return try JSONDecoder().decode(TaxonomyAppliedEvent.self, from: Data(row.string("payload_json").utf8))
    }

    func taxonomySyncFingerprint(_ db: SQLiteConnection) throws -> String {
        let state = try LifeDexEvidenceQuery.fingerprint(db)
        let names = try db.query("SELECT json_object('id',id,'name',name,'source',source,'deleted',deleted_at) value FROM taxon_names ORDER BY id").map { try $0.string("value") }
        let bindings = try db.query("SELECT document_id FROM taxonomy_bindings ORDER BY provider,external_id,taxonomy_version").map { try $0.string("document_id") }
        return ImportCanonical.hash(Data((state + names.joined() + bindings.joined()).utf8))
    }

    private func taxonomyDifferences(_ candidates: [TaxonomySyncCandidate], database db: SQLiteConnection) throws -> [TaxonomyDifference] {
        var used = Set<UUID>()
        let computed = try candidates.map { try taxonomyDifference($0, database: db) }
        let newNames = Dictionary(grouping: computed.filter { $0.kind == .newSpecies }, by: { $0.candidate.record.scientificName })
        return computed.map { row in
            if row.kind == .newSpecies, (newNames[row.candidate.record.scientificName]?.count ?? 0) > 1 {
                return TaxonomyDifference(id: row.id, candidate: row.candidate, kind: .unresolved, reason: L("同一学名有多个来源，未自动新增"), taxonID: nil, before: nil, after: nil, isSafe: false, freezesIdentity: false)
            }
            if row.isSafe, let taxonID = row.taxonID, !used.insert(taxonID).inserted {
                return TaxonomyDifference(id: row.id, candidate: row.candidate, kind: .auxiliary, reason: L("已采用其他来源，仅供参考"), taxonID: taxonID, before: row.before, after: nil, isSafe: false, freezesIdentity: false)
            }
            return row
        }
    }

    func localEBirdReferences() throws -> [EBirdTaxonomyReference] {
        if let cached = taxonomyReferenceCache { return cached }
        let directory = layout.root.appendingPathComponent("ImportLogs/TaxonomyReferences", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let values = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey]).filter { $0.lastPathComponent.hasPrefix("ebird-") }.sorted { $0.path < $1.path }.map {
            guard try $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw LibraryBackupError.unsafePath }
            return try EBirdTaxonomyReference.load(from: $0)
        }
        taxonomyReferenceCache = values
        return values
    }
}
