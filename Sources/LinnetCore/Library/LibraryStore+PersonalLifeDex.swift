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
        return try db.readTransaction { try keepLifeDexPreview(buildLifeDexPreview(personIDs: personIDs, database: db), fingerprint: LifeDexEvidenceQuery.fingerprint(db), database: db) }
    }
    private func keepLifeDexPreview(_ preview: LifeDexPreview, fingerprint: String?, database db: SQLiteConnection) throws -> LifeDexPreview {
        if lifeDexPreviews.count >= 8 { lifeDexPreviews.removeAll() }
        lifeDexPreviews[preview.id] = PreparedLifeDexPreview(preview: preview, fingerprint: fingerprint, state: try databaseState(db))
        return preview
    }
    /// Two of these alike: nothing in the database has changed in between, through this connection or another.
    private func databaseState(_ db: SQLiteConnection) throws -> DatabaseState {
        DatabaseState(changes: db.totalChanges, version: try db.query("PRAGMA data_version").first?.integer("data_version") ?? 0)
    }

    /// Applies a previewed plan. The app calls it through `autoAdmitLifeDex` whenever the library is refreshed.
    public func applyPersonalLifeDex(previewID: UUID) throws -> LifeDexApplyReceipt {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        return try db.transaction {
            if let existing = try personalLifeDexReceipt(previewID: previewID) {
                var receipt = existing; receipt.wasAlreadyApplied = true; return receipt
            }
            // The fingerprint reads every record: only when something was written since is it worth comparing again.
            guard let prepared = lifeDexPreviews[previewID], prepared.preview.libraryID == manifest.libraryID,
                  try prepared.state == databaseState(db) || prepared.fingerprint.map({ try $0 == LifeDexEvidenceQuery.fingerprint(db) }) == true else { throw LifeDexError.stalePreview }
            let preview = prepared.preview, now = RecordTimestamp.encode(Date())
            let receipt = LifeDexApplyReceipt(preview: preview, appliedAt: now)
            let changed = try preview.entries.filter { entry in
                guard !entry.isNew else { return true }
                let old = try db.query("SELECT state_json FROM lifedex_entries WHERE id=?", [.text(entry.id.uuidString)]).first!
                return try JSONDecoder().decode(LifeDexState.self, from: Data(old.string("state_json").utf8)) != entry.state
            }
            // The run keeps what it changed. The whole atlas was written with each of them, twice: with 600 species every
            // photo identified left 6.5 MB behind, in the library and in each backup of it.
            let kept = preview.keeping(changed)
            try db.execute("INSERT INTO lifedex_runs(id,library_id,input_fingerprint,policy_version,plan_json,receipt_json,applied_at) VALUES (?,?,?,?,?,?,?)",
                [.text(preview.id.uuidString), .text(manifest.libraryID.uuidString), .text(prepared.fingerprint ?? ImportCanonical.hash(Data(kept.entries.flatMap { $0.state.evidence.map(\.sourceFingerprint) }.joined().utf8))), .text(preview.policyVersion), .text(try lifeDexJSON(kept)), .text(try lifeDexJSON(LifeDexApplyReceipt(preview: kept, appliedAt: now))), .text(now)])
            for person in preview.people where person.isInitialization {
                try db.execute("INSERT INTO lifedex_profiles(person_id,next_number,initialized_at,policy_version) VALUES (?,1,?,?)", [.text(person.person.id.uuidString), .text(now), .text(preview.policyVersion)])
            }
            for entry in changed {
                let stateJSON = try lifeDexJSON(entry.state)
                if entry.isNew {
                    try db.execute("INSERT INTO lifedex_entries(id,person_id,taxon_id,permanent_number,awarded_run_id,award_json,state_json,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)",
                        [.text(entry.id.uuidString), .text(entry.personID.uuidString), .text(entry.taxonID.uuidString), .integer(Int64(entry.permanentNumber)), .text(preview.id.uuidString), .text(stateJSON), .text(stateJSON), .text(now), .text(now)])
                } else {
                    try db.execute("UPDATE lifedex_entries SET state_json=?,updated_at=?,revision=revision+1 WHERE id=?", [.text(stateJSON), .text(now), .text(entry.id.uuidString)])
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
    /// records, their confirmed photos) is confirmed, and new species join the atlas; their numbers are the order they were
    /// first seen in (`lifeDexNumbers`), whenever they joined. Evidence with
    /// any other question (no date, identification not confirmed, test data, a taxonomy split) is left for review.
    /// Nothing happens for a member without new or changed species, so a new member is not enrolled empty.
    @discardableResult
    public func autoAdmitLifeDex(personIDs: [UUID]) throws -> LifeDexApplyReceipt? {
        let people = Set(personIDs)
        guard !people.isEmpty, !isImportingPhotos else { return nil }
        // Run after every change in the library. Each step asks for the evidence as it is then; only what changed since the
        // step before is read again (`lifeDexEvidence`).
        let db = try connection()
        let waiting = try db.readTransaction { try lifeDexEvidence(people, database: db).unverified }
        if !waiting.isEmpty { try assessLifeDexEvidence(waiting, disposition: .verified, reason: L("自动收录：本人的观察记录或已确认的照片")) }
        let planned = try db.readTransaction { try buildLifeDexPreview(personIDs: personIDs, query: lifeDexEvidence(people, database: db), database: db).people }
        // Only members with something new take part, so the others are not enrolled by someone else's species.
        let changed = planned.filter { $0.newEntries > 0 || $0.updatedEntries > 0 }.map(\.person.id)
        guard !changed.isEmpty else { return nil }
        // Applied before anything else can be written through this connection, so no fingerprint of the whole library is needed.
        let preview = try db.readTransaction { try keepLifeDexPreview(buildLifeDexPreview(personIDs: changed, query: lifeDexEvidence(people, database: db), database: db), fingerprint: nil, database: db) }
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
            let enrolled = try !db.query("SELECT 1 FROM lifedex_profiles WHERE person_id=?", [.text(personID.uuidString)]).isEmpty
            let rows = try lifeDexRows([personID], query: query, database: db).sorted { $0.number < $1.number }
            return try PersonalLifeDexPage(personID: personID, isInitialized: enrolled, entries: rows.dropFirst(offset).prefix(limit).map { try lifeDexEntry($0.row, number: $0.number, query: query) }, total: rows.count)
        }
    }

    /// The numbers as they stand now: a person's species in the order they were first seen, as eBird's life list has them
    ///. By day, then the
    /// earliest time that day, then eBird's own order. A sighting of long ago entered later moves those after it by one.
    /// A species with no record or photo left is out of the count; one whose records only wait for an answer (a file not
    /// found, a date in doubt) keeps the place it joined with.
    private func lifeDexNumbers(_ people: Set<UUID>, query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> [LifeDexOwnerTaxon: Int] {
        var numbers: [LifeDexOwnerTaxon: Int] = [:]
        for person in people {
            let seen = try db.query("SELECT taxon_id,award_json FROM lifedex_entries WHERE person_id=?", [.text(person.uuidString)]).compactMap { row -> (key: LifeDexOwnerTaxon, place: (String, String, Double, String, String))? in
                let taxon = try row.uuid("taxon_id"), key = LifeDexOwnerTaxon(personID: person, taxonID: taxon), state = query.state(personID: person, taxonID: taxon)
                var day = state.discovery?.firstKnownOn
                if day == nil, !state.evidence.isEmpty || state.reviewReasons != ["no_current_verified_evidence"] {
                    day = try JSONDecoder().decode(LifeDexState.self, from: Data(row.string("award_json").utf8)).discovery?.firstKnownOn
                }
                return day.map { (key, ($0, query.firstTimes[key] ?? "99", query.eBirdOrders[taxon] ?? .infinity, query.taxa[taxon]?.fields.scientificName ?? "", taxon.uuidString)) }
            }.sorted { $0.place < $1.place }
            for (index, item) in seen.enumerated() { numbers[item.key] = index + 1 }
        }
        return numbers
    }
    /// The species of these people that count now, each with its number.
    private func lifeDexRows(_ people: Set<UUID>, query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> [(row: SQLiteRow, number: Int)] {
        let numbers = try lifeDexNumbers(people, query: query, database: db)
        return try db.query("SELECT * FROM lifedex_entries ORDER BY person_id,permanent_number").compactMap { row in
            try numbers[LifeDexOwnerTaxon(personID: row.uuid("person_id"), taxonID: row.uuid("taxon_id"))].map { (row, $0) }
        }
    }

    public func jointLifeDex(personIDs: [UUID]) throws -> [JointLifeDexEntry] {
        guard !personIDs.isEmpty else { throw LifeDexError.invalidScope }
        let db = try connection()
        return try db.readTransaction {
            let ids = Set(personIDs), query = try lifeDexEvidence(ids, database: db)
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

    /// Every record and photo these members' atlases rest on. Every change in the library asks for them several times, for
    /// what is new and then for the atlas, and with 16,000 of them a whole reading takes 1.6 seconds. So the last reading is
    /// kept, and brought up to date with the rows changed since (`LifeDexEvidenceQuery.follow`). It is read from the start
    /// again when another connection has written, when SQLite counts a change that was not reported, or when a change reaches
    /// further than single records.
    func lifeDexEvidence(_ people: Set<UUID>, database db: SQLiteConnection) throws -> LifeDexEvidenceQuery {
        // What is written in an open transaction may still be taken back: never kept.
        guard !db.isWriting else { return try LifeDexEvidenceQuery(database: db, personIDs: people) }
        if db.log.tables.isEmpty { db.log.tables = LifeDexEvidenceQuery.tables }
        let version = try databaseState(db).version, now = (log: db.log.last, total: db.totalChanges)
        lifeDexEvidenceReads.removeAll { $0.database !== db || $0.version != version }
        // Taken out while it changes, so that it is changed in place rather than copied.
        if let index = lifeDexEvidenceReads.firstIndex(where: { $0.people == people }) {
            var read = lifeDexEvidenceReads.remove(at: index)
            if now.log - read.log == now.total - read.total, let changes = db.log.since(read.log), try read.query.follow(changes, database: db) {
                read.log = now.log; read.total = now.total; read.followed += 1
                return keep(read, db)
            }
        }
        return try keep(LifeDexEvidenceRead(database: db, people: people, version: version, log: now.log, total: now.total, query: LifeDexEvidenceQuery(database: db, personIDs: people)), db)
    }
    private func keep(_ read: LifeDexEvidenceRead, _ db: SQLiteConnection) -> LifeDexEvidenceQuery {
        lifeDexEvidenceReads.insert(read, at: 0)
        // The library's page and its members' atlases ask for two sets at most.
        if lifeDexEvidenceReads.count > 2 { lifeDexEvidenceReads.removeLast() }
        db.log.forget(through: lifeDexEvidenceReads.map(\.log).min() ?? read.log)
        return read.query
    }

    public func initializedLifeDexPeople() throws -> Set<UUID> {
        try Set(connection().query("SELECT person_id FROM lifedex_profiles").map { try $0.uuid("person_id") })
    }

    /// The joint list, and what is left to ask about each of these members, from one consistent read of the evidence.
    public func lifeDexOverview(personIDs: [UUID], reviewPersonIDs: [UUID]) throws -> LifeDexOverview {
        guard !personIDs.isEmpty else { throw LifeDexError.invalidScope }
        let db = try connection()
        return try db.readTransaction {
            let ids = Set(personIDs).union(reviewPersonIDs), query = try lifeDexEvidence(ids, database: db)
            guard ids.allSatisfy({ query.people[$0] != nil }) else { throw LifeDexError.invalidScope }
            return try LifeDexOverview(joint: jointEntries(Set(personIDs), query: query, database: db), questions: lifeDexQuestions(Set(reviewPersonIDs), query: query, database: db),
                initializedPeople: Set(db.query("SELECT person_id FROM lifedex_profiles").map { try $0.uuid("person_id") }))
        }
    }

    /// The species without a number first, then by number.
    private func lifeDexQuestions(_ people: Set<UUID>, query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> [LifeDexQuestion] {
        let numbers = try lifeDexNumbers(people, query: query, database: db)
        let reviews = Dictionary(grouping: query.reviews.filter { $0.recordID != nil && $0.personID != nil && $0.taxonID != nil }) { LifeDexOwnerTaxon(personID: $0.personID!, taxonID: $0.taxonID!) }
        let species = Set(numbers.keys).union(reviews.keys).filter { people.contains($0.personID) }
        return species.compactMap { key -> LifeDexQuestion? in
            guard let taxon = query.taxa[key.taxonID], let (kind, photo) = query.question(key, reviews: reviews[key] ?? [], numbered: numbers[key] != nil) else { return nil }
            // The place it keeps is not a number to show: nothing of it counts now.
            return LifeDexQuestion(personID: key.personID, taxon: taxon, number: query.states[key]?.discovery == nil ? nil : numbers[key], kind: kind, photoID: photo)
        }.sorted { ($0.number ?? 0, $0.taxon.fields.scientificName, $0.id) < ($1.number ?? 0, $1.taxon.fields.scientificName, $1.id) }
    }

    private func jointEntries(_ ids: Set<UUID>, query: LifeDexEvidenceQuery, database db: SQLiteConnection) throws -> [JointLifeDexEntry] {
        let entries = try lifeDexRows(ids, query: query, database: db).map { try lifeDexEntry($0.row, number: $0.number, query: query) }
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

    private func lifeDexEntry(_ row: SQLiteRow, number: Int, query: LifeDexEvidenceQuery) throws -> PersonalLifeDexEntry {
        let personID = try row.uuid("person_id"), taxonID = try row.uuid("taxon_id")
        guard let person = query.people[personID], let taxon = query.taxa[taxonID] else { throw LifeDexError.invalidScope }
        let state = query.state(personID: personID, taxonID: taxonID)
        let award = try JSONDecoder().decode(LifeDexState.self, from: Data(row.string("award_json").utf8))
        return try PersonalLifeDexEntry(id: row.uuid("id"), owner: person, taxon: taxon, number: number, awardedDiscovery: award.discovery, state: state,
            representativePhoto: state.representativePhotoID.flatMap { query.photos[$0] }, equalPhotos: query.equalPhotos(personID: personID, taxonID: taxonID), lastCommittedState: JSONDecoder().decode(LifeDexState.self, from: Data(row.string("state_json").utf8)))
    }

    private func lifeDexJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

/// The evidence of some members, and up to where in the connection's changes it goes.
struct LifeDexEvidenceRead {
    weak var database: SQLiteConnection?
    let people: Set<UUID>
    /// Another connection's writes show here.
    let version: Int64
    /// The last change reported, and SQLite's own count of them then.
    var log: Int64
    var total: Int64
    var query: LifeDexEvidenceQuery
    /// How often it was brought up to date since it was read whole.
    var followed = 0
}

public struct EBirdTaxonNames: Equatable, Sendable {
    /// The newest eBird species code mapped to the species.
    public let code: String?
    /// Names as they appear on imported checklists, in the language the person exported them in.
    public let checklistNames: [String]
    public init(code: String?, checklistNames: [String]) { self.code = code; self.checklistNames = checklistNames }
}
