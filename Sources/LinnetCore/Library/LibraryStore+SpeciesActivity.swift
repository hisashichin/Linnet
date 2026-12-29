import Foundation

extension LibraryStore {
    /// One evidence snapshot for a batch of species. No assessments, mappings or ledger writes.
    public func speciesActivitySummaries(taxonIDs: Set<UUID>, scope: SpeciesActivityScope = .joint) throws -> [UUID: SpeciesActivitySummary] {
        guard !taxonIDs.isEmpty else { return [:] }
        let db = try connection()
        return try db.readTransaction {
            let (people, query, evidence) = try speciesActivityEvidence(taxonIDs: taxonIDs, scope: scope, database: db)
            let initialized = try Set(db.query("SELECT person_id FROM lifedex_profiles").map { try $0.uuid("person_id") }).intersection(people)
            return Dictionary(uniqueKeysWithValues: taxonIDs.map { id in
                let item = evidence[id] ?? SpeciesActivityEvidence()
                let available = query.taxa[id]?.metadata.deletedAt == nil && query.taxa[id] != nil
                let summary = SpeciesActivitySummary(taxonID: id, scope: scope, personIDs: people.sorted { $0.uuidString < $1.uuidString },
                    observationCount: available ? item.observations.count : nil, personalPhotoCount: available ? item.photos.count : nil,
                    pendingObservationCount: item.pendingObservations.subtracting(item.observations).count,
                    pendingPhotoCount: item.pendingPhotos.subtracting(item.photos).count,
                    reviewReasons: item.reasons.sorted(), status: !available ? .taxonUnavailable : item.reasons.isEmpty ? .complete : .needsReview,
                    initializedPersonIDs: initialized)
                return (id, summary)
            })
        }
    }

    public func speciesActivitySummary(taxonID: UUID, scope: SpeciesActivityScope = .joint) throws -> SpeciesActivitySummary {
        try speciesActivitySummaries(taxonIDs: [taxonID], scope: scope)[taxonID]!
    }

    func speciesActivityEvidence(taxonIDs: Set<UUID>, scope: SpeciesActivityScope, database db: SQLiteConnection) throws -> (Set<UUID>, LifeDexEvidenceQuery, [UUID: SpeciesActivityEvidence]) {
        let available = try ConfigurationRepository.people(db).filter(\.canPrepareLifeDex)
        let members: Set<UUID>
        switch scope {
        case .joint: members = Set(available.map(\.id))
        case .person(let id):
            guard available.contains(where: { $0.id == id }) else { throw LifeDexError.invalidScope }
            members = [id]
        }
        let query = try LifeDexEvidenceQuery(database: db, personIDs: members, taxonIDs: taxonIDs)
        var result = Dictionary(uniqueKeysWithValues: taxonIDs.map { ($0, SpeciesActivityEvidence()) })
        for (key, state) in query.states where members.contains(key.personID) && taxonIDs.contains(key.taxonID) {
            for evidence in state.evidence {
                switch evidence.kind {
                case .observation: result[key.taxonID]!.observations.insert(evidence.recordID)
                case .photo: result[key.taxonID]!.photos.insert(evidence.recordID)
                case .original: break
                }
            }
        }
        // A pending photo can be attributed only through an actual Taxon link, never inferred from an observation.
        let json = String(decoding: try JSONEncoder().encode(taxonIDs.map(\.uuidString).sorted()), as: UTF8.self)
        let photoLinks = try db.query("SELECT photo_id,taxon_id,status FROM photo_taxa WHERE deleted_at IS NULL AND taxon_id IN (SELECT value FROM json_each(?))", [.text(json)])
        for row in photoLinks where try row.string("status") == "candidate" {
            let id = try row.uuid("photo_id"), taxon = try row.uuid("taxon_id")
            guard let photo = query.photos[id], photo.fields.mediaRole == .personal,
                  let owner = photo.fields.photographerPersonID, members.contains(owner) else { continue }
            result[taxon]!.pendingPhotos.insert(id)
            result[taxon]!.reasons.insert("identification_unconfirmed")
        }
        let linksByPhoto = try Dictionary(grouping: photoLinks, by: { try $0.uuid("photo_id") })
        for review in query.reviews where review.personID == nil || members.contains(review.personID!) {
            var targets = review.taxonID.map { Set([$0]) } ?? []
            if targets.isEmpty, review.evidenceKind == .photo, let id = review.recordID {
                let owner = query.photos[id]?.fields.photographerPersonID
                if let owner, !members.contains(owner) { continue }
                targets = try Set((linksByPhoto[id] ?? []).map { try $0.uuid("taxon_id") })
            }
            for taxon in targets.intersection(taxonIDs) {
                result[taxon]!.reasons.insert(review.reason)
                if let id = review.recordID {
                    if review.evidenceKind == .observation { result[taxon]!.pendingObservations.insert(id) }
                    if review.evidenceKind == .photo { result[taxon]!.pendingPhotos.insert(id) }
                }
            }
        }
        let ledger = try db.query("SELECT person_id,taxon_id FROM lifedex_entries WHERE person_id IN (SELECT value FROM json_each(?)) AND taxon_id IN (SELECT value FROM json_each(?))", [
            .text(String(decoding: try JSONEncoder().encode(members.map(\.uuidString).sorted()), as: UTF8.self)), .text(json)])
        for row in ledger {
            let key = try LifeDexOwnerTaxon(personID: row.uuid("person_id"), taxonID: row.uuid("taxon_id"))
            if query.states[key] == nil { result[key.taxonID]!.reasons.insert("no_current_verified_evidence") }
        }
        for taxon in taxonIDs {
            if let reason = query.taxonProblems[taxon] { result[taxon]!.reasons.insert(reason) }
        }
        return (members, query, result)
    }

    /// Qualification used by metric navigation; computed fresh for the current member scope on every browse.
    func speciesActivityRecordIDs(taxonIDs: Set<UUID>?, personID: UUID?, kind: LifeDexEvidenceKind, database db: SQLiteConnection) throws -> Set<UUID> {
        let taxonIDs = try taxonIDs ?? Set(db.query("SELECT id FROM taxa WHERE deleted_at IS NULL").map { try $0.uuid("id") })
        let (_, _, evidence) = try speciesActivityEvidence(taxonIDs: taxonIDs, scope: personID.map(SpeciesActivityScope.person) ?? .joint, database: db)
        return Set(evidence.values.flatMap { kind == .observation ? $0.observations : $0.photos })
    }
}
