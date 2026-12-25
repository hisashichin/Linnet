import Foundation

extension LibraryStore {
    @discardableResult
    public func savePerson(_ input: PersonInput, id: UUID? = nil, newID: UUID? = nil, expectedRevision: Int64? = nil) throws -> Person {
        try ConfigurationRepository.savePerson(input, id: id, newID: newID, expectedRevision: expectedRevision, database: connection(), origin: manifest.originDeviceID)
    }

    @discardableResult
    public func saveCamera(_ input: CameraDeviceInput, id: UUID? = nil, expectedRevision: Int64? = nil) throws -> CameraDevice {
        try ConfigurationRepository.saveCamera(input, id: id, expectedRevision: expectedRevision, database: connection(), origin: manifest.originDeviceID)
    }

    @discardableResult
    public func saveCameraAlias(_ input: CameraAliasInput, id: UUID? = nil, expectedRevision: Int64? = nil) throws -> CameraAlias {
        try ConfigurationRepository.saveAlias(input, id: id, expectedRevision: expectedRevision, database: connection(), origin: manifest.originDeviceID)
    }

    public func createSourceAccount(_ fields: SourceAccountFields) throws -> SourceAccount { try insert(fields) }
    public func createTaxon(_ fields: TaxonFields) throws -> Taxon { try insert(fields) }
    public func createTaxonName(_ fields: TaxonNameFields) throws -> TaxonName { try insert(fields) }
    public func createTaxonMapping(_ fields: TaxonMappingFields) throws -> TaxonSourceMapping { try insert(fields) }
    public func createLocation(_ fields: LocationFields) throws -> Location { try insert(fields) }
    public func createChecklist(_ fields: ChecklistFields) throws -> Checklist { try insert(fields) }

    public func createFieldSession(_ fields: FieldSessionFields, participantIDs: [UUID] = []) throws -> FieldSession {
        let database = try connection()
        return try database.transaction {
            let session = try insert(fields)
            for personID in Set(participantIDs).sorted(by: { $0.uuidString < $1.uuidString }) {
                _ = try insert(ParticipantFields(sessionID: session.id, personID: personID))
            }
            return session
        }
    }

    public func createObservation(_ fields: ObservationFields, observerIDs: [UUID]) throws -> Observation {
        guard !observerIDs.isEmpty else { throw AtlasDataError.invalidField("observers") }
        let database = try connection()
        return try database.transaction {
            let observation = try insert(fields)
            for personID in Set(observerIDs).sorted(by: { $0.uuidString < $1.uuidString }) {
                _ = try insert(ObserverFields(observationID: observation.id, personID: personID))
            }
            return observation
        }
    }

    /// Creates a pending metadata record only; no file is copied or marked verified here.
    public func createPhotoRecord(_ fields: PhotoFields) throws -> Photo {
        guard fields.fileState == .pending else { throw AtlasDataError.invalidField("photoState") }
        return try insert(fields)
    }

    @discardableResult
    public func associatePhotoWithTaxon(_ fields: PhotoTaxonFields) throws -> PhotoTaxon {
        try associate(fields, keyColumns: ["photo_id", "taxon_id"])
    }

    @discardableResult
    public func associatePhotoWithObservation(_ fields: PhotoObservationFields) throws -> PhotoObservation {
        try associate(fields, keyColumns: ["photo_id", "observation_id"])
    }

    @discardableResult
    public func associatePhotoWithSession(_ fields: PhotoSessionFields) throws -> PhotoSession {
        try associate(fields, keyColumns: ["photo_id", "session_id"])
    }

