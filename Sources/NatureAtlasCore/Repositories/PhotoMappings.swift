import Foundation

extension PhotoFields: DatabaseFields {
    static let table = "photos"
    var databaseValues: [String: SQLiteValue] {
        ["media_role": .text(mediaRole.rawValue), "file_state": .text(fileState.rawValue),
         "original_filename": .text(originalFilename), "stored_filename": .text(storedFilename),
         "relative_path": .text(relativePath), "sha256": .text(sha256),
         "photographer_person_id": .optional(photographerPersonID), "camera_device_id": .optional(cameraDeviceID), "location_id": .optional(locationID),
         "original_exif_datetime": .optional(originalEXIFDateTime), "capture_local": .optional(captureLocal),
         "utc_offset_minutes": .optional(utcOffsetMinutes), "subsecond": .optional(subsecond),
         "corrected_capture_local": .optional(correctedCaptureLocal), "corrected_offset_minutes": .optional(correctedOffsetMinutes),
         "pixel_width": .optional(pixelWidth), "pixel_height": .optional(pixelHeight), "file_size": .optional(fileSize), "exif_json": .text(exifJSON),
         "rating": .optional(rating), "is_featured": .boolean(isFeatured), "is_personal_representative": .boolean(isPersonalRepresentative),
         "title": .text(title), "description": .text(description), "identification_status": .text(identificationStatus.rawValue), "visibility": .text(visibility),
         "external_author": .optional(externalAuthor), "external_source_url": .optional(externalSourceURL),
         "external_license": .optional(externalLicense), "external_license_url": .optional(externalLicenseURL)]
            // Only a work kept in a folder names one: a library work writes nothing here, so it also fits a database
            // from before the column (a backup or a migration step), and a work never goes back from a folder.
            .merging(folderPath.map { ["folder_path": SQLiteValue.text($0), "folder_modified_ms": .optional(folderModifiedMs)] } ?? [:]) { $1 }
    }
    func validate() throws {
        try DataValidation.nonempty(originalFilename, "name"); try DataValidation.photoPath(self); try DataValidation.folderPath(self)
        guard sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { throw AtlasDataError.invalidField("hash") }
        try DataValidation.jsonObject(exifJSON); try DataValidation.localTimestamp(captureLocal); try DataValidation.localTimestamp(correctedCaptureLocal)
        try DataValidation.offset(utcOffsetMinutes, timePresent: captureLocal != nil)
        try DataValidation.offset(correctedOffsetMinutes, timePresent: correctedCaptureLocal != nil)
        guard pixelWidth.map({ $0 > 0 }) ?? true, pixelHeight.map({ $0 > 0 }) ?? true,
              fileSize.map({ $0 >= 0 }) ?? true, rating.map({ (1...5).contains($0) }) ?? true,
              ["private", "public_candidate"].contains(visibility) else { throw AtlasDataError.invalidField("photo") }
        if mediaRole == .personal {
            guard photographerPersonID != nil else { throw AtlasDataError.invalidField("photographer") }
        } else {
            guard photographerPersonID == nil, !isPersonalRepresentative,
                  let externalAuthor, let externalSourceURL, let externalLicense, let externalLicenseURL else {
                throw AtlasDataError.invalidField("attribution")
            }
            for value in [externalAuthor, externalSourceURL, externalLicense, externalLicenseURL] { try DataValidation.nonempty(value, "attribution") }
            for value in [externalSourceURL, externalLicenseURL] {
                guard let url = URL(string: value), ["https", "http"].contains(url.scheme), url.host != nil else {
                    throw AtlasDataError.invalidField("attribution")
                }
            }
        }
    }
    init(row: SQLiteRow) throws {
        try self.init(originalFilename: row.string("original_filename"), storedFilename: row.string("stored_filename"), relativePath: row.string("relative_path"), sha256: row.string("sha256"))
        mediaRole = try row.enumValue("media_role", as: MediaRole.self); fileState = try row.enumValue("file_state", as: PhotoFileState.self)
        photographerPersonID = try row.optionalUUID("photographer_person_id"); cameraDeviceID = try row.optionalUUID("camera_device_id")
        locationID = try row.optionalUUID("location_id"); originalEXIFDateTime = try row.optionalString("original_exif_datetime")
        captureLocal = try row.optionalString("capture_local"); utcOffsetMinutes = try row.optionalInteger("utc_offset_minutes")
        subsecond = try row.optionalString("subsecond"); correctedCaptureLocal = try row.optionalString("corrected_capture_local")
        correctedOffsetMinutes = try row.optionalInteger("corrected_offset_minutes"); pixelWidth = try row.optionalInteger("pixel_width")
        pixelHeight = try row.optionalInteger("pixel_height"); fileSize = try row.optionalInteger("file_size")
        exifJSON = try row.string("exif_json"); rating = try row.optionalInteger("rating"); isFeatured = try row.integer("is_featured") == 1
        isPersonalRepresentative = try row.integer("is_personal_representative") == 1; title = try row.string("title")
        description = try row.string("description"); identificationStatus = try row.enumValue("identification_status", as: IdentificationStatus.self)
        visibility = try row.string("visibility"); externalAuthor = try row.optionalString("external_author")
        externalSourceURL = try row.optionalString("external_source_url"); externalLicense = try row.optionalString("external_license")
        externalLicenseURL = try row.optionalString("external_license_url")
        // Older databases (a backup being checked before its upgrade) have no such column.
        folderPath = row.values["folder_path"] == nil ? nil : try row.optionalString("folder_path")
        folderModifiedMs = row.values["folder_modified_ms"].flatMap { if case .integer(let value) = $0 { value } else { nil } }
    }
}

extension PhotoTaxonFields: DatabaseFields {
    static let table = "photo_taxa"
    var databaseValues: [String: SQLiteValue] {
        ["photo_id": .text(photoID.uuidString), "taxon_id": .text(taxonID.uuidString), "status": .text(status.rawValue), "is_representative": .boolean(isRepresentative)]
    }
    func validate() throws {
        guard !isRepresentative || status == .confirmed else { throw AtlasDataError.invalidField("mapping") }
    }
    init(row: SQLiteRow) throws {
        try self.init(photoID: row.uuid("photo_id"), taxonID: row.uuid("taxon_id"), status: row.enumValue("status", as: AssociationStatus.self))
        isRepresentative = try row.integer("is_representative") == 1
    }
}

extension PhotoObservationFields: DatabaseFields {
    static let table = "photo_observations"
    var databaseValues: [String: SQLiteValue] { ["photo_id": .text(photoID.uuidString), "observation_id": .text(observationID.uuidString)] }
    func validate() throws {}
    init(row: SQLiteRow) throws { try self.init(photoID: row.uuid("photo_id"), observationID: row.uuid("observation_id")) }
}

extension PhotoSessionFields: DatabaseFields {
    static let table = "photo_sessions"
    var databaseValues: [String: SQLiteValue] { ["photo_id": .text(photoID.uuidString), "session_id": .text(sessionID.uuidString)] }
    func validate() throws {}
    init(row: SQLiteRow) throws { try self.init(photoID: row.uuid("photo_id"), sessionID: row.uuid("session_id")) }
}
