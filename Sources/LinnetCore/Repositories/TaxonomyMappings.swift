import Foundation

extension SourceAccountFields: DatabaseFields {
    static let table = "source_accounts"
    var databaseValues: [String: SQLiteValue] {
        ["person_id": .text(personID.uuidString), "source": .text(source.rawValue),
         "username": .text(username.trimmingCharacters(in: .whitespacesAndNewlines)),
         "external_user_id": .optional(externalUserID), "is_active": .boolean(isActive)]
    }
    func validate() throws {
        try DataValidation.source(source); try DataValidation.nonempty(username, "name")
        if let externalUserID { try DataValidation.nonempty(externalUserID, "source") }
    }
    init(row: SQLiteRow) throws {
        try self.init(personID: row.uuid("person_id"), source: row.enumValue("source", as: DataSource.self), username: row.string("username"))
        externalUserID = try row.optionalString("external_user_id"); isActive = try row.integer("is_active") == 1
    }
}

extension TaxonFields: DatabaseFields {
    static let table = "taxa"
    var databaseValues: [String: SQLiteValue] {
        ["scientific_name": .text(scientificName.trimmingCharacters(in: .whitespacesAndNewlines)),
         "chinese_name": .optional(chineseName), "japanese_name": .optional(japaneseName), "english_name": .optional(englishName),
         "kingdom": .optional(lineage.kingdom), "phylum": .optional(lineage.phylum), "class_name": .optional(lineage.className),
         "order_name": .optional(lineage.orderName), "family": .optional(lineage.family), "genus": .optional(lineage.genus),
         "species_epithet": .optional(lineage.speciesEpithet), "rank": .text(rank.rawValue),
         "classification_source": .text(classificationSource), "status": .text(status.rawValue)]
    }
    func validate() throws {
        try DataValidation.nonempty(scientificName, "scientificName"); try DataValidation.nonempty(classificationSource, "source")
    }
    init(row: SQLiteRow) throws {
        try self.init(scientificName: row.string("scientific_name"))
        chineseName = try row.optionalString("chinese_name"); japaneseName = try row.optionalString("japanese_name")
        englishName = try row.optionalString("english_name"); lineage.kingdom = try row.optionalString("kingdom")
        lineage.phylum = try row.optionalString("phylum"); lineage.className = try row.optionalString("class_name")
        lineage.orderName = try row.optionalString("order_name"); lineage.family = try row.optionalString("family")
        lineage.genus = try row.optionalString("genus"); lineage.speciesEpithet = try row.optionalString("species_epithet")
        rank = try row.enumValue("rank", as: TaxonRank.self); status = try row.enumValue("status", as: TaxonStatus.self)
        classificationSource = try row.string("classification_source")
    }
}

extension TaxonNameFields: DatabaseFields {
    static let table = "taxon_names"
    var databaseValues: [String: SQLiteValue] {
        ["taxon_id": .text(taxonID.uuidString), "name": .text(name), "language": .text(language),
         "kind": .text(kind.rawValue), "source": .text(source)]
    }
    func validate() throws {
        try DataValidation.nonempty(name, "name"); try DataValidation.nonempty(language, "language"); try DataValidation.nonempty(source, "source")
    }
    init(row: SQLiteRow) throws {
        try self.init(taxonID: row.uuid("taxon_id"), name: row.string("name"), language: row.string("language"),
                      kind: row.enumValue("kind", as: NameKind.self), source: row.string("source"))
    }
}

extension TaxonMappingFields: DatabaseFields {
    static let table = "taxon_source_mappings"
    var databaseValues: [String: SQLiteValue] {
        ["source": .text(source.rawValue), "source_taxon_id": .optional(sourceTaxonID), "taxonomy_version": .text(taxonomyVersion),
         "original_scientific_name": .text(originalScientificName), "original_common_name": .optional(originalCommonName),
         "taxon_id": .optional(taxonID), "status": .text(status.rawValue)]
    }
    func validate() throws {
        try DataValidation.source(source); try DataValidation.nonempty(originalScientificName, "scientificName")
        if let sourceTaxonID { try DataValidation.nonempty(sourceTaxonID, "source") }
        guard status != .confirmed || taxonID != nil else { throw AtlasDataError.invalidField("mapping") }
    }
    init(row: SQLiteRow) throws {
        try self.init(source: row.enumValue("source", as: DataSource.self), originalScientificName: row.string("original_scientific_name"))
        sourceTaxonID = try row.optionalString("source_taxon_id"); taxonomyVersion = try row.string("taxonomy_version")
        originalCommonName = try row.optionalString("original_common_name"); taxonID = try row.optionalUUID("taxon_id")
        status = try row.enumValue("status", as: MappingStatus.self)
    }
}

extension LocationFields: DatabaseFields {
    static let table = "locations"
    var databaseValues: [String: SQLiteValue] {
        ["name": .text(name), "latitude": .optional(latitude), "longitude": .optional(longitude), "accuracy_meters": .optional(accuracyMeters),
         "coordinate_precision": .text(coordinatePrecision.rawValue), "source": .text(source.rawValue), "source_location_id": .optional(sourceLocationID)]
    }
    func validate() throws {
        try DataValidation.nonempty(name, "name")
        guard (latitude == nil) == (longitude == nil), latitude.map({ $0.isFinite && (-90...90).contains($0) }) ?? true,
              longitude.map({ $0.isFinite && (-180...180).contains($0) }) ?? true,
              accuracyMeters.map({ $0.isFinite && $0 >= 0 }) ?? true,
              coordinatePrecision != .withheld || latitude == nil,
              latitude != nil || [.withheld, .unknown].contains(coordinatePrecision) else { throw AtlasDataError.invalidField("coordinates") }
    }
    init(row: SQLiteRow) throws {
        try self.init(name: row.string("name")); latitude = try row.optionalDouble("latitude"); longitude = try row.optionalDouble("longitude")
        accuracyMeters = try row.optionalDouble("accuracy_meters"); coordinatePrecision = try row.enumValue("coordinate_precision", as: CoordinatePrecision.self)
        source = try row.enumValue("source", as: DataSource.self); sourceLocationID = try row.optionalString("source_location_id")
    }
}
