import Foundation

public struct RecordMetadata: Codable, Equatable, Sendable {
    public let createdAt: Date
    public let updatedAt: Date
    public let revision: Int64
    public let originDeviceID: UUID
    public let deletedAt: Date?
}

public struct Person: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let displayName: String
    public let photographerCode: String
    public let isActive: Bool
    public let metadata: RecordMetadata
}

public struct CameraDevice: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let displayName: String
    public let manufacturer: String
    public let model: String
    public let code: String
    public let isActive: Bool
    public let metadata: RecordMetadata
}

public struct CameraAlias: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let cameraDeviceID: UUID
    public let rawMake: String
    public let rawModel: String
    public let normalizedMake: String
    public let normalizedModel: String
    public let metadata: RecordMetadata
}

public enum CameraIdentity {
    /// Only normalizes an EXIF identity for an explicit alias lookup; never guesses from a filename.
    public static func normalize(_ value: String) -> String {
        String(value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Whether a phone took it, whose clock sets itself. One not known here is only not taken for one.
    static func isPhone(_ model: String) -> Bool {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["iphone", "ipad", "pixel", "sm-", "galaxy", "xiaomi", "redmi", "huawei", "honor", "oppo", "vivo", "oneplus", "xperia"].contains(where: name.hasPrefix)
    }
    /// A name and file-name code for a camera first seen in a photo's EXIF: the brand's first word ("NIKON CORPORATION" →
    /// Nikon) before the model with the brand taken off ("NIKON Z f" → "Nikon Z f", code ZF); Apple's models stand alone
    /// ("iPhone 18 Pro", code IPHONE18PRO), as does one that has the brand within its own name ("OM-1", code OM1). A code
    /// already taken gets a number. Nil without a model.
    public static func suggestion(make: String, model: String, takenCodes: Set<String>) -> (displayName: String, code: String)? {
        let rawModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let brandWord = make.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        let after = !brandWord.isEmpty && rawModel.lowercased().hasPrefix(brandWord.lowercased()) ? rawModel.dropFirst(brandWord.count) : nil
        let isWithin = after?.first.map { !$0.isWhitespace } ?? false
        let stripped = isWithin ? rawModel : after.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? rawModel
        let base = normalize(stripped).uppercased()
        guard !base.isEmpty else { return nil }
        let brand = brandWord.prefix(1).uppercased() + brandWord.dropFirst().lowercased()
        let display = brand.isEmpty || isWithin || normalize(brandWord) == "apple" ? stripped : brand + " " + stripped
        let taken = Set(takenCodes.map { $0.uppercased() })
        var code = String(base.prefix(12)), suffix = 2
        while taken.contains(code) {
            let tail = String(suffix); code = String(base.prefix(12 - tail.count)) + tail; suffix += 1
        }
        return (display, code)
    }
}

enum RecordTimestamp {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let writer: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static func encode(_ date: Date) -> String { lock.withLock { writer.string(from: date) } }

    static func decode(_ value: String) throws -> Date {
        if let date = canonical(value) { return date }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: value) else { throw LibraryError.invalidStoredValue("timestamp") }
        return date
    }

    /// Every record stores two of these. Exactly the form `encode` writes; anything else takes the formatter.
    private static func canonical(_ value: String) -> Date? {
        var digits: [Int] = []
        digits.reserveCapacity(24)
        for byte in value.utf8 { digits.append(Int(byte)); if digits.count > 24 { return nil } }
        guard digits.count == 24, digits[4] == 45, digits[7] == 45, digits[10] == 84, digits[13] == 58, digits[16] == 58, digits[19] == 46, digits[23] == 90 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var result = 0
            for i in range { guard (48...57).contains(digits[i]) else { return nil }; result = result * 10 + digits[i] - 48 }
            return result
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10), let hour = number(11..<13),
              let minute = number(14..<16), let second = number(17..<19), let milli = number(20..<23),
              year >= 1601, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...lengths[month - 1]).contains(day) else { return nil }
        let past = year - 1
        let days = past * 365 + past / 4 - past / 100 + past / 400 + lengths.prefix(month - 1).reduce(0, +) + day - 1 - 730_485 // 2001-01-01
        return Date(timeIntervalSinceReferenceDate: Double(days * 86_400 + hour * 3_600 + minute * 60 + second) + Double(milli) / 1_000)
    }
}
