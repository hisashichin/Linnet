import Foundation

extension LibraryStore {
    /// Read-only preview. No schema migration, Taxon creation or observation edits occur here.
    /// `others` are further installed releases, used only to recognize rows exported before or after `reference`.
    public func previewEBirdTaxonomy(_ reference: EBirdTaxonomyReference, others: [EBirdTaxonomyReference] = []) throws -> TaxonomyMatchPlan {
        let db = try connection()
        return try db.readTransaction {
            let observations = try db.query("SELECT * FROM observations WHERE source='ebird' AND deleted_at IS NULL ORDER BY id")
                .map { try ArchiveRepository.decode(ObservationFields.self, $0) }
            let assignedTargets = Dictionary(uniqueKeysWithValues: observations.compactMap { observation in
                observation.fields.taxonID.map { (observation.id, $0) }
            })
            let localTaxa = try Dictionary(grouping: db.query("SELECT * FROM taxa WHERE deleted_at IS NULL")
                .map { try ArchiveRepository.decode(TaxonFields.self, $0) },
                by: { EBirdTaxonomyReference.nameKey($0.fields.scientificName) })
            var conceptTargets: [String: Set<UUID>] = [:], targetConcepts: [UUID: Set<String>] = [:]
            for row in try db.query("SELECT m.taxon_id,v.value FROM taxon_source_mappings m JOIN library_metadata v ON v.key='taxonomy.mapping.v1.'||m.id WHERE m.source='ebird' AND m.taxon_id IS NOT NULL") {
                let verification = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("value").utf8))
                let target = try row.uuid("taxon_id")
                conceptTargets[verification.taxon.conceptID, default: []].insert(target)
                targetConcepts[target, default: []].insert(verification.taxon.conceptID)
            }
            var rows = observations.filter { $0.fields.identificationStatus != .confirmed }.map { reference.match($0, others: others) }
            for index in rows.indices where rows[index].decision == .automatic {
                let mappings = try taxonomyMappings(rows[index], reference: reference.manifest, database: db)
                let candidate = rows[index].candidates[0]
                let local = localTaxa[EBirdTaxonomyReference.nameKey(candidate.scientificName)] ?? []
                let targets = Set(mappings.filter { $0.fields.status == .confirmed }.compactMap { $0.fields.taxonID })
                let changedConcept = try mappings.contains { mapping in
                    guard let row = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.mapping.v1." + mapping.id.uuidString)]).first else { return false }
                    let saved = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("value").utf8))
                    return saved.taxon.conceptID != candidate.conceptID
                }
                let conceptIDs = conceptTargets[candidate.conceptID] ?? []
                if let assigned = assignedTargets[rows[index].observationID], local.first?.id != assigned {
                    rows[index].decision = .reviewRequired; rows[index].reason = "existing_observation_taxon_conflict"
                } else if conceptIDs.count > 1 {
                    rows[index].decision = .ambiguous; rows[index].reason = "multiple_local_concept_targets"
                } else if let target = conceptIDs.first, local.first?.id != target {
                    rows[index].decision = .reviewRequired; rows[index].reason = "local_concept_name_change"
                } else if let localID = local.first?.id, targetConcepts[localID]?.contains(where: { $0 != candidate.conceptID }) == true {
                    rows[index].decision = .reviewRequired; rows[index].reason = "local_concept_conflict"
                } else if changedConcept {
                    rows[index].decision = .reviewRequired; rows[index].reason = "reference_concept_changed"
                } else if mappings.contains(where: { $0.fields.status == .rejected }) {
                    rows[index].decision = .reviewRequired; rows[index].reason = "human_rejected_mapping"
                } else if mappings.contains(where: { mapping in ![candidate.scientificName, rows[index].originalScientificName ?? ""].map(EBirdTaxonomyReference.nameKey).contains(EBirdTaxonomyReference.nameKey(mapping.fields.originalScientificName)) }) || targets.count > 1 {
                    rows[index].decision = .ambiguous; rows[index].reason = "mapping_conflict"
                } else if local.count > 1 {
                    rows[index].decision = .ambiguous; rows[index].reason = "multiple_local_taxa"
                } else if let target = targets.first, local.first?.id != target {
                    rows[index].decision = .reviewRequired; rows[index].reason = "existing_mapping_target_conflict"
                } else if let taxon = local.first {
                    let f = taxon.fields
                    let family = candidate.family.components(separatedBy: " (")[0]
                    let matches = f.rank == .species && f.status == .accepted &&
                        f.lineage.className == "Aves" &&
                        (f.lineage.orderName == nil || f.lineage.orderName == candidate.order) &&
                        (f.lineage.family == nil || f.lineage.family == family)
                    if matches { rows[index].existingTaxonID = taxon.id }
                    else { rows[index].decision = .reviewRequired; rows[index].reason = "local_taxon_conflict" }
                }
            }
            let report = TaxonomyMatchPlan(id: UUID(), libraryID: manifest.libraryID, algorithmVersion: "ebird-conservative-v1",
                createdAt: RecordTimestamp.encode(Date()), reference: reference.manifest,
                skippedConfirmed: observations.filter { $0.fields.identificationStatus == .confirmed }.count, rows: rows)
            if taxonomyPlans.count >= 8 { taxonomyPlans.removeAll() }
            taxonomyPlans[report.id] = PreparedTaxonomyPlan(report: report, fingerprint: try taxonomyFingerprint(db), references: [reference] + others)
            return report
        }
    }

    /// Everything the check found certain, on an explicit confirm; opening and importing invoke it for forms only
    /// (`countFormsAsSpecies`). Audit and changes share one SQLite transaction in the existing metadata namespace.
    public func applyEBirdTaxonomy(planID: UUID, formsOnly: Bool = false) throws -> TaxonomyMatchReceipt {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection(), key = "taxonomy.match.v1." + planID.uuidString
        return try db.transaction {
            if let previous = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first {
                var receipt = try JSONDecoder().decode(TaxonomyMatchReceipt.self, from: Data(previous.string("value").utf8))
                receipt.wasAlreadyApplied = true; return receipt
            }
            guard let prepared = taxonomyPlans[planID], prepared.report.libraryID == manifest.libraryID,
                  try prepared.fingerprint == taxonomyFingerprint(db) else { throw ObservationImportError.stalePreview }
            let plan = prepared.report
            var created = 0, targets: [String: UUID] = [:], applied: [TaxonomyAppliedRecord] = []
            for evidence in plan.rows where evidence.decision == .automatic && (!formsOnly || evidence.isForm) {
                let reference = evidence.candidates[0]
                let taxonID: UUID
                if let cached = targets[reference.code] { taxonID = cached }
                else if let existing = evidence.existingTaxonID { taxonID = existing }
                else {
                    var fields = TaxonFields(scientificName: reference.scientificName)
                    fields.englishName = reference.englishName; fields.status = .accepted; fields.rank = .species
                    fields.classificationSource = "eBird/Clements v" + plan.reference.version + "; sha256:" + plan.reference.sha256
                    fields.lineage.kingdom = "Animalia"; fields.lineage.phylum = "Chordata"; fields.lineage.className = "Aves"
                    fields.lineage.orderName = reference.order; fields.lineage.family = reference.family.components(separatedBy: " (")[0]
                    fields.lineage.genus = String(reference.scientificName.split(separator: " ")[0])
                    fields.lineage.speciesEpithet = String(reference.scientificName.split(separator: " ")[1])
                    taxonID = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID).id; created += 1
                }
                targets[reference.code] = taxonID
                let originals = try saveTaxonomyMapping(sourceID: evidence.originalTaxonID, version: evidence.sourceTaxonomyVersion,
                    scientificName: evidence.originalScientificName!, commonName: evidence.originalCommonName, taxonID: taxonID, database: db)
                // This is a reference identity, not a fabricated original platform ID on the observation.
                let canonical = try saveTaxonomyMapping(sourceID: reference.code, version: plan.reference.version,
                    scientificName: reference.scientificName, commonName: reference.englishName, taxonID: taxonID, database: db)
                let verification = TaxonomyMappingVerification(reference: plan.reference, taxon: reference, algorithmVersion: plan.algorithmVersion)
                var originalVerification = verification
                originalVerification.sourceOrders = EBirdTaxonomyReference.orders(of: evidence.originalScientificName!, countedAs: reference, in: prepared.references)
                if EBirdTaxonomyReference.nameKey(evidence.originalScientificName!) != EBirdTaxonomyReference.nameKey(reference.scientificName) {
                    originalVerification.sourceName = evidence.originalScientificName
                }
                for (mappings, value) in [(originals, originalVerification), (canonical, verification)] {
                    let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
                    for mapping in mappings {
                        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                            [.text("taxonomy.mapping.v1." + mapping.id.uuidString), .text(json)])
                    }
                }
                let observation = try ArchiveRepository.record(ObservationFields.self, id: evidence.observationID, in: db)
                guard observation.metadata.revision == evidence.observationRevision, observation.fields.identificationStatus != .confirmed else {
                    throw ObservationImportError.stalePreview
                }
                var fields = observation.fields; fields.taxonID = taxonID; fields.identificationStatus = .confirmed
                _ = try updateImportedFields(fields, id: observation.id, revision: evidence.observationRevision, database: db)
                applied.append(TaxonomyAppliedRecord(evidence: evidence, taxonID: taxonID))
            }
            let receipt = TaxonomyMatchReceipt(plan: plan, createdTaxa: created, applied: applied, appliedAt: RecordTimestamp.encode(Date()))
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let json = String(decoding: try encoder.encode(receipt), as: UTF8.self)
            try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?)", [.text(key), .text(json)])
            return receipt
        }
    }

    public func taxonomyMatchReceipt(planID: UUID) throws -> TaxonomyMatchReceipt? {
        guard let row = try connection().query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.match.v1." + planID.uuidString)]).first else { return nil }
        return try JSONDecoder().decode(TaxonomyMatchReceipt.self, from: Data(row.string("value").utf8))
    }

    private func taxonomyMappings(_ evidence: TaxonomyMatchEvidence, reference: TaxonomyReferenceManifest, database db: SQLiteConnection) throws -> [TaxonSourceMapping] {
        let candidate = evidence.candidates[0]
        let original: String
        var values: [SQLiteValue]
        if let id = evidence.originalTaxonID {
            original = "source_taxon_id=? AND taxonomy_version=?"; values = [.text(id), .text(evidence.sourceTaxonomyVersion)]
        } else {
            original = "source_taxon_id IS NULL AND taxonomy_version=? AND original_scientific_name=?"
            values = [.text(evidence.sourceTaxonomyVersion), .text(evidence.originalScientificName!)]
        }
        values += [.text(candidate.code), .text(reference.version)]
        return try db.query("SELECT * FROM taxon_source_mappings WHERE source='ebird' AND deleted_at IS NULL AND ((\(original)) OR (source_taxon_id=? AND taxonomy_version=?))", values)
            .map { try ArchiveRepository.decode(TaxonMappingFields.self, $0) }
    }

    func saveTaxonomyMapping(sourceID: String?, version: String, scientificName: String, commonName: String?, taxonID: UUID, database db: SQLiteConnection) throws -> [TaxonSourceMapping] {
        let condition = sourceID == nil ? "source_taxon_id IS NULL AND original_scientific_name=?" : "source_taxon_id=?"
        let values: [SQLiteValue] = [.text(sourceID ?? scientificName), .text(version)]
        let records = try db.query("SELECT * FROM taxon_source_mappings WHERE source='ebird' AND \(condition) AND taxonomy_version=? AND deleted_at IS NULL", values)
            .map { try ArchiveRepository.decode(TaxonMappingFields.self, $0) }
        if records.isEmpty {
            var fields = TaxonMappingFields(source: .ebird, originalScientificName: scientificName)
            fields.sourceTaxonID = sourceID; fields.taxonomyVersion = version; fields.originalCommonName = commonName
            fields.taxonID = taxonID; fields.status = .confirmed
            return [try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)]
        } else {
            for record in records {
                guard record.fields.status != .rejected, record.fields.taxonID == nil || record.fields.taxonID == taxonID,
                      EBirdTaxonomyReference.nameKey(record.fields.originalScientificName) == EBirdTaxonomyReference.nameKey(scientificName) else {
                    throw ObservationImportError.stalePreview
                }
                if record.fields.status == .confirmed && record.fields.taxonID == taxonID { continue }
                var fields = record.fields; fields.taxonID = taxonID; fields.status = .confirmed
                _ = try updateImportedFields(fields, id: record.id, revision: record.metadata.revision, database: db)
            }
        }
        return try records.map { try ArchiveRepository.record(TaxonMappingFields.self, id: $0.id, in: db) }
    }

    private func taxonomyFingerprint(_ db: SQLiteConnection) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let observations = try db.query("SELECT * FROM observations WHERE deleted_at IS NULL ORDER BY id").map { try ArchiveRepository.decode(ObservationFields.self, $0) }
        let taxa = try db.query("SELECT * FROM taxa WHERE deleted_at IS NULL ORDER BY id").map { try ArchiveRepository.decode(TaxonFields.self, $0) }
        let mappings = try db.query("SELECT * FROM taxon_source_mappings WHERE deleted_at IS NULL ORDER BY id").map { try ArchiveRepository.decode(TaxonMappingFields.self, $0) }
        var data = try encoder.encode(observations); data.append(try encoder.encode(taxa)); data.append(try encoder.encode(mappings))
        let verification = try db.query("SELECT key,value FROM library_metadata WHERE key LIKE 'taxonomy.mapping.v1.%' ORDER BY key")
            .map { try ["key": $0.string("key"), "value": $0.string("value")] }
        data.append(try encoder.encode(verification))
        return ImportCanonical.hash(data)
    }
}
