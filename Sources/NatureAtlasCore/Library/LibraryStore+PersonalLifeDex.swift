import Foundation

extension LibraryStore {
    /// Explicit provenance review, independent of taxonomy identification. No source records are edited.
    @discardableResult
    public func assessLifeDexEvidence(_ selections: [LifeDexEvidenceSelection], disposition: LifeDexEvidenceDisposition, reason: String, expectedFingerprints: [String: String]? = nil) throws -> [LifeDexEvidenceAssessment] {
        try DataValidation.nonempty(reason, "reviewReason")
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        return try db.transaction {
            var result: [LifeDexEvidenceAssessment] = []
            for selection in selections {
                let fingerprint = try LifeDexEvidenceQuery.sourceFingerprint(selection.kind, id: selection.recordID, database: db)
                if let expectedFingerprints, expectedFingerprints[selection.kind.rawValue + "." + selection.recordID.uuidString] != fingerprint { throw LifeDexError.stalePreview }
                let existing = try db.query("SELECT * FROM lifedex_evidence_assessments WHERE kind=? AND record_id=?", [.text(selection.kind.rawValue), .text(selection.recordID.uuidString)]).first.map(LifeDexEvidenceQuery.assessment)
                let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                if let existing, existing.disposition == disposition && existing.reason == reason && existing.sourceFingerprint == fingerprint {
                    result.append(existing); continue
                }
                let assessment = LifeDexEvidenceAssessment(kind: selection.kind, recordID: selection.recordID, disposition: disposition, sourceFingerprint: fingerprint, reason: reason, assessedAt: RecordTimestamp.encode(Date()), revision: (existing?.revision ?? 0) + 1)
                struct Audit: Encodable { let before: LifeDexEvidenceAssessment?; let after: LifeDexEvidenceAssessment }
                try db.execute("INSERT INTO lifedex_events(id,kind,payload_json,recorded_at) VALUES (?,'assessment',?,?)", [.text(UUID().uuidString), .text(try lifeDexJSON(Audit(before: existing, after: assessment))), .text(assessment.assessedAt)])
                try db.execute("""
                    INSERT INTO lifedex_evidence_assessments(kind,record_id,disposition,source_fingerprint,reason,assessed_at,revision) VALUES (?,?,?,?,?,?,?)
                    ON CONFLICT(kind,record_id) DO UPDATE SET disposition=excluded.disposition,source_fingerprint=excluded.source_fingerprint,
                        reason=excluded.reason,assessed_at=excluded.assessed_at,revision=excluded.revision
                    """, [.text(selection.kind.rawValue), .text(selection.recordID.uuidString), .text(disposition.rawValue), .text(fingerprint), .text(reason), .text(assessment.assessedAt), .integer(assessment.revision)])
                result.append(assessment)
            }
            return result
        }
    }

    /// Dry run only: projected numbers are not reservations or permanent assignments.
    public func previewPersonalLifeDex(personIDs: [UUID]) throws -> LifeDexPreview {
        let db = try connection()
        return try db.readTransaction {
            let preview = try buildLifeDexPreview(personIDs: personIDs, database: db)
            if lifeDexPreviews.count >= 8 { lifeDexPreviews.removeAll() }
            lifeDexPreviews[preview.id] = PreparedLifeDexPreview(preview: preview, fingerprint: try LifeDexEvidenceQuery.fingerprint(db))
            return preview
        }
    }

