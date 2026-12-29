import Foundation

struct ScientificOfflineMatch {
    let taxonID: UUID
    let documentID: String
}

enum TaxonomyOfflineMatcher {
    /// Read-only import preview. An external identity must already have been explicitly verified.
    /// Name-only guesses, expired data and unresolved concepts cannot qualify for this path.
    static func match(_ row: CSVObservationRow, database db: SQLiteConnection) throws -> ScientificOfflineMatch? {
        guard let fields = row.observation, let external = fields.originalTaxonID,
              let name = fields.originalScientificName, fields.source != .manual else { return nil }
        let version: String
        if fields.source == .ebird {
            guard !row.taxonomyVersion.isEmpty else { return nil }; version = row.taxonomyVersion
        } else {
            guard row.taxonomyVersion.isEmpty else { return nil }; version = "unversioned-api-v1"
        }
        let values: [SQLiteValue] = [.text(fields.source.rawValue), .text(external), .text(version)]
        let bindings = try db.query("SELECT * FROM taxonomy_bindings WHERE provider=? AND external_id=? AND taxonomy_version=?", values)
        guard bindings.count == 1 else { return nil }
        let taxonID = try bindings[0].uuid("taxon_id")
        guard try db.query("SELECT id FROM taxonomy_reviews WHERE taxon_id=? AND " + LibraryStore.reviewBlocks + " LIMIT 1", [.text(taxonID.uuidString)]).isEmpty else { return nil }
        let taxon = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
        guard taxon.metadata.deletedAt == nil, taxon.fields.status == .accepted, taxon.fields.rank == .species else { return nil }
        let documents = try db.query("SELECT record_json FROM taxonomy_documents WHERE provider=? AND external_id=? AND taxonomy_version=? ORDER BY fetched_at DESC LIMIT 1", values)
        guard let json = try documents.first?.string("record_json") else { return nil }
        let record = try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data(json.utf8))
        if let previousJSON = try db.query("SELECT record_json FROM taxonomy_documents WHERE id=?", [.text(bindings[0].string("document_id"))]).first?.string("record_json") {
            let previous = try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data(previousJSON.utf8))
            if TaxonomyIdentitySafety.inaturalistHistoryChanged(previous, record) { return nil }
        } else { return nil }
        guard record.rank == "species", record.status == "accepted", record.acceptedID == nil || record.acceptedID == record.externalID,
              EBirdTaxonomyReference.nameKey(record.scientificName) == EBirdTaxonomyReference.nameKey(name),
              EBirdTaxonomyReference.nameKey(taxon.fields.scientificName) == EBirdTaxonomyReference.nameKey(name),
              record.lineage.className == taxon.fields.lineage.className,
              record.lineage.kingdom == taxon.fields.lineage.kingdom else { return nil }
        let key = "taxonomy.fresh." + ImportCanonical.hash(Data((record.provider.rawValue + ":" + record.externalID + ":" + record.version).utf8))
        let expires = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first?.string("value") ?? record.expiresAt
        guard try RecordTimestamp.decode(expires) > Date() else { return nil }
        return ScientificOfflineMatch(taxonID: taxonID, documentID: record.id)
    }
}
