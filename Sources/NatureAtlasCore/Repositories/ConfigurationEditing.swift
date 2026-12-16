import Foundation

extension ConfigurationRepository {
    static func savePerson(_ input: PersonInput, id: UUID?, newID: UUID? = nil, expectedRevision: Int64?, database: SQLiteConnection, origin: UUID) throws -> Person {
        try DataValidation.nonempty(input.displayName, "name")
        let code = try DataValidation.code(input.photographerCode)
        return try save(table: "persons", values: ["display_name": .text(input.displayName.trimmingCharacters(in: .whitespacesAndNewlines)),
                                                   "photographer_code": .text(code), "is_active": .boolean(input.isActive)],
                        id: id, newID: newID, expectedRevision: expectedRevision, database: database, origin: origin) { id in
            guard let record = try people(database).first(where: { $0.id == id }) else { throw AtlasDataError.recordNotFound }
            return record
        }
    }

    static func saveCamera(_ input: CameraDeviceInput, id: UUID?, expectedRevision: Int64?, database: SQLiteConnection, origin: UUID) throws -> CameraDevice {
        try DataValidation.nonempty(input.displayName, "name")
        let code = try DataValidation.code(input.code)
        return try save(table: "camera_devices", values: ["display_name": .text(input.displayName.trimmingCharacters(in: .whitespacesAndNewlines)),
                                                          "manufacturer": .text(input.manufacturer), "model": .text(input.model),
                                                          "code": .text(code), "is_active": .boolean(input.isActive)],
                        id: id, expectedRevision: expectedRevision, database: database, origin: origin) { id in
            guard let record = try cameras(database).first(where: { $0.id == id }) else { throw AtlasDataError.recordNotFound }
            return record
        }
    }

    static func saveAlias(_ input: CameraAliasInput, id: UUID?, expectedRevision: Int64?, database: SQLiteConnection, origin: UUID) throws -> CameraAlias {
        let make = CameraIdentity.normalize(input.rawMake), model = CameraIdentity.normalize(input.rawModel)
        try DataValidation.nonempty(make, "alias"); try DataValidation.nonempty(model, "alias")
        return try save(table: "camera_aliases", values: ["camera_device_id": .text(input.cameraDeviceID.uuidString),
                                                          "raw_make": .text(input.rawMake), "raw_model": .text(input.rawModel),
                                                          "normalized_make": .text(make), "normalized_model": .text(model)],
                        id: id, expectedRevision: expectedRevision, database: database, origin: origin) { id in
            guard let record = try aliases(database).first(where: { $0.id == id }) else { throw AtlasDataError.recordNotFound }
            return record
        }
    }

    private static func save<T>(table: String, values: [String: SQLiteValue], id: UUID?, newID: UUID? = nil, expectedRevision: Int64?,
                                database: SQLiteConnection, origin: UUID, load: (UUID) throws -> T) throws -> T {
        try DataValidation.translateConstraints {
            try database.transaction {
                let timestamp = RecordTimestamp.encode(Date())
                let recordID: UUID
                if let id {
                    guard let expectedRevision, expectedRevision > 0 else { throw AtlasDataError.staleRevision }
                    let keys = values.keys.sorted()
                    try database.execute("""
                        UPDATE \(table) SET \(keys.map { "\($0) = ?" }.joined(separator: ",")), updated_at = ?, revision = revision + 1
                        WHERE id = ? AND revision = ? AND deleted_at IS NULL
                        """, keys.map { values[$0]! } + [.text(timestamp), .text(id.uuidString), .integer(expectedRevision)])
                    guard database.changedRowCount == 1 else { throw AtlasDataError.staleRevision }
                    recordID = id
                } else {
                    guard expectedRevision == nil else { throw AtlasDataError.staleRevision }
                    recordID = newID ?? UUID()
                    var fields = values
                    fields["id"] = .text(recordID.uuidString); fields["created_at"] = .text(timestamp)
                    fields["updated_at"] = .text(timestamp); fields["origin_device_id"] = .text(origin.uuidString)
                    let keys = fields.keys.sorted()
                    try database.execute("INSERT INTO \(table) (\(keys.joined(separator: ","))) VALUES (\(keys.map { _ in "?" }.joined(separator: ",")))", keys.map { fields[$0]! })
                }
                return try load(recordID)
            }
        }
    }
}