    /// Applies a previewed plan. The app calls it through `autoAdmitLifeDex` whenever the library is refreshed.
    public func applyPersonalLifeDex(previewID: UUID) throws -> LifeDexApplyReceipt {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        return try db.transaction {
            if let existing = try personalLifeDexReceipt(previewID: previewID) {
                var receipt = existing; receipt.wasAlreadyApplied = true; return receipt
            }
            guard let prepared = lifeDexPreviews[previewID], prepared.preview.libraryID == manifest.libraryID,
                  try prepared.fingerprint == LifeDexEvidenceQuery.fingerprint(db) else { throw LifeDexError.stalePreview }
            let preview = prepared.preview, now = RecordTimestamp.encode(Date())
            let receipt = LifeDexApplyReceipt(preview: preview, appliedAt: now)
            try db.execute("INSERT INTO lifedex_runs(id,library_id,input_fingerprint,policy_version,plan_json,receipt_json,applied_at) VALUES (?,?,?,?,?,?,?)",
                [.text(preview.id.uuidString), .text(manifest.libraryID.uuidString), .text(prepared.fingerprint), .text(preview.policyVersion), .text(try lifeDexJSON(preview)), .text(try lifeDexJSON(receipt)), .text(now)])
            for person in preview.people where person.isInitialization {
                try db.execute("INSERT INTO lifedex_profiles(person_id,next_number,initialized_at,policy_version) VALUES (?,1,?,?)", [.text(person.person.id.uuidString), .text(now), .text(preview.policyVersion)])
            }
            for entry in preview.entries {
                let stateJSON = try lifeDexJSON(entry.state)
                if entry.isNew {
                    try db.execute("INSERT INTO lifedex_entries(id,person_id,taxon_id,permanent_number,awarded_run_id,award_json,state_json,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)",
                        [.text(entry.id.uuidString), .text(entry.personID.uuidString), .text(entry.taxonID.uuidString), .integer(Int64(entry.permanentNumber)), .text(preview.id.uuidString), .text(stateJSON), .text(stateJSON), .text(now), .text(now)])
                } else {
                    let old = try db.query("SELECT state_json FROM lifedex_entries WHERE id=?", [.text(entry.id.uuidString)]).first!
                    let saved = try JSONDecoder().decode(LifeDexState.self, from: Data(old.string("state_json").utf8))
                    if saved != entry.state {
                        try db.execute("UPDATE lifedex_entries SET state_json=?,updated_at=?,revision=revision+1 WHERE id=?", [.text(stateJSON), .text(now), .text(entry.id.uuidString)])
                    }
                }
            }
            for person in preview.people {
                let next = try db.query("SELECT next_number FROM lifedex_profiles WHERE person_id=?", [.text(person.person.id.uuidString)]).first!.integer("next_number")
                guard next == person.nextNumberAfter else { throw LifeDexError.corruptSequence }
            }
            return receipt
        }
    }

    /// Automatic admission: a member's own evidence that waits only for its provenance to be confirmed (their eBird
    /// records, their confirmed photos) is confirmed, and new species get the next numbers in date order, or keep the
    /// number of the species they were re-identified from (`carryOverReidentifiedSpecies`). Evidence with
    /// any other question (no date, identification not confirmed, test data, a taxonomy split) is left for review.
    /// Nothing happens for a member without new or changed species, so a new member is not enrolled empty.
    @discardableResult
    public func autoAdmitLifeDex(personIDs: [UUID]) throws -> LifeDexApplyReceipt? {
        let people = Set(personIDs)
        guard !people.isEmpty, !isImportingPhotos else { return nil }
        let records = try lifeDexReviewRecords(personIDs: personIDs)
        let waiting = records.filter { record in
            record.canConfirmProvenance && record.owners.contains { people.contains($0.id) } &&
                (record.assessment?.disposition != .verified || record.assessment?.sourceFingerprint != record.sourceFingerprint)
        }
        if !waiting.isEmpty { try assessLifeDexEvidence(waiting.map(\.selection), disposition: .verified, reason: "自动收录：本人的观察记录或已确认的照片") }
        // A sighting eBird re-identified keeps its number under the new name; then the rest are numbered.
        let gaining = try previewPersonalLifeDex(personIDs: personIDs).people.filter { $0.newEntries > 0 && !$0.isInitialization }.map(\.person.id)
        if !gaining.isEmpty { try carryOverReidentifiedSpecies(personIDs: Set(gaining)) }
        // Only members with something new take part, so the others are not enrolled by someone else's species.
        let changed = try previewPersonalLifeDex(personIDs: personIDs).people.filter { $0.newEntries > 0 || $0.updatedEntries > 0 }.map(\.person.id)
        guard !changed.isEmpty else { return nil }
        let preview = try previewPersonalLifeDex(personIDs: changed)
        return try applyPersonalLifeDex(previewID: preview.id)
    }

