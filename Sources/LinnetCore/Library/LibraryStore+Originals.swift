import Foundation

/// How an original is recognized again after its folder moved: whose it is, its name and when it was taken.
public struct OriginalIdentity: Hashable, Codable, Sendable {
    public let stem: String
    public let capturedAt: String
    public let subsecond: String
    public init?(_ photo: OriginalPhoto) {
        guard let time = photo.capturedAt, time.count == 19, !photo.stem.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        self.init(stem: photo.stem, capturedAt: time, subsecond: photo.subsecond ?? "")
    }
    init(stem: String, capturedAt: String, subsecond: String) {
        self.stem = stem.lowercased(); self.capturedAt = capturedAt; self.subsecond = Self.fraction(subsecond)
    }
    /// "78", "780" and " 78 " are the same fraction of a second.
    static func fraction(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("0") { value.removeLast() }
        return value
    }

    /// Whether a work named `name` is an export of the original named `stem`, both taken by one person in the same second.
    /// It is under the original's own name, unless the two say different parts of that second; and under a longer name
    /// that holds the original's whole (`DSC_0182-2`, `DSC_0182-Enhanced-NR`, `20261119_DSC_0182`; not `DSC_01820`) when
    /// both say the same part of it, which no other frame of a burst does.
    static func isWork(named name: String, fraction a: String, of stem: String, fraction b: String) -> Bool {
        let a = fraction(a), b = fraction(b)
        guard a.isEmpty || b.isEmpty || a == b else { return false }
        if name.caseInsensitiveCompare(stem) == .orderedSame { return true }
        guard !a.isEmpty, a == b, stem.count >= 4 else { return false }
        /// A letter or digit of the kind camera names are made of, which would make it another name; a Chinese word beside it does not.
        func continues(_ character: Character?) -> Bool { character.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
        var from = name.startIndex
        while let found = name.range(of: stem, options: .caseInsensitive, range: from..<name.endIndex) {
            let before = found.lowerBound == name.startIndex ? nil : name[name.index(before: found.lowerBound)]
            let after = found.upperBound == name.endIndex ? nil : name[found.upperBound]
            if !continues(before), !continues(after) { return true }
            from = name.index(after: found.lowerBound)
        }
        return false
    }
}

public enum OriginalChoice: Equatable, Sendable {
    case taxon(UUID)
    case label(BirdSpeciesLabel)
    case notBird
}

/// An original confirmed as a species: which member's, which species, its path under that member's originals folder.
public struct ConfirmedOriginal: Equatable, Sendable {
    public let originalID: UUID
    public let personID: UUID
    public let taxonID: UUID
    public let path: String
    public let capturedAt: String
    public init(originalID: UUID, personID: UUID, taxonID: UUID, path: String, capturedAt: String) {
        self.originalID = originalID; self.personID = personID; self.taxonID = taxonID; self.path = path; self.capturedAt = capturedAt
    }

    /// The one to show for a species: the highest Lightroom star (a rejected one, -1, never), then the best measured
    /// photo of the bird (the auto-rating score, when the outing was looked at), then the one the model was surest of,
    /// then the latest taken. `rating` gives each original's star, nil when it has none; `exists` says whether its file
    /// is there now.
    public static func cover(_ candidates: [ConfirmedOriginal], rating: (ConfirmedOriginal) -> Int?, quality: (ConfirmedOriginal) -> Double? = { _ in nil },
                             confidence: (ConfirmedOriginal) -> Double? = { _ in nil }, exists: (ConfirmedOriginal) -> Bool) -> ConfirmedOriginal? {
        ranked(candidates, rating: rating, quality: quality, confidence: confidence, exists: exists).first
    }

