import Foundation

public enum AtlasDataError: Error, LocalizedError, Equatable, Sendable {
    case invalidField(String)
    case duplicateIdentity
    case invalidRelationship
    case staleRevision
    case recordNotFound
    case operationInProgress

    public var errorDescription: String? {
        switch self {
        case .invalidField(let name): "Invalid field: \(name)."
        case .duplicateIdentity: "This code, source identity or association already exists."
        case .invalidRelationship: "The referenced records do not form a valid relationship."
        case .staleRevision: "This record has changed. Reload before saving."
        case .recordNotFound: "Record not found."
        case .operationInProgress: "Another library operation is in progress."
        }
    }
}

/// Upper bounds for numbers that come from a CSV. Larger values are typing or export errors, and a value near Int64.max
/// would overflow when an outing adds up its checklists.
public enum ObservationLimits {
    /// One row of one checklist. The largest flocks on record are a few million birds.
    public static let maxCount: Int64 = 10_000_000
    /// One checklist covers at most a day.
    public static let maxDurationMinutes: Double = 1440
}

enum DataValidation {
    static func nonempty(_ value: String, _ field: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !value.contains("\0") else {
            throw AtlasDataError.invalidField(field)
        }
    }

    static func code(_ value: String) throws -> String {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.range(of: "^[A-Z0-9]{1,12}$", options: .regularExpression) != nil else {
            throw AtlasDataError.invalidField("code")
        }
        return code
    }

    static func date(_ value: String) throws {
        guard value.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil else {
            throw AtlasDataError.invalidField("date")
        }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard parts[0] > 0, let date = calendar.date(from: components),
              calendar.component(.year, from: date) == parts[0], calendar.component(.month, from: date) == parts[1],
              calendar.component(.day, from: date) == parts[2] else {
            throw AtlasDataError.invalidField("date")
        }
    }

    static func time(_ value: String?) throws {
        guard let value else { return }
        guard value.range(of: "^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$", options: .regularExpression) != nil else {
            throw AtlasDataError.invalidField("time")
        }
    }

    static func offset(_ value: Int64?, timePresent: Bool) throws {
        if let value, (!(-840...840).contains(value) || !timePresent) { throw AtlasDataError.invalidField("offset") }
    }

    static func localTimestamp(_ value: String?) throws {
        guard let value else { return }
        let parts = value.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 8 else { throw AtlasDataError.invalidField("time") }
        try date(String(parts[0])); try time(String(parts[1]))
    }

    static func jsonObject(_ value: String) throws {
        guard let data = value.data(using: .utf8),
              let result = try? JSONSerialization.jsonObject(with: data), result is [String: Any] else {
            throw AtlasDataError.invalidField("json")
        }
    }

    static func source(_ value: DataSource) throws {
        guard value != .manual else { throw AtlasDataError.invalidField("source") }
    }

    static func photoPath(_ fields: PhotoFields) throws {
        let parts = fields.relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.first == "Photos", parts.last.map(String.init) == fields.storedFilename,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !fields.relativePath.contains("\\"), !fields.relativePath.contains("\0"),
              !fields.originalFilename.contains("/"), !fields.originalFilename.contains("\\"),
              fields.storedFilename.lowercased().hasSuffix(".jpg") else { throw AtlasDataError.invalidField("photoPath") }
    }

    /// A work kept in its photographer's works folder: a plain relative path inside that folder to a JPEG, a personal
    /// work (the folder is the photographer's), and a key in `relativePath` that names no library file.
    static func folderPath(_ fields: PhotoFields) throws {
        guard let path = fields.folderPath else { return }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let ext = (path as NSString).pathExtension.lowercased()
        guard !path.isEmpty, !path.hasPrefix("/"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !path.contains("\\"), !path.contains("\0"), WorkFormats.extensions.contains(ext),
              fields.mediaRole == .personal, fields.photographerPersonID != nil,
              fields.relativePath.hasPrefix(PhotoFolderKey.prefix) else { throw AtlasDataError.invalidField("folderPath") }
    }

    static func translateConstraints<T>(_ operation: () throws -> T) throws -> T {
        do { return try operation() }
        catch let failure as SQLiteFailure {
            if failure.message.contains("UNIQUE constraint") { throw AtlasDataError.duplicateIdentity }
            if failure.message.contains("FOREIGN KEY") || failure.message.contains("External reference") {
                throw AtlasDataError.invalidRelationship
            }
            throw failure
        }
    }
}
