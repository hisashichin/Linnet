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

    private static let namesPendingKey = "taxonomy.afterImport.pending"
    /// Set before an import's names are matched and cleared once they are, so quitting (or losing the network) in between
    /// does not leave the atlas empty: the next opening goes on with it.
    func setNamesPending(_ pending: Bool) throws {
        let db = try connection()
        if pending { try taxonomyMetadata(Self.namesPendingKey, value: "1", database: db) }
        else { try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(Self.namesPendingKey)]) }
    }
    /// Whether an import's names still wait to be matched: left unfinished, never begun for want of the official table, or
    /// (a library from before this was kept) not one of its eBird records matched.
    public func awaitsNamesAfterImport() throws -> Bool {
        if try needsEBirdReference() { return true }
        let db = try connection()
        if try !db.query("SELECT key FROM library_metadata WHERE key=?", [.text(Self.namesPendingKey)]).isEmpty { return true }
        func some(_ condition: String) throws -> Bool { try !db.query("SELECT id FROM observations WHERE source='ebird' AND deleted_at IS NULL AND identification_status" + condition + "'confirmed' LIMIT 1").isEmpty }
        return try some("!=") && !some("=")
    }

    /// Keeps a copy of a downloaded official eBird taxonomy CSV. No observation or number changes.
    @discardableResult
    public func installEBirdReference(csv: Data, filename: String) throws -> TaxonomyReferenceManifest {
        let digest = ImportCanonical.hash(csv)
        if let existing = try localEBirdReferences().first(where: { $0.manifest.sha256 == digest }) { return existing.manifest }
        guard let range = filename.range(of: "v[0-9]{4}(?:\\.[0-9]+)?", options: [.regularExpression, .caseInsensitive]) else {
            throw ObservationImportError.invalid(L("无法从文件名读取版本，请保留原文件名，如 eBird_taxonomy_v2026.csv。"))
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
            throw ObservationImportError.invalid(L("尚无 eBird 分类表，请先在“设置 › 物种资料”中检查更新。"))
        }
        return try previewEBirdTaxonomy(newest, others: references.filter { $0.manifest.sha256 != newest.manifest.sha256 })
    }
}