    public func personalLifeDexReceipt(previewID: UUID) throws -> LifeDexApplyReceipt? {
        guard let row = try connection().query("SELECT receipt_json FROM lifedex_runs WHERE id=?", [.text(previewID.uuidString)]).first else { return nil }
        return try JSONDecoder().decode(LifeDexApplyReceipt.self, from: Data(row.string("receipt_json").utf8))
    }

    public func personalLifeDex(personID: UUID, limit: Int = 200, offset: Int = 0) throws -> PersonalLifeDexPage {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        return try db.readTransaction {
            let query = try LifeDexEvidenceQuery(database: db, personIDs: [personID])
            guard query.people[personID] != nil else { throw LifeDexError.invalidScope }
            let profile = try db.query("SELECT next_number FROM lifedex_profiles WHERE person_id=?", [.text(personID.uuidString)]).first
            let rows = try db.query("SELECT * FROM lifedex_entries WHERE person_id=? ORDER BY permanent_number", [.text(personID.uuidString)])
            let page = rows.dropFirst(offset).prefix(limit)
            return try PersonalLifeDexPage(personID: personID, isInitialized: profile != nil, entries: page.map { try lifeDexEntry($0, query: query) }, total: rows.count, nextNumber: Int(profile?.integer("next_number") ?? 1))
        }
    }

    public func jointLifeDex(personIDs: [UUID]) throws -> [JointLifeDexEntry] {
        guard !personIDs.isEmpty else { throw LifeDexError.invalidScope }
        let db = try connection()
        return try db.readTransaction {
            let ids = Set(personIDs), query = try LifeDexEvidenceQuery(database: db, personIDs: ids)
            guard ids.allSatisfy({ query.people[$0] != nil }) else { throw LifeDexError.invalidScope }
            return try jointEntries(ids, query: query, database: db)
        }
    }