    /// The candidates in the order `cover` prefers them, rejected and missing files left out.
    public static func ranked(_ candidates: [ConfirmedOriginal], rating: (ConfirmedOriginal) -> Int?, quality: (ConfirmedOriginal) -> Double? = { _ in nil },
                              confidence: (ConfirmedOriginal) -> Double? = { _ in nil }, exists: (ConfirmedOriginal) -> Bool) -> [ConfirmedOriginal] {
        candidates.compactMap { original -> (original: ConfirmedOriginal, rank: [Double])? in
            let star = rating(original) ?? 0, score = quality(original)
            guard star >= 0, exists(original) else { return nil }
            return (original, [Double(star), score == nil ? 0 : 1, score ?? 0, confidence(original) ?? 0])
        }.sorted { b, a in
            a.rank != b.rank ? a.rank.lexicographicallyPrecedes(b.rank) : (a.original.capturedAt, b.original.path) < (b.original.capturedAt, a.original.path)
        }.map(\.original)
    }
}

public struct OriginalSuggestion: Equatable, Sendable {
    public let code: String
    public let score: Double
    public init(code: String, score: Double) { self.code = code; self.score = score }
}

public struct OriginalDecision: Equatable, Sendable {
    public let taxonID: UUID?
    public let taxon: TaxonFields?
    public let ebirdCode: String?
    public let batchID: UUID
    public let decidedAt: String
    public var isBird: Bool { taxonID != nil }
}

public struct OriginalDecisionReceipt: Equatable, Sendable {
    public let batchID: UUID
    public let count: Int
    public let taxonID: UUID?
    /// Finished works whose species now follows this decision.
    public let worksUpdated: Int
}

public enum OriginalDecisionError: Error, LocalizedError, Equatable, Sendable {
    case noPhotos, missingTime, missingReference, taxonomyChanged(String), ambiguousSpecies(String), stale
    public var errorDescription: String? {
        switch self {
        case .noPhotos: L("没有可以确认的照片。")
        case .missingTime: L("部分照片缺少拍摄时间，无法保存鉴定结果。")
        case .missingReference: L("尚无 eBird 分类表，无法新增物种。请先在“设置 › 物种资料”中检查更新。")
        case .taxonomyChanged(let name): L("“\(name)”已在最新分类中拆分、合并或改名，请搜索现用名称。")
        case .ambiguousSpecies(let name): L("资料库中的“\(name)”与 eBird 分类不一致，请先在“名称待对照”中核对。")
        case .stale: L("这些照片已有更新的鉴定，无法撤销此次。")
        }
    }
}

private struct InheritedLink: Codable { var identificationID: UUID; var linkRevision: Int64; var active: Bool }

extension LibraryStore {
    private static let inheritedPrefix = "original.inherited.v1."

    /// One person's judgement for a group of originals. Files, observations and permanent numbers are not touched.
    /// `adding` keeps the species already decided on these originals and adds this one; "not a bird" always replaces.
    public func decideOriginals(_ photos: [OriginalPhoto], personID: UUID, choice: OriginalChoice, adding: Bool = false,
                                suggestions: [String: OriginalSuggestion] = [:], model: String = "") throws -> OriginalDecisionReceipt {
        guard !photos.isEmpty, photos.count <= 5_000 else { throw OriginalDecisionError.noPhotos }
        let identities = photos.map { (OriginalIdentity($0), $0) }
        guard identities.allSatisfy({ $0.0 != nil }) else { throw OriginalDecisionError.missingTime }
        let db = try connection(), batch = UUID(), stamp = RecordTimestamp.encode(Date())
        return try db.transaction {
            guard try ConfigurationRepository.people(db).contains(where: { $0.id == personID }) else { throw AtlasDataError.recordNotFound }
            let taxonID: UUID?
            switch choice {
            case .notBird: taxonID = nil
            case .taxon(let id):
                let taxon = try ArchiveRepository.record(TaxonFields.self, id: id, in: db)
                guard taxon.fields.rank == .species, taxon.fields.status == .accepted else { throw OriginalDecisionError.ambiguousSpecies(taxon.fields.scientificName) }
                taxonID = id
            case .label(let label): taxonID = try resolveBirdTaxon(label, database: db)
            }
            var originals: [UUID] = [], seen = Set<OriginalIdentity>()
            for (identity, photo) in identities {
                guard let identity, seen.insert(identity).inserted else { continue }
                let original = try registerOriginal(identity, photo: photo, personID: personID, stamp: stamp, database: db)
                if adding, let taxonID {
                    guard try db.query("SELECT 1 FROM original_identifications WHERE original_id=? AND taxon_id=? AND deleted_at IS NULL", [.text(original.uuidString), .text(taxonID.uuidString)]).isEmpty else { continue }
                    try db.execute("UPDATE original_identifications SET deleted_at=?,superseded_by=?,updated_at=?,revision=revision+1 WHERE original_id=? AND deleted_at IS NULL AND taxon_id IS NULL",
                        [.text(stamp), .text(batch.uuidString), .text(stamp), .text(original.uuidString)])
                } else {
                    try db.execute("UPDATE original_identifications SET deleted_at=?,superseded_by=?,updated_at=?,revision=revision+1 WHERE original_id=? AND deleted_at IS NULL",
                        [.text(stamp), .text(batch.uuidString), .text(stamp), .text(original.uuidString)])
                }
                let suggestion = suggestions[photo.id]
                try db.execute("INSERT INTO original_identifications(id,created_at,updated_at,origin_device_id,original_id,kind,taxon_id,batch_id,suggested_code,suggested_score,model) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                    [.text(UUID().uuidString), .text(stamp), .text(stamp), .text(manifest.originDeviceID.uuidString), .text(original.uuidString),
                     .text(taxonID == nil ? "not_bird" : "species"), .optional(taxonID?.uuidString), .text(batch.uuidString),
                     .optional(suggestion?.code), suggestion.map { .real($0.score) } ?? .null, .text(model)])
                originals.append(original)
            }
            var works = 0
            for id in originals { works += try syncInheritance(originalID: id, database: db) }
            return OriginalDecisionReceipt(batchID: batch, count: originals.count, taxonID: taxonID, worksUpdated: works)
        }
    }

