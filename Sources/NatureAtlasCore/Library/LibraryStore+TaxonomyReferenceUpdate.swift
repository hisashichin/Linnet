import Foundation

extension LibraryStore {
    /// Stages an immutable official bird reference, then previews only already discovered identities.
    /// Downloading/staging cannot edit an observation or a LifeDex entry.
    public func previewEBirdReferenceUpdate(csv: Data, manifest referenceManifest: TaxonomyReferenceManifest) throws -> TaxonomySyncPreview {
        guard referenceManifest.sourceURL.host == "www.birds.cornell.edu", referenceManifest.version.range(of: "^[0-9]+(?:\\.[0-9]+)?$", options: .regularExpression) != nil else { throw TaxonomySyncError.invalidResponse("不是官方 eBird 分类版本来源") }
        let reference = try EBirdTaxonomyReference(csv: csv, manifest: referenceManifest)
        taxonomyReferenceCache = nil
        let existing = try taxonomySyncTargets().filter { $0.provider == .ebird }
        let parent = layout.importLogs.appendingPathComponent("TaxonomyReferences", isDirectory: true)
        if FileManager.default.fileExists(atPath: parent.path) {
            let value = try parent.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard value.isDirectory == true, value.isSymbolicLink != true else { throw LibraryBackupError.unsafePath }
        } else { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false) }
        let target = parent.appendingPathComponent("ebird-" + referenceManifest.version + "-" + referenceManifest.sha256.prefix(12))
        if FileManager.default.fileExists(atPath: target.path) {
            guard try EBirdTaxonomyReference.load(from: target).manifest == referenceManifest else {
                // The same release, byte for byte: where and when it was fetched may differ (a file chosen by hand
                // records the download page, a download the file's own address), but the contents are what count.
                let old = try EBirdTaxonomyReference.load(from: target).manifest
                guard old.version == referenceManifest.version, old.sha256 == referenceManifest.sha256 else { throw TaxonomySyncError.unsafeIdentity }
                return try referenceDifferences(reference, targets: existing)
            }
        } else {
            let incoming = parent.appendingPathComponent(".incoming-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: false)
            try csv.write(to: incoming.appendingPathComponent("reference.csv"), options: .withoutOverwriting)
            try JSONEncoder().encode(referenceManifest).write(to: incoming.appendingPathComponent("manifest.json"), options: .withoutOverwriting)
            _ = try EBirdTaxonomyReference.load(from: incoming)
            try FileManager.default.moveItem(at: incoming, to: target)
        }
        taxonomyReferenceCache = nil
        try extendVerifiedOrders()
        return try referenceDifferences(reference, targets: existing)
    }

    /// Lets names that are already confirmed recognize a newly installed release, for unchanged concepts only.
    /// Observations, species and numbers are not touched.
    private func extendVerifiedOrders() throws {
        let db = try connection(), references = try localEBirdReferences(), prefix = "taxonomy.mapping.v1."
        try db.transaction {
            for row in try db.query("SELECT m.original_scientific_name,v.key,v.value FROM taxon_source_mappings m JOIN library_metadata v ON v.key=?||m.id WHERE m.source='ebird' AND m.deleted_at IS NULL", [.text(prefix)]) {
                var verification = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("value").utf8))
                let known = verification.sourceOrders ?? [verification.taxon.taxonomicOrder]
                let added = try EBirdTaxonomyReference.orders(of: row.string("original_scientific_name"), countedAs: verification.taxon, in: references).filter { !known.contains($0) }
                guard !added.isEmpty else { continue }
                verification.sourceOrders = known + added
                try db.execute("UPDATE library_metadata SET value=? WHERE key=?", [.text(String(decoding: JSONEncoder().encode(verification), as: UTF8.self)), .text(row.string("key"))])
            }
        }
    }

    private func referenceDifferences(_ reference: EBirdTaxonomyReference, targets: [TaxonomySyncTarget]) throws -> TaxonomySyncPreview {
        var seen = Set<String>(), candidates: [TaxonomySyncCandidate] = []
        for old in targets {
            guard let code = old.externalID, seen.insert((old.taxonID?.uuidString ?? "") + ":" + code).inserted else { continue }
            let item = reference.byCode[code]
            var lineage = TaxonomicLineage(); lineage.kingdom = "Animalia"; lineage.phylum = "Chordata"; lineage.className = "Aves"
            lineage.orderName = item?.order; lineage.family = item?.family.components(separatedBy: " (")[0]
            let name = item?.scientificName ?? old.scientificName
            lineage.genus = name.split(separator: " ").first.map(String.init); lineage.speciesEpithet = name.split(separator: " ").count == 2 ? String(name.split(separator: " ")[1]) : nil
            let target = TaxonomySyncTarget(provider: .ebird, externalID: code, version: reference.manifest.version, conceptID: item?.conceptID ?? old.conceptID, scientificName: name, lineage: lineage, taxonID: old.taxonID)
            let evidence = try ImportCanonical.json(["referenceSHA256": reference.manifest.sha256, "referenceURL": reference.manifest.sourceURL.absoluteString, "speciesCode": code, "conceptID": item?.conceptID ?? "", "scientificName": name, "category": item?.category ?? "missing"])
            let record = TaxonomyRemoteRecord(provider: .ebird, externalID: code, version: reference.manifest.version, conceptID: item?.conceptID,
                scientificName: name, rank: item?.category ?? "species", status: item == nil ? "inactive" : "accepted", lineage: lineage,
                names: item.map { [TaxonomyVernacularName(language: "en", name: $0.englishName)] } ?? [], sourceURL: reference.manifest.sourceURL,
                license: "Cornell Lab / eBird official reference; citation: " + reference.manifest.citation, evidenceJSON: evidence)
            candidates.append(TaxonomySyncCandidate(target: target, record: record))
        }
        return try previewTaxonomySync(candidates)
    }
}
