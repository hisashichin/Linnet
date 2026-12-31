import Foundation

extension LibraryStore {
    public func browsePhotos(_ filter: PhotoBrowseFilter = PhotoBrowseFilter(), limit: Int = 200, offset: Int = 0) throws -> PhotoBrowsePage {
        // Up to ten thousand: every page puts all that match in order again, so a wall of forty thousand read by the five hundred took nine seconds.
        guard (1...10_000).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection(), query = try photoBrowseQuery(filter)
        let total = try Int(db.query("SELECT COUNT(*) AS n FROM photos p WHERE \(query.condition)", query.values).first!.integer("n"))
        let photos = try db.query("SELECT p.* FROM photos p WHERE \(query.condition) ORDER BY \(query.order),p.id ASC LIMIT ? OFFSET ?", query.values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { try ArchiveRepository.decode(PhotoFields.self, $0) }
        return PhotoBrowsePage(photos: photos, total: total)
    }

    /// The first species of each of these photos, as `photoDetail` puts them in order.
    public func firstTaxa(ofPhotos ids: [UUID]) throws -> [UUID: Taxon] {
        let db = try connection(); var found: [UUID: UUID] = [:]
        for row in try db.query("""
            SELECT pt.photo_id AS photo,t.id AS taxon FROM photo_taxa pt JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL
            WHERE pt.deleted_at IS NULL AND pt.photo_id IN (SELECT value FROM json_each(?)) ORDER BY t.scientific_name,t.id
            """, [.text(String(decoding: try JSONEncoder().encode(ids.map(\.uuidString)), as: UTF8.self))]) {
            let photo = try row.uuid("photo"); if found[photo] == nil { found[photo] = try row.uuid("taxon") }
        }
        let taxa = try Dictionary(uniqueKeysWithValues: Set(found.values).map { ($0, try ArchiveRepository.record(TaxonFields.self, id: $0, in: db)) })
        return found.compactMapValues { taxa[$0] }
    }

    /// How many photos match the filter, by the year they were taken (the corrected capture time when there is one).
    /// Photos without a capture time are left out. The browsing predicate, so a year's count is what the wall shows for it.
    public func photoCountsByCaptureYear(_ filter: PhotoBrowseFilter = PhotoBrowseFilter()) throws -> [String: Int] {
        let db = try connection(), query = try photoBrowseQuery(filter)
        var counts: [String: Int] = [:]
        for row in try db.query("""
            SELECT substr(COALESCE(p.corrected_capture_local,p.capture_local),1,4) AS year,COUNT(*) AS n FROM photos p
            WHERE \(query.condition) AND COALESCE(p.corrected_capture_local,p.capture_local) IS NOT NULL GROUP BY year
            """, query.values) {
            let year = try row.string("year")
            if year.count == 4, year.allSatisfy(\.isASCII), Int(year) != nil { counts[year] = Int(try row.integer("n")) }
        }
        return counts
    }

    /// Selection uses the exact browsing predicate, without loading images or every metadata row.
    public func photoIDs(matching filter: PhotoBrowseFilter, relativePaths: Set<String>? = nil) throws -> [UUID] {
        let db = try connection(), query = try photoBrowseQuery(filter)
        var condition = query.condition, values = query.values
        if let relativePaths {
            condition += " AND p.relative_path IN (SELECT value FROM json_each(?))"
            values.append(.text(String(decoding: try JSONEncoder().encode(relativePaths.sorted()), as: UTF8.self)))
        }
        return try db.query("SELECT p.id FROM photos p WHERE \(condition) ORDER BY \(query.order),p.id ASC", values).map { try $0.uuid("id") }
    }

    /// The local days ("yyyy-MM-dd") the matching photos were taken on and how many are from each: all of them, however
    /// few of the photos are loaded.
    public func photoCountsByCaptureDay(_ filter: PhotoBrowseFilter = PhotoBrowseFilter()) throws -> [String: Int] {
        let query = try photoBrowseQuery(filter)
        var counts: [String: Int] = [:]
        for row in try connection().query("SELECT substr(COALESCE(p.corrected_capture_local,p.capture_local),1,10) AS day,COUNT(*) AS n FROM photos p WHERE \(query.condition) GROUP BY day", query.values) {
            if let day = try row.optionalString("day") { counts[day] = Int(try row.integer("n")) }
        }
        return counts
    }

    public func photos(ids: Set<UUID>) throws -> [Photo] {
        guard !ids.isEmpty else { return [] }
        let encoded = String(decoding: try JSONEncoder().encode(ids.map(\.uuidString).sorted()), as: UTF8.self)
        return try connection().query("SELECT * FROM photos WHERE deleted_at IS NULL AND file_state='ready' AND id IN (SELECT value FROM json_each(?)) ORDER BY id", [.text(encoded)]).map { try ArchiveRepository.decode(PhotoFields.self, $0) }
    }

    /// A word in the photo's own text or in its species' names as the library stores them; binds the word twice.
    private static let photoTextMatch = """
        (instr(lower(p.original_filename||' '||p.title||' '||p.description||' '||COALESCE(p.external_author,'')),lower(?))>0
        OR EXISTS(SELECT 1 FROM photo_taxa pt JOIN taxa t ON t.id=pt.taxon_id AND t.deleted_at IS NULL
            WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL AND instr(lower(t.scientific_name||' '||COALESCE(t.chinese_name,'')||' '||COALESCE(t.japanese_name,'')||' '||COALESCE(t.english_name,'')),lower(?))>0))
        """

    private func photoBrowseQuery(_ filter: PhotoBrowseFilter) throws -> (condition: String, values: [SQLiteValue], order: String) {
        guard filter.minimumRating.map({ (1...5).contains($0) }) ?? true else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        var clauses = ["p.deleted_at IS NULL", "p.file_state='ready'"]
        var values: [SQLiteValue] = []
        if let observationID = filter.observationID {
            clauses.append("EXISTS(SELECT 1 FROM photo_observations po WHERE po.photo_id=p.id AND po.observation_id=? AND po.deleted_at IS NULL)")
            values.append(.text(observationID.uuidString))
        }
        if filter.lifeDexEvidenceOnly == true {
            let taxa = filter.taxonIDs.union(filter.taxonID.map { [$0] } ?? [])
            let ids = try speciesActivityRecordIDs(taxonIDs: taxa.isEmpty ? nil : taxa, personID: filter.personID, kind: .photo, database: db)
            clauses.append("p.id IN (SELECT value FROM json_each(?))")
            values.append(.text(String(decoding: try JSONEncoder().encode(ids.map(\.uuidString).sorted()), as: UTF8.self)))
        }
        if let person = filter.personID { clauses += ["p.media_role='personal'", "p.photographer_person_id=?"]; values.append(.text(person.uuidString)) }
        if let role = filter.mediaRole { clauses.append("p.media_role=?"); values.append(.text(role.rawValue)) }
        if filter.featuredOnly { clauses.append("p.is_featured=1") }
        if filter.personalRepresentativesOnly { clauses += ["p.media_role='personal'", "p.is_personal_representative=1"] }
        if let status = filter.identificationStatus { clauses.append("p.identification_status=?"); values.append(.text(status.rawValue)) }
        if let rating = filter.minimumRating { clauses.append("p.rating>=?"); values.append(.integer(rating)) }
        if let taxonID = filter.taxonID {
            clauses.append("EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.taxon_id=? AND pt.deleted_at IS NULL)")
            values.append(.text(taxonID.uuidString))
        }
        BrowseQuery.selection("p.identification_status", values: filter.identificationStatuses.map(\.rawValue), clauses: &clauses, bindings: &values)
        if !filter.taxonIDs.isEmpty {
            clauses.append("EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL AND pt.taxon_id IN (" + filter.taxonIDs.map { _ in "?" }.joined(separator: ",") + "))")
            values += filter.taxonIDs.map(\.uuidString).sorted().map(SQLiteValue.text)
        }
        if let words = filter.searchWords, !words.isEmpty {
            // Every word must match; a word matches as text, by species or by day.
            for word in words {
                var any: [String] = []
                let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { any.append(Self.photoTextMatch); values += [.text(text), .text(text)] }
                if !word.taxonIDs.isEmpty {
                    any.append("EXISTS(SELECT 1 FROM photo_taxa pt WHERE pt.photo_id=p.id AND pt.deleted_at IS NULL AND pt.taxon_id IN (SELECT value FROM json_each(?)))")
                    values.append(.text(String(decoding: try JSONEncoder().encode(word.taxonIDs.map(\.uuidString).sorted()), as: UTF8.self)))
                }
                for pattern in word.dayPatterns {
                    any.append("COALESCE(p.corrected_capture_local,p.capture_local) LIKE ?"); values.append(.text(pattern))
                }
                if !any.isEmpty { clauses.append("(" + any.joined(separator: " OR ") + ")") }
            }
        } else {
            let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
            if !search.isEmpty { clauses.append(Self.photoTextMatch); values += [.text(search), .text(search)] }
        }
        let order: String
        let direction = filter.direction.sql
        switch filter.sort {
        case .captured:
            let date = "COALESCE(p.corrected_capture_local,p.capture_local)"
            order = "(\(date) IS NULL) ASC,\(date) \(direction)"
        case .imported: order = "p.created_at \(direction)"
        case .rating: order = "(p.rating IS NULL) ASC,p.rating \(direction)"
        case .priority: order = "p.is_featured \(direction),COALESCE(p.rating,0) \(direction),p.created_at \(direction)"
        }
        return (clauses.joined(separator: " AND "), values, order)
    }

    public func speciesLibrary(_ filter: SpeciesFilter = SpeciesFilter(), limit: Int = 200, offset: Int = 0) throws -> SpeciesPage {
        try speciesPage(filter, taxonID: nil, limit: limit, offset: offset)
    }

    public func speciesDetail(taxonID: UUID, personID: UUID? = nil) throws -> SpeciesDetail {
        let db = try connection()
        var filter = SpeciesFilter(); filter.personID = personID
        guard let entry = try speciesPage(filter, taxonID: taxonID, limit: 1, offset: 0).entries.first else { throw AtlasDataError.recordNotFound }
        let names = try db.query("SELECT * FROM taxon_names WHERE taxon_id=? AND deleted_at IS NULL ORDER BY language,name,id", [.text(taxonID.uuidString)]).map { try ArchiveRepository.decode(TaxonNameFields.self, $0) }
        var journal = ObservationJournalFilter(); journal.personID = personID; journal.taxonID = taxonID
        var personal = PhotoBrowseFilter(); personal.personID = personID; personal.taxonID = taxonID; personal.mediaRole = .personal
        var reference = PhotoBrowseFilter(); reference.personID = personID; reference.taxonID = taxonID; reference.mediaRole = .externalReference
        let cover = try db.query("SELECT photo_id FROM photo_taxa WHERE taxon_id=? AND is_representative=1 AND deleted_at IS NULL", [.text(taxonID.uuidString)]).first
        let personalPage = try browsePhotos(personal, limit: 40)
        let confirmed = try Set(personalPage.photos.filter { photo in
            try !db.query("SELECT 1 AS n FROM photo_taxa WHERE photo_id=? AND taxon_id=? AND status='confirmed' AND deleted_at IS NULL", [.text(photo.id.uuidString), .text(taxonID.uuidString)]).isEmpty
        }.map(\.id))
        return try SpeciesDetail(entry: entry, names: names, observations: observationJournal(journal, limit: 20),
            personalPhotos: personalPage, referencePhotos: browsePhotos(reference, limit: 40), confirmedPersonalPhotoIDs: confirmed,
            coverStamp: speciesCoverStamp(taxonID: taxonID, database: db), explicitCoverPhotoID: cover?.uuid("photo_id"))
    }

    private func speciesPage(_ filter: SpeciesFilter, taxonID: UUID?, limit: Int, offset: Int) throws -> SpeciesPage {
        guard (1...500).contains(limit), offset >= 0 else { throw AtlasDataError.invalidField("pagination") }
        let db = try connection()
        var values: [SQLiteValue] = []
        let observer: String
        let photographer: String
        if let person = filter.personID {
            observer = "AND EXISTS(SELECT 1 FROM observation_observers oo WHERE oo.observation_id=o.id AND oo.person_id=? AND oo.deleted_at IS NULL)"
            photographer = "AND p.photographer_person_id=?"
            values += [.text(person.uuidString), .text(person.uuidString), .text(person.uuidString)]
        } else { observer = ""; photographer = "" }
        // Aggregate each many-to-many relation separately, avoiding observer/photo join multiplication.
        let prefix = """
        WITH observed AS (
            SELECT o.taxon_id,COUNT(*) AS n,MIN(o.observed_on) AS first_on,MAX(o.observed_on) AS last_on
            FROM observations o WHERE o.deleted_at IS NULL AND o.identification_status='confirmed'
                AND (o.count_kind!='exact' OR o.count_value>0) \(observer) GROUP BY o.taxon_id
        ), photographed AS (
            SELECT pt.taxon_id,COUNT(DISTINCT p.id) AS n FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id
            WHERE pt.deleted_at IS NULL AND pt.status='confirmed' AND p.deleted_at IS NULL
                AND p.file_state='ready' AND p.media_role='personal' \(photographer) GROUP BY pt.taxon_id
        ), referenced AS (
            SELECT pt.taxon_id,COUNT(DISTINCT p.id) AS n FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id
            WHERE pt.deleted_at IS NULL AND p.deleted_at IS NULL AND p.file_state='ready' AND p.media_role='external_reference' GROUP BY pt.taxon_id
        ), entries AS (
            SELECT t.*,COALESCE(o.n,0) AS observation_count,COALESCE(p.n,0) AS personal_photo_count,
                \(filter.personID == nil ? "COALESCE(r.n,0)" : "0") AS reference_photo_count,o.first_on,o.last_on,
                (SELECT pt.photo_id FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id
                    WHERE pt.taxon_id=t.id AND pt.deleted_at IS NULL AND pt.status='confirmed'
                        AND p.deleted_at IS NULL AND p.media_role='personal' AND p.file_state='ready' \(photographer)
                    ORDER BY pt.is_representative DESC,p.is_featured DESC,COALESCE(p.rating,0) DESC,p.created_at,p.id LIMIT 1) AS cover_photo_id
            FROM taxa t LEFT JOIN observed o ON o.taxon_id=t.id LEFT JOIN photographed p ON p.taxon_id=t.id
                LEFT JOIN referenced r ON r.taxon_id=t.id WHERE t.deleted_at IS NULL
        )
        """
        var clauses = ["1=1"]
        if filter.personID != nil { clauses.append("(e.observation_count>0 OR e.personal_photo_count>0)") }
        if filter.observedOnly { clauses.append("e.observation_count>0") }
        if filter.photographedOnly { clauses.append("e.personal_photo_count>0") }
        if let taxonID { clauses.append("e.id=?"); values.append(.text(taxonID.uuidString)) }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            clauses.append("""
            (instr(lower(e.scientific_name||' '||COALESCE(e.chinese_name,'')||' '||COALESCE(e.japanese_name,'')||' '||COALESCE(e.english_name,'')),lower(?))>0
            OR EXISTS(SELECT 1 FROM taxon_names n WHERE n.taxon_id=e.id AND n.deleted_at IS NULL AND instr(lower(n.name),lower(?))>0))
            """)
            values += [.text(search), .text(search)]
        }
        let condition = clauses.joined(separator: " AND ")
        let total = try Int(db.query(prefix + " SELECT COUNT(*) AS n FROM entries e WHERE \(condition)", values).first!.integer("n"))
        let entries = try db.query(prefix + " SELECT e.* FROM entries e WHERE \(condition) ORDER BY lower(e.scientific_name),e.id LIMIT ? OFFSET ?", values + [.integer(Int64(limit)), .integer(Int64(offset))]).map { row in
            try SpeciesEntry(taxon: ArchiveRepository.decode(TaxonFields.self, row), observationCount: Int(row.integer("observation_count")),
                personalPhotoCount: Int(row.integer("personal_photo_count")), referencePhotoCount: Int(row.integer("reference_photo_count")),
                firstObservedOn: row.optionalString("first_on"), lastObservedOn: row.optionalString("last_on"), coverPhotoID: row.optionalUUID("cover_photo_id"))
        }
        return SpeciesPage(entries: entries, total: total)
    }
}