    public func sourceAccounts(limit: Int = 500, offset: Int = 0) throws -> [SourceAccount] { try list(SourceAccountFields.self, limit, offset) }
    /// How many works in the library each person took, for 设置.
    public func photographerPhotoCounts() throws -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for row in try connection().query("SELECT photographer_person_id, COUNT(*) AS n FROM photos WHERE deleted_at IS NULL AND photographer_person_id IS NOT NULL GROUP BY photographer_person_id") {
            counts[try row.uuid("photographer_person_id")] = Int(try row.integer("n"))
        }
        return counts
    }
    /// How many works in the library each camera took, for 设置.
    public func cameraPhotoCounts() throws -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for row in try connection().query("SELECT camera_device_id, COUNT(*) AS n FROM photos WHERE deleted_at IS NULL AND camera_device_id IS NOT NULL GROUP BY camera_device_id") {
            counts[try row.uuid("camera_device_id")] = Int(try row.integer("n"))
        }
        return counts
    }
    public func taxa(limit: Int = 500, offset: Int = 0) throws -> [Taxon] { try list(TaxonFields.self, limit, offset) }
    public func taxonNames(limit: Int = 500, offset: Int = 0) throws -> [TaxonName] { try list(TaxonNameFields.self, limit, offset) }
    public func taxonMappings(limit: Int = 500, offset: Int = 0) throws -> [TaxonSourceMapping] { try list(TaxonMappingFields.self, limit, offset) }
    public func locations(limit: Int = 500, offset: Int = 0) throws -> [Location] { try list(LocationFields.self, limit, offset) }
    public func fieldSessions(limit: Int = 500, offset: Int = 0) throws -> [FieldSession] { try list(FieldSessionFields.self, limit, offset) }
    public func checklists(limit: Int = 500, offset: Int = 0) throws -> [Checklist] { try list(ChecklistFields.self, limit, offset) }
    public func observations(limit: Int = 500, offset: Int = 0) throws -> [Observation] { try list(ObservationFields.self, limit, offset) }
    public func photos(limit: Int = 500, offset: Int = 0) throws -> [Photo] { try list(PhotoFields.self, limit, offset) }
    public func participants(limit: Int = 500, offset: Int = 0) throws -> [SessionParticipant] { try list(ParticipantFields.self, limit, offset) }
    public func observers(limit: Int = 500, offset: Int = 0) throws -> [ObservationObserver] { try list(ObserverFields.self, limit, offset) }
    public func photoTaxa(limit: Int = 500, offset: Int = 0) throws -> [PhotoTaxon] { try list(PhotoTaxonFields.self, limit, offset) }
    public func photoObservations(limit: Int = 500, offset: Int = 0) throws -> [PhotoObservation] { try list(PhotoObservationFields.self, limit, offset) }
    public func photoSessions(limit: Int = 500, offset: Int = 0) throws -> [PhotoSession] { try list(PhotoSessionFields.self, limit, offset) }

    public func observationSummary(personID: UUID? = nil) throws -> ObservationSummary {
        try ArchiveRepository.observationSummary(connection(), personID: personID)
    }

    private func insert<F: DatabaseFields>(_ fields: F) throws -> ArchiveRecord<F> {
        try ArchiveRepository.insert(fields, into: connection(), origin: manifest.originDeviceID)
    }

    private func list<F: DatabaseFields>(_ type: F.Type, _ limit: Int, _ offset: Int) throws -> [ArchiveRecord<F>] {
        try ArchiveRepository.list(type, in: connection(), limit: limit, offset: offset)
    }

    private func associate<F: DatabaseFields>(_ fields: F, keyColumns: [String]) throws -> ArchiveRecord<F> {
        let database = try connection()
        return try database.transaction {
            let clauses = keyColumns.map { "\($0) = ?" }.joined(separator: " AND ")
            let rows = try database.query("SELECT * FROM \(F.table) WHERE \(clauses)", keyColumns.map { fields.databaseValues[$0]! })
            if let row = rows.first {
                let existing = try ArchiveRepository.decode(F.self, row)
                if existing.metadata.deletedAt == nil {
                    guard existing.fields == fields else { throw AtlasDataError.duplicateIdentity }
                    return try finishAssociation(existing, database: database)
                }
                let restored = try revivePhotoLink(fields, keys: keyColumns, database: database)
                return try finishAssociation(restored, database: database)
            }
            return try finishAssociation(insert(fields), database: database)
        }
    }

    private func finishAssociation<F: DatabaseFields>(_ record: ArchiveRecord<F>, database: SQLiteConnection) throws -> ArchiveRecord<F> {
        if F.table == "photo_taxa", case .text(let rawID) = record.fields.databaseValues["photo_id"], let id = UUID(uuidString: rawID) {
            let photo = try ArchiveRepository.record(PhotoFields.self, id: id, in: database)
            var fields = photo.fields
            fields.identificationStatus = try photoIdentificationStatus(photoID: id, database: database)
            if fields != photo.fields { _ = try updateImportedFields(fields, id: id, revision: photo.metadata.revision, database: database) }
        }
        return record
    }
}
