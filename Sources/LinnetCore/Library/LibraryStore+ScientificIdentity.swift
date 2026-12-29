import Foundation

extension LibraryStore {
    func validateScientificRecord(_ record: TaxonomyRemoteRecord) throws {
        let hosts: [TaxonomyProvider: Set<String>] = [.ebird: ["api.ebird.org", "www.birds.cornell.edu"], .inaturalist: ["api.inaturalist.org"], .gbif: ["api.gbif.org"], .catalogueOfLife: ["api.checklistbank.org"], .avilist: ["www.avilist.org", "explore.avilist.org"]]
        guard record.sourceURL.scheme == "https", hosts[record.provider]?.contains(record.sourceURL.host ?? "") == true,
              !record.externalID.isEmpty, record.externalID.count <= 200, !record.version.isEmpty, record.version.count <= 100,
              !record.scientificName.isEmpty, record.scientificName.count <= 300, !record.license.isEmpty,
              record.evidenceJSON.utf8.count <= 5_000_000, record.names.count <= 1000, record.ancestors.count <= 100,
              (try? JSONSerialization.jsonObject(with: Data(record.evidenceJSON.utf8))) != nil,
              ImportCanonical.hash(Data(record.evidenceJSON.utf8)) == record.payloadSHA256,
              record.names.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 300 && $0.language.count <= 40 }) else {
            throw TaxonomySyncError.invalidResponse(L("资料校验失败"))
        }
        _ = try RecordTimestamp.decode(record.fetchedAt); _ = try RecordTimestamp.decode(record.expiresAt)
    }

    func taxonomyDifference(_ candidate: TaxonomySyncCandidate, database db: SQLiteConnection) throws -> TaxonomyDifference {
        let target = candidate.target, r = candidate.record
        try validateScientificRecord(r)
        let requested = target.taxonID.flatMap { id in try? ArchiveRepository.record(TaxonFields.self, id: id, in: db) }
        var local = requested
        let bindings = try db.query("SELECT * FROM taxonomy_bindings WHERE provider=? AND external_id=? ORDER BY created_at", [.text(r.provider.rawValue), .text(r.externalID)])
        let boundIDs = try Set(bindings.map { try $0.uuid("taxon_id") })
        if local == nil, boundIDs.count == 1, let id = boundIDs.first { local = try ArchiveRepository.record(TaxonFields.self, id: id, in: db) }
        var reliableBinding = !bindings.isEmpty
        if let local, let external = target.externalID, let source = DataSource(rawValue: r.provider.rawValue) {
            reliableBinding = try reliableBinding || !db.query("SELECT id FROM taxon_source_mappings WHERE source=? AND source_taxon_id=? AND taxon_id=? AND status='confirmed' AND deleted_at IS NULL LIMIT 1", [.text(source.rawValue), .text(external), .text(local.id.uuidString)]).isEmpty
            if r.provider == .ebird && !reliableBinding {
                reliableBinding = try !db.query("SELECT m.id FROM taxon_source_mappings m JOIN library_metadata v ON v.key='taxonomy.mapping.v1.'||m.id WHERE m.taxon_id=? AND m.source='ebird' AND m.status='confirmed' AND m.deleted_at IS NULL LIMIT 1", [.text(local.id.uuidString)]).isEmpty
            }
        }
        func row(_ kind: TaxonomyDifferenceKind, _ reason: String, safe: Bool = false, freeze: Bool = false, after: TaxonFields? = nil) -> TaxonomyDifference {
            TaxonomyDifference(id: UUID(), candidate: candidate, kind: kind, reason: reason, taxonID: local?.id, before: local?.fields, after: after, isSafe: safe, freezesIdentity: freeze && local != nil && reliableBinding)
        }
        if target.taxonID != nil && requested == nil { return row(.unresolved, L("物种已不存在，请重新检查")) }
        if r.provider.isAuxiliary {
            let valid = r.status == "accepted" && r.rank == "species" && EBirdTaxonomyReference.nameKey(r.scientificName) == EBirdTaxonomyReference.nameKey(target.scientificName)
            return row(.auxiliary, valid ? L("学名与分类一致，仅供参考") : L("学名有差异，仅供参考"))
        }
        if let source = DataSource(rawValue: r.provider.rawValue), try !db.query("SELECT id FROM taxon_source_mappings WHERE source=? AND source_taxon_id=? AND status='rejected' AND deleted_at IS NULL LIMIT 1", [.text(source.rawValue), .text(r.externalID)]).isEmpty {
            return row(.unresolved, L("此前已否定此对应"))
        }
        guard target.provider == r.provider, target.version == r.version else { return row(.unresolved, L("分类版本不一致")) }
        if let expected = target.externalID, expected != r.externalID { return row(.identityConflict, L("返回的物种与请求的不同"), freeze: true) }
        if boundIDs.count > 1 || (local != nil && !boundIDs.isEmpty && !boundIDs.contains(local!.id)) { return row(.identityConflict, L("已对应到资料库中的其他物种"), freeze: true) }
        if r.status != "accepted" || (r.acceptedID != nil && r.acceptedID != r.externalID) { return row(.synonym, L("此名称已不再使用，可能已合并或替换"), freeze: !bindings.isEmpty || target.externalID != nil) }
        guard r.rank == "species", r.scientificName.split(separator: " ").count == 2 else { return row(.nonSpecies, L("名称未确定到种"), freeze: !bindings.isEmpty || target.externalID != nil) }
        if r.provider == .inaturalist {
            for binding in bindings {
                guard let saved = try db.query("SELECT record_json FROM taxonomy_documents WHERE id=?", [.text(binding.string("document_id"))]).first else { return row(.unresolved, L("缺少此前的资料，无法比对")) }
                let previous = try JSONDecoder().decode(TaxonomyRemoteRecord.self, from: Data(saved.string("record_json").utf8))
                if TaxonomyIdentitySafety.inaturalistHistoryChanged(previous, r) { return row(.identityConflict, L("iNaturalist 的分类有变更，需人工核对"), freeze: true) }
            }
        }
        if r.provider == .ebird {
            guard let concept = r.conceptID, !concept.isEmpty, let reference = target.conceptID else { return row(.unresolved, L("缺少相应的 eBird 分类表")) }
            let pinned = try localEBirdReferences().filter { $0.manifest.version == r.version }.compactMap { $0.byCode[r.externalID] }
            guard pinned.contains(where: { $0.conceptID == concept && $0.scientificName == r.scientificName && $0.category == r.rank }) else { return row(.unresolved, L("与本机的 eBird 分类表不一致")) }
            if concept != reference { return row(.identityConflict, L("eBird 的分类有变更，可能已拆分或合并，待核对"), freeze: true) }
            if bindings.contains(where: { (try? $0.optionalString("concept_id")) != nil && (try? $0.optionalString("concept_id")) != concept }) {
                return row(.identityConflict, L("与新版分类不同，待核对"), freeze: true)
            }
            if let id = local?.id {
                for old in try db.query("SELECT m.id,v.value FROM taxon_source_mappings m JOIN library_metadata v ON v.key='taxonomy.mapping.v1.'||m.id WHERE m.taxon_id=? AND m.source='ebird' AND m.status='confirmed' AND m.deleted_at IS NULL", [.text(id.uuidString)]) {
                    let verified = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(old.string("value").utf8))
                    if verified.taxon.conceptID != concept { return row(.identityConflict, L("eBird 的分类有变更，待核对"), freeze: true) }
                }
            }
        }
        let exactRequestedName = EBirdTaxonomyReference.nameKey(r.scientificName) == EBirdTaxonomyReference.nameKey(target.scientificName)
        if !exactRequestedName { return row(.identityConflict, L("学名有变更，待核对"), freeze: true) }
        if local == nil {
            let matches = try db.query("SELECT * FROM taxa WHERE scientific_name=? AND deleted_at IS NULL", [.text(r.scientificName)]).map { try ArchiveRepository.decode(TaxonFields.self, $0) }
            if matches.count > 1 { return row(.unresolved, L("资料库中有多个同名物种")) }
            if let existing = matches.first {
                guard strictLineage(existing.fields.lineage, r.lineage) else { return row(.unresolved, L("仅名称一致，分类未能核对")) }
                local = existing
            }
        }
        if target.externalID == nil {
            guard let local, strictLineage(local.fields.lineage, r.lineage) else { return row(.unresolved, L("资料不足，无法核对")) }
        }
        if let local {
            guard local.metadata.deletedAt == nil, local.fields.rank == .species, local.fields.status == .accepted,
                  !LifeDexEvidenceQuery.isTestLabel(local.fields.classificationSource) else { return row(.unresolved, L("资料库中的名称未确定到种")) }
            if ![local.fields.lineage.kingdom, local.fields.lineage.className].enumerated().allSatisfy({ index, old in
                let next = index == 0 ? r.lineage.kingdom : r.lineage.className
                return old == nil || next == nil || old == next
            }) { return row(.identityConflict, L("所属的界或纲不同，未自动对应"), freeze: true) }
            if EBirdTaxonomyReference.nameKey(local.fields.scientificName) != EBirdTaxonomyReference.nameKey(r.scientificName), !(r.provider == .ebird && reliableBinding && r.conceptID != nil) { return row(.identityConflict, L("与资料库中的学名不一致"), freeze: true) }
            if try !db.query("SELECT id FROM taxonomy_reviews WHERE taxon_id=? AND " + LibraryStore.reviewBlocks + " LIMIT 1", [.text(local.id.uuidString)]).isEmpty { return row(.identityConflict, L("分类变更尚待核对，未作更新"), freeze: true) }
        }
        var after = local?.fields ?? TaxonFields(scientificName: r.scientificName)
        if r.provider == .ebird && reliableBinding { after.scientificName = r.scientificName }
        after.rank = .species; after.status = .accepted
        let beforeLineage = after.lineage
        after.lineage = mergedLineage(after.lineage, r.lineage)
        for language in ["zh-Hans", "ja", "en"] {
            guard let proposed = r.names.first(where: { $0.language == language })?.name else { continue }
            let current = taxonomyName(after, language: language)
            let lock = local.map { "taxonomy.name.lock." + $0.id.uuidString + "." + language }
            let managedKey = local.map { "taxonomy.managedName." + $0.id.uuidString + "." + language }
            let locked = try lock.map { try !db.query("SELECT key FROM library_metadata WHERE key=?", [.text($0)]).isEmpty } ?? false
            let managed = try managedKey.flatMap { try db.query("SELECT value FROM library_metadata WHERE key=?", [.text($0)]).first?.string("value") }
            if !locked && (current == nil || current?.isEmpty == true || managed == current) { setTaxonomyName(&after, language: language, value: proposed) }
        }
        let lineageChanged = beforeLineage != after.lineage
        if local == nil || lineageChanged { after.classificationSource = r.provider.title + " " + r.version + "; document:" + r.payloadSHA256 }
        let kind: TaxonomyDifferenceKind = local == nil ? .newSpecies : (lineageChanged ? .lineage : (local!.fields == after ? .unchanged : .names))
        if kind == .unchanged, let local, !bindings.isEmpty {
            let source = "taxonomy|" + r.provider.rawValue + "|" + r.externalID + "|" + r.version
            let stored = try db.query("SELECT name,language FROM taxon_names WHERE taxon_id=? AND source=? AND deleted_at IS NULL", [.text(local.id.uuidString), .text(source)])
            let allNames = try r.names.allSatisfy { name in try stored.contains { try $0.string("name") == name.name && $0.string("language") == name.language } }
            let pending = try db.query("SELECT id FROM observations WHERE source=? AND original_taxon_id=? AND identification_status!='confirmed' AND deleted_at IS NULL LIMIT 1", [.text(r.provider.rawValue), .text(r.externalID)])
            if allNames && pending.isEmpty { return row(.unchanged, L("没有变化")) }
        }
        return row(kind, target.externalID == nil ? L("学名与分类一致") : L("学名与分类一致"), safe: true, after: after)
    }

    func bindScientificIdentity(_ r: TaxonomyRemoteRecord, taxonID: UUID, database db: SQLiteConnection) throws {
        let existing = try db.query("SELECT taxon_id,concept_id FROM taxonomy_bindings WHERE provider=? AND external_id=? AND taxonomy_version=?", [.text(r.provider.rawValue), .text(r.externalID), .text(r.version)]).first
        if let existing {
            guard try existing.uuid("taxon_id") == taxonID, try existing.optionalString("concept_id") == r.conceptID else { throw TaxonomySyncError.unsafeIdentity }
        } else {
            try db.execute("INSERT INTO taxonomy_bindings(taxon_id,provider,external_id,taxonomy_version,concept_id,document_id,evidence_json,created_at) VALUES (?,?,?,?,?,?,?,?)", [.text(taxonID.uuidString), .text(r.provider.rawValue), .text(r.externalID), .text(r.version), .optional(r.conceptID), .text(r.id), .text(r.evidenceJSON), .text(RecordTimestamp.encode(Date()))])
        }
    }

    /// The observations still waiting for a species, by their source and the name they came with. Read once for a whole
    /// update: gone through again for each of its species, a first import of 30,000 records took minutes.
    func waitingScientificObservations(database db: SQLiteConnection) throws -> [DataSource: [String: [String]]] {
        var waiting: [DataSource: [String: [String]]] = [:]
        for row in try db.query("SELECT id,source,original_scientific_name FROM observations WHERE deleted_at IS NULL AND identification_status!='confirmed' ORDER BY rowid") {
            guard let source = try DataSource(rawValue: row.string("source")) else { continue }
            waiting[source, default: [:]][EBirdTaxonomyReference.nameKey(try row.optionalString("original_scientific_name") ?? ""), default: []].append(try row.string("id"))
        }
        return waiting
    }

    func associateScientificObservations(_ candidate: TaxonomySyncCandidate, taxonID: UUID, waiting: [DataSource: [String: [String]]], references: [EBirdTaxonomyReference], database db: SQLiteConnection) throws -> Int {
        let record = candidate.record
        guard let source = DataSource(rawValue: record.provider.rawValue), source != .manual else { return 0 }
        var count = 0
        for id in waiting[source]?[EBirdTaxonomyReference.nameKey(record.scientificName)] ?? [] {
            guard let row = try db.query("SELECT * FROM observations WHERE id=? AND source=? AND deleted_at IS NULL AND identification_status!='confirmed' AND (taxon_id IS NULL OR taxon_id=?)",
                                         [.text(id), .text(source.rawValue), .text(taxonID.uuidString)]).first else { continue }
            let observation = try ArchiveRepository.decode(ObservationFields.self, row), f = observation.fields
            guard EBirdTaxonomyReference.nameKey(f.originalScientificName ?? "") == EBirdTaxonomyReference.nameKey(record.scientificName),
                  f.originalTaxonID == nil || f.originalTaxonID == record.externalID else { continue }
            var verification: TaxonomyMappingVerification?
            if source == .ebird {
                guard let reference = references.first(where: { $0.manifest.version == record.version }),
                      reference.match(observation).decision == .automatic,
                      let taxon = reference.byCode[record.externalID], taxon.conceptID == record.conceptID else { continue }
                verification = TaxonomyMappingVerification(reference: reference.manifest, taxon: taxon, algorithmVersion: "scientific-sync-v1")
            } else if f.originalTaxonID != record.externalID { continue }
            let raw = (try? JSONDecoder().decode([String: String].self, from: Data(f.rawPayload.utf8))) ?? [:]
            let versions = Set(raw.filter { CSVReader.normalizeHeader($0.key) == "taxonomyversion" }.values)
            guard versions.count <= 1 else { continue }
            let version = versions.first ?? ""
            if source == .inaturalist && !version.isEmpty { continue }
            let mappings = try db.query("SELECT * FROM taxon_source_mappings WHERE source=? AND source_taxon_id IS ? AND taxonomy_version=? AND (source_taxon_id IS NOT NULL OR original_scientific_name=?) AND deleted_at IS NULL", [.text(source.rawValue), .optional(f.originalTaxonID), .text(version), .optional(f.originalScientificName)]).map { try ArchiveRepository.decode(TaxonMappingFields.self, $0) }
            guard mappings.count <= 1, mappings.allSatisfy({ $0.fields.status != .rejected && ($0.fields.taxonID == nil || $0.fields.taxonID == taxonID) && $0.fields.originalScientificName == f.originalScientificName }) else { continue }
            let mapping: TaxonSourceMapping
            if let old = mappings.first {
                var fields = old.fields; fields.taxonID = taxonID; fields.status = .confirmed
                mapping = fields == old.fields ? old : try updateImportedFields(fields, id: old.id, revision: old.metadata.revision, database: db)
            } else {
                var fields = TaxonMappingFields(source: source, originalScientificName: record.scientificName)
                fields.sourceTaxonID = f.originalTaxonID; fields.taxonomyVersion = version; fields.originalCommonName = f.originalCommonName
                fields.taxonID = taxonID; fields.status = .confirmed
                mapping = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
            }
            if let verification { try taxonomyMetadata("taxonomy.mapping.v1." + mapping.id.uuidString, value: ImportCanonical.json(verification), database: db) }
            try taxonomyMetadata("taxonomy.mapping.v2." + mapping.id.uuidString, value: record.id, database: db)
            var fields = f; fields.taxonID = taxonID; fields.identificationStatus = .confirmed
            _ = try updateImportedFields(fields, id: observation.id, revision: observation.metadata.revision, database: db)
            count += 1
        }
        return count
    }

    func taxonomyName(_ fields: TaxonFields, language: String) -> String? {
        switch language { case "zh-Hans": fields.chineseName; case "ja": fields.japaneseName; case "en": fields.englishName; default: nil }
    }
    func setTaxonomyName(_ fields: inout TaxonFields, language: String, value: String) {
        switch language { case "zh-Hans": fields.chineseName = value; case "ja": fields.japaneseName = value; case "en": fields.englishName = value; default: break }
    }
    private func strictLineage(_ left: TaxonomicLineage, _ right: TaxonomicLineage) -> Bool {
        guard let group = left.className, group == right.className else { return false }
        return (left.family != nil && left.family == right.family) || (left.orderName != nil && left.orderName == right.orderName)
    }
    private func mergedLineage(_ left: TaxonomicLineage, _ right: TaxonomicLineage) -> TaxonomicLineage {
        var result = left
        result.kingdom = right.kingdom ?? left.kingdom; result.phylum = right.phylum ?? left.phylum
        result.className = right.className ?? left.className; result.orderName = right.orderName ?? left.orderName
        result.family = right.family ?? left.family; result.genus = right.genus ?? left.genus
        result.speciesEpithet = right.speciesEpithet ?? left.speciesEpithet
        return result
    }
}