    /// Puts back whatever was decided before this batch. Refused once any of its originals was decided again.
    @discardableResult
    public func undoOriginalDecision(batchID: UUID) throws -> Int {
        let db = try connection(), stamp = RecordTimestamp.encode(Date())
        return try db.transaction {
            let rows = try db.query("SELECT original_id,deleted_at FROM original_identifications WHERE batch_id=?", [.text(batchID.uuidString)])
            guard !rows.isEmpty, try rows.allSatisfy({ try $0.optionalString("deleted_at") == nil }) else { throw OriginalDecisionError.stale }
            try db.execute("UPDATE original_identifications SET deleted_at=?,updated_at=?,revision=revision+1 WHERE batch_id=?", [.text(stamp), .text(stamp), .text(batchID.uuidString)])
            try db.execute("UPDATE original_identifications SET deleted_at=NULL,superseded_by=NULL,updated_at=?,revision=revision+1 WHERE superseded_by=?", [.text(stamp), .text(batchID.uuidString)])
            for row in rows { _ = try syncInheritance(originalID: row.uuid("original_id"), database: db) }
            return rows.count
        }
    }

    /// Every species decided on each original, oldest first; "not a bird" stands alone.
    public func originalDecisions(personID: UUID, date: String? = nil) throws -> [OriginalIdentity: [OriginalDecision]] {
        let db = try connection()
        var codes: [UUID: String] = [:]
        for row in try db.query("SELECT taxon_id,source_taxon_id FROM taxon_source_mappings WHERE source='ebird' AND status='confirmed' AND taxon_id IS NOT NULL AND source_taxon_id IS NOT NULL AND deleted_at IS NULL ORDER BY taxonomy_version") {
            codes[try row.uuid("taxon_id")] = try row.string("source_taxon_id")
        }
        var values: [SQLiteValue] = [.text(personID.uuidString)]
        if let date { values.append(.text(date + "%")) }
        var taxa: [UUID: TaxonFields] = [:], result: [OriginalIdentity: [OriginalDecision]] = [:]
        for row in try db.query("""
            SELECT o.stem,o.captured_local,o.subsecond,i.taxon_id,i.batch_id,i.created_at FROM original_identifications i JOIN originals o ON o.id=i.original_id
            WHERE i.deleted_at IS NULL AND o.deleted_at IS NULL AND o.person_id=?\(date == nil ? "" : " AND o.captured_local LIKE ?") ORDER BY i.created_at,i.id
            """, values) {
            let id = try row.optionalUUID("taxon_id")
            if let id, taxa[id] == nil { taxa[id] = try ArchiveRepository.record(TaxonFields.self, id: id, in: db).fields }
            let key = try OriginalIdentity(stem: row.string("stem"), capturedAt: row.string("captured_local"), subsecond: row.string("subsecond"))
            result[key, default: []].append(try OriginalDecision(taxonID: id, taxon: id.flatMap { taxa[$0] }, ebirdCode: id.flatMap { codes[$0] }, batchID: row.uuid("batch_id"), decidedAt: row.string("created_at")))
        }
        return result
    }

