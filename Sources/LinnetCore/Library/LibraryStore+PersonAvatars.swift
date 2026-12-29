import CryptoKit
import Darwin
import Foundation
import ImageIO

private struct StoredPersonAvatar: Codable {
    let personID: UUID
    let relativePath: String
    let sha256: String
}

extension LibraryStore {
    /// UUID-bound library payload; backup/restore already includes ImportLogs and metadata.
    /// Replacements leave prior derivatives intact. They never edit a Photo or an original file.
    public func setPersonAvatar(personID: UUID, imageData: Data, crop: PersonAvatarCrop = PersonAvatarCrop()) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        guard try ConfigurationRepository.people(db).contains(where: { $0.id == personID }) else { throw AtlasDataError.recordNotFound }
        let png = try PersonAvatarRenderer.render(imageData, crop: crop)
        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        let relative = "ImportLogs/PersonAvatars/\(personID.uuidString)/\(digest).png"
        let files = try SafeLibraryFiles(root: layout.root)
        let lock = try ManagedPhotoFiles(root: layout.root).acquireImportLock(); defer { Darwin.close(lock) }
        if let existing = try? files.read(relative, maxBytes: 4_000_000) {
            guard existing == png else { throw LibraryBackupError.changed }
        } else { try files.writeNew(png, relative: relative) }
        let record = StoredPersonAvatar(personID: personID, relativePath: relative, sha256: digest)
        let json = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        try db.transaction {
            try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                           [.text("person.avatar.v1." + personID.uuidString), .text(json)])
        }
    }

    public func resetPersonAvatar(personID: UUID) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        let db = try connection()
        guard try ConfigurationRepository.people(db).contains(where: { $0.id == personID }) else { throw AtlasDataError.recordNotFound }
        try db.execute("DELETE FROM library_metadata WHERE key=?", [.text("person.avatar.v1." + personID.uuidString)])
    }

    /// The feather a member chose for their avatar, by the name of its colours; a picture they had gives way to it. Kept beside the
    /// pictures, so the library's structure stays as it is, and a version of the app that knows no feathers passes it over.
    public func setPersonFeather(personID: UUID, name: String) throws {
        guard !isImportingPhotos else { throw AtlasDataError.operationInProgress }
        guard name.range(of: "^[a-z-]{1,40}$", options: .regularExpression) != nil else { throw AtlasDataError.invalidField("feather") }
        let db = try connection()
        guard try ConfigurationRepository.people(db).contains(where: { $0.id == personID }) else { throw AtlasDataError.recordNotFound }
        try db.transaction {
            try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(Self.personFeathers + personID.uuidString), .text(name)])
            try db.execute("DELETE FROM library_metadata WHERE key=?", [.text("person.avatar.v1." + personID.uuidString)])
        }
    }
    /// Only of those who chose one.
    public func personFeathers() throws -> [UUID: String] {
        var result: [UUID: String] = [:]
        for row in try connection().query("SELECT key,value FROM library_metadata WHERE key>=? AND key<?", [.text(Self.personFeathers), .text(Self.personFeathers.dropLast() + "/")]) {
            if let id = UUID(uuidString: String(try row.string("key").dropFirst(Self.personFeathers.count))) { result[id] = try row.string("value") }
        }
        return result
    }
    private static let personFeathers = "person.feather.v1."

    /// Missing, corrupt or unsafe derivatives return nil; the UI always has a feather.
    public func personAvatar(personID: UUID) throws -> Data? {
        let db = try connection()
        guard try ConfigurationRepository.people(db).contains(where: { $0.id == personID }),
              let row = try db.query("SELECT value FROM library_metadata WHERE key=?", [.text("person.avatar.v1." + personID.uuidString)]).first,
              let record = try? JSONDecoder().decode(StoredPersonAvatar.self, from: Data(row.string("value").utf8)),
              record.personID == personID, record.sha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              record.relativePath == "ImportLogs/PersonAvatars/\(personID.uuidString)/\(record.sha256).png",
              let png = try? SafeLibraryFiles(root: layout.root).read(record.relativePath, maxBytes: 4_000_000),
              SHA256.hash(data: png).map({ String(format: "%02x", $0) }).joined() == record.sha256,
              let source = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { return nil }
        return png
    }

    public func personAvatars() throws -> [UUID: Data] {
        var result: [UUID: Data] = [:]
        for person in try ConfigurationRepository.people(connection()) {
            if let png = try personAvatar(personID: person.id) { result[person.id] = png }
        }
        return result
    }
}