    /// eBird's species code and the common names written on the person's own checklists, for every species that came from eBird.
    /// The atlas shows these when the library itself has no name in the preferred language.
    public func eBirdTaxonNames() throws -> [UUID: EBirdTaxonNames] {
        var codes: [UUID: String] = [:], names: [UUID: [String]] = [:]
        for row in try connection().query("SELECT taxon_id,source_taxon_id,original_common_name FROM taxon_source_mappings WHERE source='ebird' AND status='confirmed' AND taxon_id IS NOT NULL AND deleted_at IS NULL ORDER BY taxonomy_version,id") {
            let id = try row.uuid("taxon_id")
            if let code = try row.optionalString("source_taxon_id")?.trimmingCharacters(in: .whitespaces), !code.isEmpty { codes[id] = code }
            else if let name = try row.optionalString("original_common_name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty, names[id]?.contains(name) != true { names[id, default: []].append(name) }
        }
        return Dictionary(uniqueKeysWithValues: Set(codes.keys).union(names.keys).map { ($0, EBirdTaxonNames(code: codes[$0], checklistNames: names[$0] ?? [])) })
    }

    public func initializedLifeDexPeople() throws -> Set<UUID> {
        try Set(connection().query("SELECT person_id FROM lifedex_profiles").map { try $0.uuid("person_id") })
    }

    /// The joint list plus everything still waiting, from one consistent read of the evidence.
    public func lifeDexOverview(personIDs: [UUID], reviewPersonIDs: [UUID]) throws -> LifeDexOverview {
        guard !personIDs.isEmpty else { throw LifeDexError.invalidScope }
        let db = try connection()
        return try db.readTransaction {
            let ids = Set(personIDs).union(reviewPersonIDs), query = try LifeDexEvidenceQuery(database: db, personIDs: ids)
            guard ids.allSatisfy({ query.people[$0] != nil }) else { throw LifeDexError.invalidScope }
            let joint = try jointEntries(Set(personIDs), query: query, database: db)
            let numbered = Set(joint.map(\.id))
            let review = Set(reviewPersonIDs)
            // Species with a confirmed record or photo that no one has a number for yet.
            let waiting = Set(query.reviews.filter { $0.reason != "test_taxon" && $0.personID.map(review.contains) == true && $0.recordID != nil }.compactMap(\.taxonID))
                .union(query.states.keys.filter { review.contains($0.personID) }.map(\.taxonID)).subtracting(numbered)
                .filter { query.taxonProblems[$0] != "test_taxon" }
            let preview = review.isEmpty ? [] : try buildLifeDexPreview(personIDs: Array(review), query: query, database: db).reviews
            return LifeDexOverview(joint: joint, waitingTaxonIDs: Set(waiting), reviews: preview,
                initializedPeople: try Set(db.query("SELECT person_id FROM lifedex_profiles").map { try $0.uuid("person_id") }))
        }
    }

    private func jointEntries(_ ids: Set<UUID>, query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> [JointLifeDexEntry] {
        let rows = try db.query("SELECT * FROM lifedex_entries ORDER BY person_id,permanent_number").filter { try ids.contains($0.uuid("person_id")) }
        let entries = try rows.map { try lifeDexEntry($0, query: query) }
        return Dictionary(grouping: entries, by: { $0.taxon.id }).values.map { group in
            JointLifeDexEntry(taxon: group[0].taxon, personalEntries: group.sorted { $0.owner.id.uuidString < $1.owner.id.uuidString })
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    public func personalLifeDexReviews(personIDs: [UUID]) throws -> [LifeDexReviewItem] {
        let db = try connection()
        return try db.readTransaction { try buildLifeDexPreview(personIDs: personIDs, database: db).reviews }
    }

    /// Registers a pending concept review. Does not mutate Taxa, assignments or permanent numbers.
    @discardableResult
    public func recordLifeDexConceptChange(kind: LifeDexConceptChangeKind, from: [UUID], to: [UUID], reason: String) throws -> LifeDexConceptChange {
        try DataValidation.nonempty(reason, "reviewReason")
        let from = Set(from), to = Set(to)
        guard from.isDisjoint(with: to), (kind == .split ? from.count == 1 && to.count >= 2 : from.count >= 2 && to.count == 1) else { throw LifeDexError.invalidConceptChange }
        let db = try connection()
        return try db.transaction {
            for id in from.union(to) { _ = try ArchiveRepository.record(TaxonFields.self, id: id, in: db) }
            let changes = try LifeDexEvidenceQuery.conceptChanges(db)
            if let existing = changes.first(where: { $0.kind == kind && Set($0.fromTaxonIDs) == from && Set($0.toTaxonIDs) == to && $0.reason == reason }) { return existing }
            let change = LifeDexConceptChange(id: UUID(), kind: kind, fromTaxonIDs: from.sorted { $0.uuidString < $1.uuidString }, toTaxonIDs: to.sorted { $0.uuidString < $1.uuidString }, reason: reason, recordedAt: RecordTimestamp.encode(Date()))
            try db.execute("INSERT INTO lifedex_events(id,kind,payload_json,recorded_at) VALUES (?,?,?,?)", [.text(change.id.uuidString), .text(kind.rawValue), .text(try lifeDexJSON(change)), .text(change.recordedAt)])
            return change
        }
    }

    public func lifeDexConceptChanges() throws -> [LifeDexConceptChange] { try LifeDexEvidenceQuery.conceptChanges(connection()) }

    private func buildLifeDexPreview(personIDs: [UUID], database db: SQLiteConnection) throws -> LifeDexPreview {
        guard !personIDs.isEmpty else { throw LifeDexError.invalidScope }
        return try buildLifeDexPreview(personIDs: personIDs, query: LifeDexEvidenceQuery(database: db, personIDs: Set(personIDs)), database: db)
    }

    private func buildLifeDexPreview(personIDs: [UUID], query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> LifeDexPreview {
        let ids = Set(personIDs)
        var people: [LifeDexPersonPreview] = [], proposals: [LifeDexEntryProposal] = []
        var reviews = query.reviews.filter { $0.personID.map(ids.contains) ?? true }
        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let person = query.people[id], person.isActive, !LifeDexEvidenceQuery.isTestLabel(person.displayName) else { throw LifeDexError.invalidScope }
            let profile = try db.query("SELECT * FROM lifedex_profiles WHERE person_id=?", [.text(id.uuidString)]).first
            let rows = try db.query("SELECT * FROM lifedex_entries WHERE person_id=? ORDER BY permanent_number", [.text(id.uuidString)])
            let next = try Int(profile?.integer("next_number") ?? 1)
            guard next == rows.count + 1, try rows.last.map({ Int(try $0.integer("permanent_number")) }) ?? 0 == rows.count else { throw LifeDexError.corruptSequence }
            var seen = Set<UUID>(), changed = 0
            for row in rows {
                let taxon = try row.uuid("taxon_id"), state = query.state(personID: id, taxonID: taxon)
                let saved = try JSONDecoder().decode(LifeDexState.self, from: Data(row.string("state_json").utf8))
                if state != saved { changed += 1 }
                seen.insert(taxon)
                proposals.append(try LifeDexEntryProposal(id: row.uuid("id"), personID: id, taxonID: taxon, permanentNumber: Int(row.integer("permanent_number")), isNew: false, state: state))
                for reason in state.reviewReasons {
                    reviews.append(LifeDexReviewItem(personID: id, taxonID: taxon, evidenceKind: nil, recordID: nil, reason: reason))
                }
            }
            let candidates = query.states.filter { $0.key.personID == id && !seen.contains($0.key.taxonID) && $0.value.canAllocateNumber }
                .sorted { a, b in (a.value.discovery!.firstKnownOn, a.key.taxonID.uuidString) < (b.value.discovery!.firstKnownOn, b.key.taxonID.uuidString) }
            guard next <= Int.max - candidates.count - 1 else { throw LifeDexError.corruptSequence }
            for (index, candidate) in candidates.enumerated() {
                proposals.append(LifeDexEntryProposal(id: UUID(), personID: id, taxonID: candidate.key.taxonID, permanentNumber: next + index, isNew: true, state: candidate.value))
            }
            people.append(LifeDexPersonPreview(person: person, isInitialization: profile == nil, nextNumberBefore: next, nextNumberAfter: next + candidates.count, newEntries: candidates.count, updatedEntries: changed))
        }
        let uniqueReviews = Dictionary(grouping: reviews, by: \.id).sorted { $0.key < $1.key }.compactMap { $0.value.first }
        return LifeDexPreview(id: UUID(), libraryID: manifest.libraryID, policyVersion: "personal-lifedex-v1-local-day", createdAt: RecordTimestamp.encode(Date()), people: people, entries: proposals, reviews: uniqueReviews)
    }

    private func lifeDexEntry(_ row: SQLiteRow, query: LifeDexEvidenceQuery) throws -> PersonalLifeDexEntry {
        let personID = try row.uuid("person_id"), taxonID = try row.uuid("taxon_id")
        guard let person = query.people[personID], let taxon = query.taxa[taxonID] else { throw LifeDexError.invalidScope }
        let state = query.state(personID: personID, taxonID: taxonID)
        let award = try JSONDecoder().decode(LifeDexState.self, from: Data(row.string("award_json").utf8))
        return try PersonalLifeDexEntry(id: row.uuid("id"), owner: person, taxon: taxon, permanentNumber: Int(row.integer("permanent_number")), awardedDiscovery: award.discovery, state: state,
            representativePhoto: state.representativePhotoID.flatMap { query.photos[$0] }, lastCommittedState: JSONDecoder().decode(LifeDexState.self, from: Data(row.string("state_json").utf8)))
    }

    private func lifeDexJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

public struct EBirdTaxonNames: Equatable, Sendable {
    /// The newest eBird species code mapped to the species.
    public let code: String?
    /// Names as they appear on imported checklists, in the language the person exported them in.
    public let checklistNames: [String]
    public init(code: String?, checklistNames: [String]) { self.code = code; self.checklistNames = checklistNames }
}