    /// The member's originals with something decided for them, a species or that they show no bird: what is left to identify
    /// is everything else. Only their names and times, so that it can be asked of a whole library.
    public func decidedOriginals(personID: UUID) throws -> Set<OriginalIdentity> {
        var result = Set<OriginalIdentity>()
        for row in try connection().query("""
            SELECT o.stem,o.captured_local,o.subsecond FROM originals o WHERE o.deleted_at IS NULL AND o.person_id=?
            AND EXISTS(SELECT 1 FROM original_identifications i WHERE i.original_id=o.id AND i.deleted_at IS NULL)
            """, [.text(personID.uuidString)]) {
            result.insert(try OriginalIdentity(stem: row.string("stem"), capturedAt: row.string("captured_local"), subsecond: row.string("subsecond")))
        }
        return result
    }

    /// Every original confirmed as a species in the identification desk, for the members given: where it was last seen
    /// (relative to the member's originals folder) and when it was taken. The atlas shows one of them for a species
    /// that has no finished photo yet.
    public func confirmedOriginals(personIDs: [UUID], taxonIDs: Set<UUID>? = nil) throws -> [ConfirmedOriginal] {
        guard !personIDs.isEmpty, taxonIDs?.isEmpty != true else { return [] }
        let marks = personIDs.map { _ in "?" }.joined(separator: ",")
        // Of the species asked for alone: with years of originals named, reading them all took a second and a half.
        let species = taxonIDs.map { "AND i.taxon_id IN (" + $0.map { _ in "?" }.joined(separator: ",") + ")" } ?? ""
        return try connection().query("""
            SELECT DISTINCT o.id,o.person_id,i.taxon_id,o.last_path,o.captured_local FROM original_identifications i JOIN originals o ON o.id=i.original_id
            WHERE i.deleted_at IS NULL AND i.kind='species' AND i.taxon_id IS NOT NULL AND o.deleted_at IS NULL AND o.last_path!='' AND o.person_id IN (\(marks)) \(species)
            ORDER BY o.captured_local DESC,o.id
            """, (personIDs + (taxonIDs ?? [])).map { .text($0.uuidString) }).map {
            try ConfirmedOriginal(originalID: $0.uuid("id"), personID: $0.uuid("person_id"), taxonID: $0.uuid("taxon_id"), path: $0.string("last_path"), capturedAt: $0.string("captured_local"))
        }
    }

    // MARK: works

    /// Called inside the import transaction, so a work arrives together with the species decided on its original and the
    /// time that was put right on it.
    func inheritOriginalDecision(photoID: UUID, database db: SQLiteConnection) throws {
        try followOriginalTime(photoID: photoID, database: db)
        guard let photo = try db.query("SELECT * FROM photos WHERE id=? AND deleted_at IS NULL AND media_role='personal'", [.text(photoID.uuidString)]).first else { return }
        for original in try decidedOriginals(of: photo, database: db) { _ = try syncInheritance(originalID: original, database: db) }
    }

