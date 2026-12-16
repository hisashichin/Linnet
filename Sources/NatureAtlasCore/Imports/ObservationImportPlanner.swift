import Foundation

enum ObservationImportPlanner {
    static func mapping(for row: CSVObservationRow, database: SQLiteConnection) throws -> TaxonSourceMapping? {
        guard let fields = row.observation, let name = fields.originalScientificName else { return nil }
        let rows: [SQLiteRow]
        if let id = fields.originalTaxonID {
            rows = try database.query("SELECT * FROM taxon_source_mappings WHERE source=? AND source_taxon_id=? AND taxonomy_version=? AND deleted_at IS NULL",
                                      [.text(fields.source.rawValue), .text(id), .text(row.taxonomyVersion)])
        } else {
            rows = try database.query("SELECT * FROM taxon_source_mappings WHERE source=? AND source_taxon_id IS NULL AND original_scientific_name=? AND taxonomy_version=? AND deleted_at IS NULL",
                                      [.text(fields.source.rawValue), .text(name), .text(row.taxonomyVersion)])
        }
        guard rows.count == 1 else { return nil }
        let mapping = try ArchiveRepository.decode(TaxonMappingFields.self, rows[0])
        if fields.originalTaxonID != nil,
           EBirdTaxonomyReference.nameKey(mapping.fields.originalScientificName) != EBirdTaxonomyReference.nameKey(name) { return nil }
        if fields.source == .ebird, let audit = try database.query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.mapping.v1." + mapping.id.uuidString)]).first {
            let verification = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(audit.string("value").utf8))
            if !verification.accepts(row) { return nil }
        }
        return mapping
    }

    static func plan(_ file: ObservationImportFile, accountID: UUID, observerIDs: [UUID], policy: ObservationChangePolicy,
                     libraryID: UUID, database db: SQLiteConnection) throws -> ObservationImportPlan {
        guard file.format != .ebirdLifeList else { throw ObservationImportError.lifeList }
        let account = try ArchiveRepository.record(SourceAccountFields.self, id: accountID, in: db)
        let people = try ConfigurationRepository.people(db)
        let observers = Array(Set(observerIDs)).sorted { $0.uuidString < $1.uuidString }
        guard account.fields.isActive, account.fields.source == file.format.source,
              people.contains(where: { $0.id == account.fields.personID && $0.isActive }), !observers.isEmpty,
              observers.allSatisfy({ id in people.contains { $0.id == id && $0.isActive } }) else { throw ObservationImportError.missingSelection }
        let identities = Dictionary(grouping: file.rows.filter { $0.observation != nil }) { identity($0.observation!) }
        let incomingKeys = Dictionary(grouping: file.rows.compactMap(\.observation)) { $0.sourceRecordID! }.mapValues { Set($0.map(\.sourceItemKey)) }
        let proposals = try reconciliations(file, accountID: accountID, incoming: incomingKeys, database: db)
        let renames = Dictionary(uniqueKeysWithValues: proposals.compactMap { p in p.rowID.map { ($0, p) } })
        let explainedIDs = Set(proposals.map(\.observationID))
        var previews: [ObservationImportPreviewRow] = []
        for row in file.rows {
            try Task.checkCancellation()
            var disposition: ObservationImportDisposition = .new
            var message = row.issue
            var existing: Observation?
            var checklist: Checklist?
            var mapping: TaxonSourceMapping?
            var taxonID: UUID?
            if message != nil || row.observation == nil { disposition = .invalid }
            else if let fields = row.observation {
                if identities[identity(fields)]!.count > 1 { disposition = .invalid; message = "同一文件出现多条相同来源行身份，无法确定条目对应；请核对来源文件。" }
                if let login = row.sourceUsername, login.caseInsensitiveCompare(account.fields.username) != .orderedSame {
                    disposition = .invalid; message = "该行 user_login 与选中的来源账号不符。"
                }
                if let id = row.sourceUserID, let expected = account.fields.externalUserID, id != expected {
                    disposition = .invalid; message = "该行 user_id 与选中的来源账号不符。"
                }
                if fields.source == .inaturalist && row.sourceUsername == nil && row.sourceUserID == nil {
                    disposition = .invalid; message = "iNaturalist 缺少 user_login / user_id，无法核对记录归属。"
                }
                if let id = row.sourceUserID, row.sourceUsername == nil, account.fields.externalUserID != id {
                    disposition = .invalid; message = "该行只有 user_id，请先使用具有相同外部用户 ID 的账号。"
                }
                if let found = try db.query("SELECT * FROM observations WHERE source_account_id=? AND source=? AND source_record_id=? AND source_item_key=? AND deleted_at IS NULL",
                                           [.text(accountID.uuidString), .text(fields.source.rawValue), .optional(fields.sourceRecordID), .text(fields.sourceItemKey)]).first {
                    existing = try ArchiveRepository.decode(ObservationFields.self, found)
                }
                // A withdrawn record keeps its UUID. The file can only bring back what a file withdrew.
                var revivedID: UUID?
                if existing == nil, disposition != .invalid, let gone = try withdrawn(fields, accountID: accountID, database: db) {
                    if gone.bySource { revivedID = gone.id; message = "曾随来源文件作废，现重新出现；将恢复原记录。" }
                    else { disposition = .conflict; message = "此记录已手动作废，导入不会自动恢复；可在“设置 → 已作废与已移除”中恢复。" }
                }
                var renamedFrom: String?
                if existing == nil, revivedID == nil, disposition != .invalid, disposition != .conflict,
                   policy == .reconcileChecklists, let proposal = renames[row.id] {
                    existing = try ArchiveRepository.record(ObservationFields.self, id: proposal.observationID, in: db)
                    renamedFrom = proposal.oldName
                }
                if fields.source == .ebird, let found = try db.query("SELECT * FROM checklists WHERE source_account_id=? AND submission_id=?",
                                                                     [.text(accountID.uuidString), .optional(fields.sourceRecordID)]).first {
                    checklist = try ArchiveRepository.decode(ChecklistFields.self, found)
                    if disposition != .invalid && checklist?.metadata.deletedAt != nil { disposition = .conflict; message = "该 Checklist 已标记删除，不能自动恢复或覆盖。" }
                    else if disposition != .invalid && checklist!.fields.rawPayload != row.checklist!.rawPayload {
                        let stored = try db.query("SELECT id,source_item_key FROM observations WHERE checklist_id=? AND deleted_at IS NULL", [.text(checklist!.id.uuidString)])
                        let storedKeys = try Set(stored.filter { try policy != .reconcileChecklists || !explainedIDs.contains($0.uuid("id")) }.map { try $0.string("source_item_key") })
                        if policy == .keepExisting {
                            disposition = .conflict; message = "Checklist 字段有变化；本次保留已有 Checklist 及其条目。"
                        } else if !storedKeys.isSubset(of: incomingKeys[fields.sourceRecordID!] ?? []) {
                            disposition = .conflict; message = "Checklist 字段有变化，但文件未包含全部既有条目；保留整个 Checklist。"
                        } else if try db.query("SELECT i.id FROM observation_import_items i JOIN observations o ON o.id=i.observation_id WHERE o.checklist_id=? AND i.status IN ('inserted','updated') LIMIT 1", [.text(checklist!.id.uuidString)]).isEmpty {
                            disposition = .conflict; message = "既有 Checklist 没有本导入器的来源快照，保留原记录。"
                        }
                    }
                }
                mapping = try self.mapping(for: row, database: db)
                if let candidate = mapping, candidate.fields.status == .confirmed, let id = candidate.fields.taxonID,
                   !(try db.query("SELECT id FROM taxa WHERE id=? AND deleted_at IS NULL", [.text(id.uuidString)])).isEmpty,
                   try db.query("SELECT id FROM taxonomy_reviews WHERE taxon_id=? AND " + LibraryStore.reviewBlocks + " LIMIT 1", [.text(id.uuidString)]).isEmpty {
                    taxonID = id
                } else if mapping == nil, let cached = try TaxonomyOfflineMatcher.match(row, database: db) {
                    taxonID = cached.taxonID
                }
                if disposition != .invalid && disposition != .conflict, let existing {
                    let oldObservers = try Set(db.query("SELECT person_id FROM observation_observers WHERE observation_id=? AND deleted_at IS NULL", [.text(existing.id.uuidString)]).map { try $0.uuid("person_id") })
                    if oldObservers != Set(observers) { disposition = .conflict; message = "既有实际观察者与本次选择不同，保留原归属。" }
                    else if ImportCanonical.sameSourceContent(existing.fields.rawPayload, fields.rawPayload) && (checklist == nil || checklist!.fields.rawPayload == row.checklist!.rawPayload) {
                        disposition = .duplicate
                    } else if try db.query("SELECT id FROM observation_import_items WHERE observation_id=? AND status IN ('inserted','updated') LIMIT 1", [.text(existing.id.uuidString)]).isEmpty {
                        disposition = .conflict; message = "既有记录没有本导入器的来源快照，保留原记录。"
                    } else if let renamedFrom {
                        disposition = .changed; message = "来源名称由 \(renamedFrom) 变为 \(fields.originalScientificName ?? "未鉴定")；沿用原记录，照片、活动和观察者关联保留，按新名称重新对应物种。"
                    } else if identityChanged(existing.fields, fields) {
                        disposition = .changed; message = policy.writesChanges ? "来源鉴定已改为 \(fields.originalScientificName ?? "未鉴定")；将按新名称重新对应物种。" : "来源鉴定有变化；本次保留已有记录。"
                    } else { disposition = .changed; message = policy.writesChanges ? "将更新来源字段；内部分类、活动和观察者关联保留。" : "来源字段有变化；本次保留已有记录。" }
                }
                if let revivedID, disposition == .new {
                    previews.append(ObservationImportPreviewRow(id: row.id, disposition: .new, message: message, existingObservationID: revivedID,
                        existingRevision: nil, checklistID: checklist?.id, checklistRevision: checklist?.metadata.revision,
                        mappingID: mapping?.id, mappingRevision: mapping?.metadata.revision, taxonID: taxonID))
                    continue
                }
                // Adding a platform ID can change a legacy name-derived source key. Preserve
                // the existing observation until an explicit identity reconciliation is reviewed.
                if disposition != .invalid, disposition != .conflict, existing == nil, fields.source == .ebird,
                   try !db.query("SELECT id FROM observations WHERE source_account_id=? AND source='ebird' AND source_record_id=? AND original_scientific_name=? AND source_item_key!=? AND deleted_at IS NULL LIMIT 1",
                                 [.text(accountID.uuidString), .optional(fields.sourceRecordID), .optional(fields.originalScientificName), .text(fields.sourceItemKey)]).isEmpty {
                    disposition = .conflict
                    message = "同一清单和学名已有不同的来源行身份，可能新增或改变了 Species Code；保留原记录；如需沿用，请改选“按文件核对清单”。"
                }
            }
            previews.append(ObservationImportPreviewRow(id: row.id, disposition: disposition, message: message,
                existingObservationID: existing?.id, existingRevision: existing?.metadata.revision, checklistID: checklist?.id,
                checklistRevision: checklist?.metadata.revision, mappingID: mapping?.id, mappingRevision: mapping?.metadata.revision, taxonID: taxonID))
        }
        // Updating shared Checklist fields must not leave a skipped member on the old event date/location.
        let groupIndices = Dictionary(grouping: file.rows.indices.filter { file.rows[$0].checklist != nil }) { file.rows[$0].checklist!.submissionID }
        for indices in groupIndices.values {
            guard let first = indices.first, let checklistID = previews[first].checklistID,
                  let stored = try db.query("SELECT raw_payload FROM checklists WHERE id=?", [.text(checklistID.uuidString)]).first,
                  try stored.string("raw_payload") != file.rows[first].checklist!.rawPayload,
                  indices.contains(where: { [.conflict, .invalid].contains(previews[$0].disposition) }) else { continue }
            for index in indices where previews[index].disposition != .invalid {
                let old = previews[index]
                previews[index] = ObservationImportPreviewRow(id: old.id, disposition: .conflict, message: "Checklist 有未解决冲突，本批保留该 Checklist 的全部条目。",
                    existingObservationID: old.existingObservationID, existingRevision: old.existingRevision, checklistID: old.checklistID,
                    checklistRevision: old.checklistRevision, mappingID: old.mappingID, mappingRevision: old.mappingRevision, taxonID: old.taxonID)
            }
        }
        // A checklist that still has unresolved rows must not lose or rename entries.
        let blocked = Set(zip(file.rows, previews).filter { [.conflict, .invalid].contains($0.1.disposition) }.compactMap { $0.0.observation?.sourceRecordID ?? $0.0.checklist?.submissionID })
        let reviewed = proposals.filter { !blocked.contains($0.submissionID) }
        struct Signature: Encodable {
            let library: UUID; let hash: String; let account: SourceAccount; let observers: [Person]
            let policy: ObservationChangePolicy; let rows: [ObservationImportPreviewRow]; let reconciliations: [ObservationReconciliation]
        }
        let signature = try ImportCanonical.hash(ImportCanonical.json(Signature(library: libraryID, hash: file.sha256, account: account,
            observers: people.filter { observers.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }, policy: policy, rows: previews, reconciliations: reviewed)))
        return ObservationImportPlan(file: file, libraryID: libraryID, accountID: accountID, observerIDs: observers, policy: policy, rows: previews,
            reconciliations: reviewed, comparison: try comparison(file, accountID: accountID, database: db), signature: signature)
    }

    static func identityChanged(_ old: ObservationFields, _ new: ObservationFields) -> Bool {
        old.originalTaxonID != new.originalTaxonID ||
            EBirdTaxonomyReference.nameKey(old.originalScientificName ?? "") != EBirdTaxonomyReference.nameKey(new.originalScientificName ?? "")
    }

    private static func withdrawn(_ fields: ObservationFields, accountID: UUID, database db: SQLiteConnection) throws -> (id: UUID, bySource: Bool)? {
        let rows = try db.query("""
            SELECT o.id,v.value FROM observations o JOIN library_metadata v ON v.key=?||o.id
            WHERE o.source_account_id=? AND o.source=? AND o.source_record_id=? AND o.source_item_key=? AND o.deleted_at IS NOT NULL
            ORDER BY o.deleted_at DESC LIMIT 1
            """, [.text(ObservationWithdrawal.prefix), .text(accountID.uuidString), .text(fields.source.rawValue), .optional(fields.sourceRecordID), .text(fields.sourceItemKey)])
        guard let row = rows.first else { return nil }
        return try (row.uuid("id"), JSONDecoder().decode(ObservationWithdrawal.self, from: Data(row.string("value").utf8)).bySource)
    }

    /// Pairs stored entries missing from a listed checklist with unfamiliar rows of the same checklist.
    /// A pairing is proposed only when it is unambiguous; everything else is listed as no longer present.
    private static func reconciliations(_ file: ObservationImportFile, accountID: UUID, incoming: [String: Set<String>],
                                        database db: SQLiteConnection) throws -> [ObservationReconciliation] {
        guard file.format == .ebirdMyData else { return [] }
        struct Stored { let id: UUID; let revision: Int64; let fields: ObservationFields }
        let stored = try db.query("""
            SELECT o.* FROM observations o WHERE o.source_account_id=? AND o.source='ebird' AND o.deleted_at IS NULL
                AND EXISTS(SELECT 1 FROM observation_import_items i WHERE i.observation_id=o.id AND i.status IN ('inserted','updated'))
            ORDER BY o.source_record_id,o.id
            """, [.text(accountID.uuidString)]).map { Stored(id: try $0.uuid("id"), revision: try $0.integer("revision"), fields: try ObservationFields(row: $0)) }
        let storedKeys = try Dictionary(grouping: db.query("SELECT source_record_id,source_item_key FROM observations WHERE source_account_id=? AND source='ebird' AND deleted_at IS NULL", [.text(accountID.uuidString)]),
                                        by: { try $0.string("source_record_id") }).mapValues { try Set($0.map { try $0.string("source_item_key") }) }
        let rows = Dictionary(grouping: file.rows.filter { $0.observation != nil }) { $0.observation!.sourceRecordID! }
        var result: [ObservationReconciliation] = []
        let bySubmission = Dictionary(grouping: stored, by: { $0.fields.sourceRecordID! })
        // MyEBirdData is always the account's complete download, so a checklist it no longer has was merged or deleted on eBird.
        for (submission, entries) in bySubmission {
            guard let listed = incoming[submission] else {
                result += entries.map {
                    ObservationReconciliation(observationID: $0.id, revision: $0.revision, kind: .withdrawn, submissionID: submission, observedOn: $0.fields.observedOn,
                        oldName: $0.fields.originalScientificName ?? "未鉴定", newName: nil, rowID: nil, reason: "文件中已无此清单")
                }
                continue
            }
            var missing = entries.filter { !listed.contains($0.fields.sourceItemKey) }
            guard !missing.isEmpty else { continue }
            var fresh = (rows[submission] ?? []).filter { $0.issue == nil && !(storedKeys[submission] ?? []).contains($0.observation!.sourceItemKey) }
            func pair(_ old: Stored, _ row: CSVObservationRow, _ reason: String) {
                missing.removeAll { $0.id == old.id }; fresh.removeAll { $0.id == row.id }
                result.append(ObservationReconciliation(observationID: old.id, revision: old.revision, kind: .renamed, submissionID: submission, observedOn: old.fields.observedOn,
                    oldName: old.fields.originalScientificName ?? "未鉴定", newName: row.observation!.originalScientificName, rowID: row.id, reason: reason))
            }
            func unique(_ reason: String, _ same: (ObservationFields, ObservationFields) -> Bool) {
                for old in missing {
                    let options = fresh.filter { same(old.fields, $0.observation!) }
                    guard options.count == 1, missing.filter({ same($0.fields, options[0].observation!) }).count == 1 else { continue }
                    pair(old, options[0], reason)
                }
            }
            unique("学名相同，来源补充或更换了 Species Code") { EBirdTaxonomyReference.nameKey($0.originalScientificName ?? "") == EBirdTaxonomyReference.nameKey($1.originalScientificName ?? "") }
            unique("同一清单中数量与备注都相同，且唯一") { $0.rawCount == $1.rawCount && $0.description == $1.description }
            if missing.count == 1, fresh.count == 1 { pair(missing[0], fresh[0], "同一清单中仅此一条消失、仅此一条新增") }
            result += missing.map {
                ObservationReconciliation(observationID: $0.id, revision: $0.revision, kind: .withdrawn, submissionID: submission, observedOn: $0.fields.observedOn,
                    oldName: $0.fields.originalScientificName ?? "未鉴定", newName: nil, rowID: nil, reason: "文件中的同一清单已无此条目")
            }
        }
        return result.sorted { ($0.observedOn, $0.submissionID, $0.observationID.uuidString) < ($1.observedOn, $1.submissionID, $1.observationID.uuidString) }
    }

    /// The account's checklists in the library (those with records not withdrawn) against the file's.
    static func comparison(_ file: ObservationImportFile, accountID: UUID, database db: SQLiteConnection) throws -> ObservationAccountComparison {
        guard file.format == .ebirdMyData else { return ObservationAccountComparison() }
        var stored: [String: String] = [:]
        for row in try db.query("""
            SELECT source_record_id,MAX(observed_on) AS day FROM observations
            WHERE source_account_id=? AND source='ebird' AND deleted_at IS NULL GROUP BY source_record_id
            """, [.text(accountID.uuidString)]) { stored[try row.string("source_record_id")] = try row.string("day") }
        let incoming = file.rows.compactMap(\.observation)
        let listed = Set(incoming.compactMap(\.sourceRecordID))
        return ObservationAccountComparison(storedChecklists: stored.count, sharedChecklists: stored.keys.filter(listed.contains).count,
                                            storedLatestDate: stored.values.max(), fileLatestDate: incoming.map(\.observedOn).max())
    }

    private static func identity(_ fields: ObservationFields) -> String { (fields.sourceRecordID ?? "") + "\u{1f}" + fields.sourceItemKey }
}
