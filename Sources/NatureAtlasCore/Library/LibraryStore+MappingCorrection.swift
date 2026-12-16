import Foundation

private struct MappingCorrection: Codable {
    let mappingID: UUID
    let fromTaxonID: UUID
    let toTaxonID: UUID
    let reason: String
    let correctedAt: String
    let observationIDs: [UUID]
}

extension LibraryStore {
    /// How many observations would follow a correction of this confirmed mapping.
    public func taxonMappingUsage(id: UUID) throws -> Int {
        let db = try connection()
        let mapping = try ArchiveRepository.record(TaxonMappingFields.self, id: id, in: db)
        guard let taxonID = mapping.fields.taxonID else { return 0 }
        return try mappedObservations(mapping.fields, taxonID: taxonID, database: db).count
    }

    /// Re-points a confirmed source name. Issued numbers stay with their species; evidence that moved must be reviewed again.
    @discardableResult
    public func correctTaxonMapping(id: UUID, expectedRevision: Int64, existingTaxonID: UUID? = nil, newTaxon: TaxonFields? = nil, reason: String) throws -> Int {
        try DataValidation.nonempty(reason, "reason")
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        return try db.transaction {
            let mapping = try ArchiveRepository.record(TaxonMappingFields.self, id: id, in: db)
            guard mapping.metadata.revision == expectedRevision, mapping.fields.status == .confirmed, let old = mapping.fields.taxonID,
                  (existingTaxonID == nil) != (newTaxon == nil), existingTaxonID != old else { throw ObservationImportError.stalePreview }
            let affected = try mappedObservations(mapping.fields, taxonID: old, database: db)
            let target: UUID
            if let existingTaxonID { target = try ArchiveRepository.record(TaxonFields.self, id: existingTaxonID, in: db).id }
            else { target = try ArchiveRepository.insert(newTaxon!, into: db, origin: manifest.originDeviceID).id }
            var fields = mapping.fields; fields.taxonID = target
            _ = try updateImportedFields(fields, id: id, revision: expectedRevision, database: db)
            for record in affected {
                var observation = record.fields; observation.taxonID = target
                _ = try updateImportedFields(observation, id: record.id, revision: record.metadata.revision, database: db)
            }
            // The automatic verification described the old target and no longer applies.
            for version in ["v1", "v2"] {
                try db.execute("DELETE FROM library_metadata WHERE key=?", [.text("taxonomy.mapping.\(version)." + id.uuidString)])
            }
            let audit = MappingCorrection(mappingID: id, fromTaxonID: old, toTaxonID: target, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines),
                correctedAt: RecordTimestamp.encode(Date()), observationIDs: affected.map(\.id))
            try taxonomyMetadata("taxonomy.correction.v1." + UUID().uuidString, value: ImportCanonical.json(audit), database: db)
            return affected.count
        }
    }

    private func mappedObservations(_ mapping: TaxonMappingFields, taxonID: UUID, database db: SQLiteConnection) throws -> [Observation] {
        var condition = "source=? AND taxon_id=? AND deleted_at IS NULL"
        var values: [SQLiteValue] = [.text(mapping.source.rawValue), .text(taxonID.uuidString)]
        if let sourceID = mapping.sourceTaxonID { condition += " AND original_taxon_id=?"; values.append(.text(sourceID)) }
        else { condition += " AND original_taxon_id IS NULL AND original_scientific_name=?"; values.append(.text(mapping.originalScientificName)) }
        return try db.query("SELECT * FROM observations WHERE \(condition) ORDER BY id", values).map { try ArchiveRepository.decode(ObservationFields.self, $0) }.filter {
            let raw = (try? JSONDecoder().decode([String: String].self, from: Data($0.fields.rawPayload.utf8))) ?? [:]
            return (raw.first { CSVReader.normalizeHeader($0.key) == "taxonomyversion" }?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") == mapping.taxonomyVersion
        }
    }

    // MARK: Official eBird names

    /// Newest first.
    public func installedEBirdReferences() throws -> [TaxonomyReferenceManifest] {
        try localEBirdReferences().map(\.manifest).sorted { $0.version.localizedStandardCompare($1.version) == .orderedDescending }
    }

    /// eBird names are waiting to be matched and there is no official table to match them with.
    public func needsEBirdReference() throws -> Bool {
        guard try localEBirdReferences().isEmpty else { return false }
        return try !connection().query("SELECT id FROM observations WHERE source='ebird' AND deleted_at IS NULL AND identification_status!='confirmed' LIMIT 1").isEmpty
    }

    /// Keeps a copy of a downloaded official eBird taxonomy CSV. No observation or number changes.
    @discardableResult
    public func installEBirdReference(csv: Data, filename: String) throws -> TaxonomyReferenceManifest {
        let digest = ImportCanonical.hash(csv)
        if let existing = try localEBirdReferences().first(where: { $0.manifest.sha256 == digest }) { return existing.manifest }
        guard let range = filename.range(of: "v[0-9]{4}(?:\\.[0-9]+)?", options: [.regularExpression, .caseInsensitive]) else {
            throw ObservationImportError.invalid("无法从文件名读取版本。请使用官方文件名，例如 eBird_taxonomy_v2025.csv。")
        }
        let version = String(filename[range].dropFirst())
        let manifest = TaxonomyReferenceManifest(version: version, sha256: digest, sourceURL: URL(string: "https://www.birds.cornell.edu/clementschecklist/download/")!,
            citation: "Clements et al. The eBird/Clements checklist of Birds of the World: v" + version + ". Cornell Lab of Ornithology.",
            retrievedOn: String(RecordTimestamp.encode(Date()).prefix(10)))
        _ = try previewEBirdReferenceUpdate(csv: csv, manifest: manifest)
        return manifest
    }

    /// Species codes of the newest installed release; empty when none is installed.
    public func currentEBirdSpeciesCodes() throws -> Set<String> {
        let newest = try localEBirdReferences().max { $0.manifest.version.localizedStandardCompare($1.manifest.version) == .orderedAscending }
        return Set((newest?.taxa ?? []).filter { $0.category == "species" }.map(\.code))
    }

    /// Read-only match of every still unidentified eBird record against the newest installed official list.
    public func previewInstalledEBirdMatch() throws -> TaxonomyMatchPlan {
        let references = try localEBirdReferences()
        guard let newest = references.max(by: { $0.manifest.version.localizedStandardCompare($1.manifest.version) == .orderedAscending }) else {
            throw ObservationImportError.invalid("尚无官方 eBird 名称表。请先下载，或选择已下载的 CSV。")
        }
        return try previewEBirdTaxonomy(newest, others: references.filter { $0.manifest.sha256 != newest.manifest.sha256 })
    }
}