    /// Follows the decisions only where the person has not said anything about the work itself.
    /// A work gets every species decided on its original, and loses those no longer decided.
    func syncInheritance(originalID: UUID, database db: SQLiteConnection) throws -> Int {
        guard let original = try db.query("SELECT * FROM originals WHERE id=?", [.text(originalID.uuidString)]).first else { return 0 }
        var wanted: [(taxon: UUID, identification: UUID)] = []
        for row in try db.query("SELECT id,taxon_id FROM original_identifications WHERE original_id=? AND deleted_at IS NULL AND taxon_id IS NOT NULL ORDER BY created_at,id", [.text(originalID.uuidString)]) {
            wanted.append((try row.uuid("taxon_id"), try row.uuid("id")))
        }
        let wantedTaxa = Set(wanted.map(\.taxon))
        let person = try original.uuid("person_id"), stem = try original.string("stem"), time = try original.string("captured_local")
        // Its exports may say the camera's time, or the one it was put right to.
        let key = stem.precomposedStringWithCanonicalMapping.lowercased(), clocks = try correctedOriginals(personID: person).byStem[key]?.filter { $0.time == time }.map(\.camera) ?? []
        let works = try works(of: (stem, [time] + clocks, original.string("subsecond"), original.string("camera")), personID: person, database: db)
        /// The note of a link this rule made and nobody has changed since.
        func managed(_ link: SQLiteRow) throws -> InheritedLink? {
            guard let text = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(Self.inheritedPrefix + link.string("id"))]).first?.string("value"),
                  let note = try? JSONDecoder().decode(InheritedLink.self, from: Data(text.utf8)), note.active, try link.integer("revision") == note.linkRevision else { return nil }
            return note
        }
        var changed = 0
        for photo in works {
            // One found by its name and part of a second alone belongs here only if no other original fits it as well.
            if let said = try photo.optionalString("capture_local"), said != time, !clocks.contains(said), try decidedOriginals(of: photo, database: db) != [originalID] { continue }
            let photoID = try photo.uuid("id"); var touched = false
            for link in try db.query("SELECT * FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL", [.text(photoID.uuidString)]) {
                guard var note = try managed(link), try !wantedTaxa.contains(link.uuid("taxon_id")) else { continue }
                let id = try link.uuid("id"), stamp = RecordTimestamp.encode(Date())
                try db.execute("UPDATE photo_taxa SET deleted_at=?,updated_at=?,revision=revision+1,is_representative=0 WHERE id=?", [.text(stamp), .text(stamp), .text(id.uuidString)])
                note.active = false; note.linkRevision += 1
                try taxonomyMetadata(Self.inheritedPrefix + id.uuidString, value: ImportCanonical.json(note), database: db); touched = true
            }
            let links = try db.query("SELECT * FROM photo_taxa WHERE photo_id=? AND deleted_at IS NULL", [.text(photoID.uuidString)])
            // Any mark the person made on the work keeps every decision away from it: a species of their own, and "not a bird"
            // too, which leaves no species behind to tell by.
            if try !isMarkedNonBird(photoID, database: db), try links.allSatisfy({ try managed($0) != nil }) {
                let present = try Set(links.map { try $0.uuid("taxon_id") })
                for (taxon, identification) in wanted where !present.contains(taxon) {
                    let earlier = try db.query("SELECT id,revision FROM photo_taxa WHERE photo_id=? AND taxon_id=?", [.text(photoID.uuidString), .text(taxon.uuidString)]).first
                    var allowed = earlier == nil
                    if let earlier, let text = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(Self.inheritedPrefix + earlier.string("id"))]).first?.string("value"),
                       let note = try? JSONDecoder().decode(InheritedLink.self, from: Data(text.utf8)) {
                        // Only a link this rule withdrew may come back; one the person removed stays removed.
                        allowed = try !note.active && earlier.integer("revision") == note.linkRevision
                    }
                    guard allowed else { continue }
                    let link = try revivePhotoLink(PhotoTaxonFields(photoID: photoID, taxonID: taxon, status: .confirmed), keys: ["photo_id", "taxon_id"], database: db)
                    let note = InheritedLink(identificationID: identification, linkRevision: link.metadata.revision, active: true)
                    try taxonomyMetadata(Self.inheritedPrefix + link.id.uuidString, value: ImportCanonical.json(note), database: db); touched = true
                }
            }
            if touched {
                var fields = try PhotoFields(row: photo)
                fields.identificationStatus = try photoIdentificationStatus(photoID: photoID, database: db)
                _ = try updateImportedFields(fields, id: photoID, revision: photo.integer("revision"), database: db)
                changed += 1
            }
        }
        return changed
    }

    /// A species a work took from its original, put back by an undo, goes on following the original.
    func keepInheritance(link: UUID, was: Int64, now: Int64, database db: SQLiteConnection) throws {
        guard was != now, let text = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(Self.inheritedPrefix + link.uuidString)]).first?.string("value"),
              var note = try? JSONDecoder().decode(InheritedLink.self, from: Data(text.utf8)), note.active, note.linkRevision == was else { return }
        note.linkRevision = now
        try taxonomyMetadata(Self.inheritedPrefix + link.uuidString, value: ImportCanonical.json(note), database: db)
    }

    // MARK: helpers

    private func registerOriginal(_ identity: OriginalIdentity, photo: OriginalPhoto, personID: UUID, stamp: String, database db: SQLiteConnection) throws -> UUID {
        if let row = try db.query("SELECT id FROM originals WHERE person_id=? AND stem=? AND captured_local=? AND subsecond=?",
                                  [.text(personID.uuidString), .text(photo.stem), .text(identity.capturedAt), .text(identity.subsecond)]).first {
            let id = try row.uuid("id")
            try db.execute("UPDATE originals SET last_path=?,file_size=?,deleted_at=NULL,updated_at=?,revision=revision+1 WHERE id=? AND (last_path!=? OR file_size!=? OR deleted_at IS NOT NULL)",
                [.text(photo.path), .integer(photo.fileSize), .text(stamp), .text(id.uuidString), .text(photo.path), .integer(photo.fileSize)])
            return id
        }
        let id = UUID()
        try db.execute("INSERT INTO originals(id,created_at,updated_at,origin_device_id,person_id,stem,captured_local,subsecond,camera,last_path,file_size) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
            [.text(id.uuidString), .text(stamp), .text(stamp), .text(manifest.originDeviceID.uuidString), .text(personID.uuidString), .text(photo.stem),
             .text(identity.capturedAt), .text(identity.subsecond), .text(photo.camera ?? ""), .text(photo.path), .integer(photo.fileSize)])
        return id
    }

    /// Finds or creates the species for a model class, only where the newest official list still means the same thing.
    /// The library species an identifier class names: the one already mapped to its eBird code or carrying its official
    /// scientific name, else a new accepted species from the newest official table — the same rule the outings desk uses.
    public func birdTaxon(for label: BirdSpeciesLabel) throws -> UUID {
        let db = try connection()
        return try db.transaction { try resolveBirdTaxon(label, database: db) }
    }

    private func resolveBirdTaxon(_ label: BirdSpeciesLabel, database db: SQLiteConnection) throws -> UUID {
        guard let newest = try localEBirdReferences().max(by: { $0.manifest.version.localizedStandardCompare($1.manifest.version) == .orderedAscending }) else { throw OriginalDecisionError.missingReference }
        guard let official = newest.byCode[label.ebirdCode], official.category == "species" else { throw OriginalDecisionError.taxonomyChanged(label.englishName) }
        func concept(_ taxonID: UUID) throws -> Set<String> {
            try Set(db.query("SELECT v.value FROM taxon_source_mappings m JOIN library_metadata v ON v.key='taxonomy.mapping.v1.'||m.id WHERE m.taxon_id=? AND m.source='ebird' AND m.status='confirmed' AND m.deleted_at IS NULL", [.text(taxonID.uuidString)])
                .map { try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data($0.string("value").utf8)).taxon.conceptID })
        }
        func usable(_ id: UUID) throws -> Bool {
            let taxon = try ArchiveRepository.record(TaxonFields.self, id: id, in: db).fields
            return try taxon.rank == .species && taxon.status == .accepted && concept(id).allSatisfy { $0 == official.conceptID }
                && EBirdTaxonomyReference.nameKey(taxon.scientificName) == EBirdTaxonomyReference.nameKey(official.scientificName)
        }
        let mapped = try Set(db.query("SELECT DISTINCT m.taxon_id FROM taxon_source_mappings m JOIN taxa t ON t.id=m.taxon_id AND t.deleted_at IS NULL WHERE m.source='ebird' AND m.source_taxon_id=? AND m.status='confirmed' AND m.deleted_at IS NULL", [.text(official.code)]).map { try $0.uuid("taxon_id") })
        let named = try db.query("SELECT id,scientific_name FROM taxa WHERE deleted_at IS NULL AND scientific_name=? COLLATE NOCASE", [.text(official.scientificName)]).map { try $0.uuid("id") }
        let candidates = mapped.union(named)
        guard candidates.count <= 1 else { throw OriginalDecisionError.ambiguousSpecies(official.scientificName) }
        if let id = candidates.first {
            guard try usable(id) else { throw OriginalDecisionError.ambiguousSpecies(official.scientificName) }
            return id
        }
        var fields = TaxonFields(scientificName: official.scientificName)
        fields.englishName = official.englishName; fields.status = .accepted; fields.rank = .species
        fields.classificationSource = "eBird/Clements v" + newest.manifest.version + "; sha256:" + newest.manifest.sha256
        fields.lineage.kingdom = "Animalia"; fields.lineage.phylum = "Chordata"; fields.lineage.className = "Aves"
        fields.lineage.orderName = official.order; fields.lineage.family = official.family.components(separatedBy: " (")[0]
        let words = official.scientificName.split(separator: " ")
        fields.lineage.genus = words.first.map(String.init); fields.lineage.speciesEpithet = words.count == 2 ? String(words[1]) : nil
        let id = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID).id
        for mapping in try saveTaxonomyMapping(sourceID: official.code, version: newest.manifest.version, scientificName: official.scientificName, commonName: official.englishName, taxonID: id, database: db) {
            var verification = TaxonomyMappingVerification(reference: newest.manifest, taxon: official, algorithmVersion: "original-decision-v1")
            verification.sourceOrders = EBirdTaxonomyReference.orders(of: official.scientificName, countedAs: official, in: try localEBirdReferences())
            try taxonomyMetadata("taxonomy.mapping.v1." + mapping.id.uuidString, value: String(decoding: JSONEncoder().encode(verification), as: UTF8.self), database: db)
        }
        return id
    }
}
