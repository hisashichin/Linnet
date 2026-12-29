import Foundation

extension FieldSessionFields: DatabaseFields {
    static let table = "field_sessions"
    var databaseValues: [String: SQLiteValue] {
        ["activity_date": .text(activityDate), "start_time": .optional(startTime), "end_time": .optional(endTime),
         "utc_offset_minutes": .optional(utcOffsetMinutes), "location_id": .optional(locationID), "notes": .text(notes)]
    }
    func validate() throws {
        try DataValidation.date(activityDate); try DataValidation.time(startTime); try DataValidation.time(endTime)
        try DataValidation.offset(utcOffsetMinutes, timePresent: startTime != nil)
    }
    init(row: SQLiteRow) throws {
        try self.init(activityDate: row.string("activity_date")); startTime = try row.optionalString("start_time")
        endTime = try row.optionalString("end_time"); utcOffsetMinutes = try row.optionalInteger("utc_offset_minutes")
        locationID = try row.optionalUUID("location_id"); notes = try row.string("notes")
    }
}

extension ChecklistFields: DatabaseFields {
    static let table = "checklists"
    var databaseValues: [String: SQLiteValue] {
        ["source_account_id": .text(sourceAccountID.uuidString), "submission_id": .text(submissionID),
         "session_id": .optional(sessionID), "location_id": .optional(locationID), "observed_on": .text(observedOn),
         "observed_time": .optional(observedTime), "utc_offset_minutes": .optional(utcOffsetMinutes), "protocol": .text(protocolName),
         "duration_minutes": .optional(durationMinutes), "number_of_observers": .optional(numberOfObservers),
         "comments": .text(comments), "raw_payload": .text(rawPayload)]
    }
    func validate() throws {
        try DataValidation.nonempty(submissionID, "source"); try DataValidation.date(observedOn); try DataValidation.time(observedTime)
        try DataValidation.offset(utcOffsetMinutes, timePresent: observedTime != nil); try DataValidation.jsonObject(rawPayload)
        guard durationMinutes.map({ $0.isFinite && $0 >= 0 }) ?? true,
              numberOfObservers.map({ $0 >= 1 }) ?? true else { throw AtlasDataError.invalidField("count") }
    }
    init(row: SQLiteRow) throws {
        try self.init(sourceAccountID: row.uuid("source_account_id"), submissionID: row.string("submission_id"), observedOn: row.string("observed_on"))
        sessionID = try row.optionalUUID("session_id"); locationID = try row.optionalUUID("location_id")
        observedTime = try row.optionalString("observed_time"); utcOffsetMinutes = try row.optionalInteger("utc_offset_minutes")
        protocolName = try row.string("protocol"); durationMinutes = try row.optionalDouble("duration_minutes")
        numberOfObservers = try row.optionalInteger("number_of_observers"); comments = try row.string("comments"); rawPayload = try row.string("raw_payload")
    }
}

extension ObservationFields: DatabaseFields {
    static let table = "observations"
    var databaseValues: [String: SQLiteValue] {
        let kind: String
        let countValue: SQLiteValue
        switch count {
        case .exact(let value): kind = "exact"; countValue = .integer(value)
        case .unknown: kind = "unknown"; countValue = .null
        case .notRecorded: kind = "not_recorded"; countValue = .null
        }
        return ["source": .text(source.rawValue), "source_account_id": .optional(sourceAccountID), "source_record_id": .optional(sourceRecordID),
                "source_item_key": .text(sourceItemKey), "checklist_id": .optional(checklistID), "session_id": .optional(sessionID),
                "taxon_id": .optional(taxonID), "identification_status": .text(identificationStatus.rawValue),
                "original_scientific_name": .optional(originalScientificName), "original_common_name": .optional(originalCommonName),
                "original_taxon_id": .optional(originalTaxonID), "observed_on": .text(observedOn), "observed_time": .optional(observedTime),
                "utc_offset_minutes": .optional(utcOffsetMinutes), "location_id": .optional(locationID),
                "count_kind": .text(kind), "count_value": countValue, "raw_count": .optional(rawCount),
                "quality_grade": .optional(qualityGrade), "observation_url": .optional(observationURL),
                "description": .text(description), "raw_payload": .text(rawPayload)]
    }
    func validate() throws {
        try DataValidation.date(observedOn); try DataValidation.time(observedTime)
        try DataValidation.offset(utcOffsetMinutes, timePresent: observedTime != nil); try DataValidation.jsonObject(rawPayload)
        if case .exact(let value) = count, value < 0 { throw AtlasDataError.invalidField("count") }
        if rawCount?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "X", count != .unknown {
            throw AtlasDataError.invalidField("count")
        }
        guard identificationStatus != .confirmed || taxonID != nil else { throw AtlasDataError.invalidField("mapping") }
        if source == .manual {
            guard sourceAccountID == nil, sourceRecordID == nil, checklistID == nil else { throw AtlasDataError.invalidRelationship }
        } else {
            guard sourceAccountID != nil, let sourceRecordID else { throw AtlasDataError.invalidField("source") }
            try DataValidation.nonempty(sourceRecordID, "source")
        }
        if source == .ebird {
            guard checklistID != nil else { throw AtlasDataError.invalidRelationship }
            try DataValidation.nonempty(sourceItemKey, "source")
        } else if checklistID != nil { throw AtlasDataError.invalidRelationship }
    }
    init(row: SQLiteRow) throws {
        try self.init(observedOn: row.string("observed_on")); source = try row.enumValue("source", as: DataSource.self)
        sourceAccountID = try row.optionalUUID("source_account_id"); sourceRecordID = try row.optionalString("source_record_id")
        sourceItemKey = try row.string("source_item_key"); checklistID = try row.optionalUUID("checklist_id")
        sessionID = try row.optionalUUID("session_id"); taxonID = try row.optionalUUID("taxon_id")
        identificationStatus = try row.enumValue("identification_status", as: IdentificationStatus.self)
        originalScientificName = try row.optionalString("original_scientific_name"); originalCommonName = try row.optionalString("original_common_name")
        originalTaxonID = try row.optionalString("original_taxon_id"); observedTime = try row.optionalString("observed_time")
        utcOffsetMinutes = try row.optionalInteger("utc_offset_minutes"); locationID = try row.optionalUUID("location_id")
        switch try row.string("count_kind") {
        case "exact": count = .exact(try row.integer("count_value"))
        case "unknown": count = .unknown
        case "not_recorded": count = .notRecorded
        default: throw LibraryError.invalidStoredValue("count_kind")
        }
        rawCount = try row.optionalString("raw_count"); qualityGrade = try row.optionalString("quality_grade")
        observationURL = try row.optionalString("observation_url"); description = try row.string("description"); rawPayload = try row.string("raw_payload")
    }
}

extension ParticipantFields: DatabaseFields {
    static let table = "session_participants"
    var databaseValues: [String: SQLiteValue] { ["session_id": .text(sessionID.uuidString), "person_id": .text(personID.uuidString)] }
    func validate() throws {}
    init(row: SQLiteRow) throws { try self.init(sessionID: row.uuid("session_id"), personID: row.uuid("person_id")) }
}

extension ObserverFields: DatabaseFields {
    static let table = "observation_observers"
    var databaseValues: [String: SQLiteValue] { ["observation_id": .text(observationID.uuidString), "person_id": .text(personID.uuidString)] }
    func validate() throws {}
    init(row: SQLiteRow) throws { try self.init(observationID: row.uuid("observation_id"), personID: row.uuid("person_id")) }
}
