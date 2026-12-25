import Foundation
import ImageIO

public enum XMPRatingError: Error, LocalizedError, Equatable, Sendable {
    case notRaw, outOfRange, unreadable, unrecognized
    public var errorDescription: String? {
        switch self {
        case .notRaw: L("仅 RAW 原片可通过同名 .xmp 文件记录星级。")
        case .outOfRange: L("星级只能是 0 到 5。")
        case .unreadable: L("此原片的 .xmp 文件无法读取，未作改动。")
        case .unrecognized: L("此原片的 .xmp 文件格式无法识别，未作改动。")
        }
    }
}

/// Lightroom's flag, kept apart from the stars: picked writes xmpDM:good="True", rejected "False", none removes it.
public enum XMPFlag: String, Equatable, Sendable { case picked, rejected }

/// What Lightroom keeps for a photo in its sidecar: the stars and the flag, each optional.
public struct XMPMarks: Equatable, Sendable {
    public var rating: Int?
    public var flag: XMPFlag?
    public init(rating: Int? = nil, flag: XMPFlag? = nil) { self.rating = rating; self.flag = flag }
    /// What the marks mean as Lightroom keeps them: a rating of -1, the way earlier versions of Atlas wrote a reject,
    /// reads as unrated and rejected. Only reading: the sidecar is rewritten when the person next sets stars or a flag.
    public var meaning: XMPMarks { rating == -1 ? XMPMarks(rating: nil, flag: .rejected) : self }
}

/// The star rating and pick flag Lightroom keeps next to a RAW file. Only those (and their change time) are ever
/// touched; the RAW file and every other part of the sidecar stay as they are.
public enum XMPRating {
    public static let range = 0...5
    private static let namespace = "http://ns.adobe.com/xap/1.0/"
    private static let dynamicMedia = "http://ns.adobe.com/xmp/1.0/DynamicMedia/"

    /// `DSC_1.xmp` next to `DSC_1.NEF`; an existing sidecar spelled in another letter case is reused.
    public static func sidecar(for raw: URL) -> URL {
        let folder = raw.deletingLastPathComponent(), stem = raw.deletingPathExtension().lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        if let found = names.first(where: { ($0 as NSString).pathExtension.lowercased() == "xmp" && ($0 as NSString).deletingPathExtension == stem }) {
            return folder.appendingPathComponent(found)
        }
        return folder.appendingPathComponent(stem + ".xmp")
    }

    /// Nil when there is no sidecar or it holds no rating.
    public static func read(for raw: URL) -> Int? {
        guard let data = try? Data(contentsOf: sidecar(for: raw)), let text = String(data: data, encoding: .utf8) else { return nil }
        return rating(in: text)
    }

    /// Stars and flags of many RAW files, listing each folder once. Files whose sidecar holds neither are absent.
    public static func marks(for raws: [URL]) -> [URL: XMPMarks] {
        var result: [URL: XMPMarks] = [:]
        for (folder, files) in Dictionary(grouping: raws.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }, by: { $0.deletingLastPathComponent() }) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let sidecars = Dictionary(names.filter { ($0 as NSString).pathExtension.lowercased() == "xmp" }.map { (($0 as NSString).deletingPathExtension, $0) }, uniquingKeysWith: { a, _ in a })
            for raw in files {
                guard let name = sidecars[raw.deletingPathExtension().lastPathComponent],
                      let data = try? Data(contentsOf: folder.appendingPathComponent(name)), let text = String(data: data, encoding: .utf8) else { continue }
                let marks = XMPMarks(rating: rating(in: text), flag: flag(in: text))
                if marks.rating != nil || marks.flag != nil { result[raw] = marks }
            }
        }
        return result
    }

    /// Ratings of many RAW files, listing each folder once. Files without a rated sidecar are absent.
    public static func ratings(for raws: [URL]) -> [URL: Int] {
        var result: [URL: Int] = [:]
        for (folder, files) in Dictionary(grouping: raws.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }, by: { $0.deletingLastPathComponent() }) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let sidecars = Dictionary(names.filter { ($0 as NSString).pathExtension.lowercased() == "xmp" }.map { (($0 as NSString).deletingPathExtension, $0) }, uniquingKeysWith: { a, _ in a })
            for raw in files {
                guard let name = sidecars[raw.deletingPathExtension().lastPathComponent],
                      let data = try? Data(contentsOf: folder.appendingPathComponent(name)), let text = String(data: data, encoding: .utf8), let value = rating(in: text) else { continue }
                result[raw] = value
            }
        }
        return result
    }

    public static func flag(in text: String) -> XMPFlag? {
        let prefix = self.prefix(in: text, namespace: dynamicMedia) ?? "xmpDM"
        let patterns = [prefix + ":good\\s*=\\s*[\"']([A-Za-z]+)[\"']", "<" + prefix + ":good>\\s*([A-Za-z]+)\\s*</" + prefix + ":good>"]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { continue }
            return text[range].lowercased() == "true" ? .picked : .rejected
        }
        return nil
    }

    public static func rating(in text: String) -> Int? {
        let prefix = self.prefix(in: text) ?? "xmp"
        let patterns = [prefix + ":Rating\\s*=\\s*[\"'](-?\\d+)[\"']", "<" + prefix + ":Rating>\\s*(-?\\d+)\\s*</" + prefix + ":Rating>"]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { continue }
            return Int(text[range])
        }
        return nil
    }

    public static func minimal(rating: Int) -> String { minimal(marks: XMPMarks(rating: rating)) }
    public static func minimal(marks: XMPMarks) -> String {
        var attributes = "xmlns:xmp=\"\(namespace)\""
        if let rating = marks.rating { attributes += " xmp:Rating=\"\(rating)\"" }
        if let flag = marks.flag { attributes += " xmlns:xmpDM=\"\(dynamicMedia)\" xmpDM:good=\"\(flag == .picked ? "True" : "False")\"" }
        return """
        <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" \(attributes)/>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>

        """
    }

    /// Changes only the rating, and the metadata date when the file keeps one, so the rest of the file stays byte for byte.
    public static func updated(_ text: String, rating: Int, now: Date = Date()) throws -> String {
        guard range.contains(rating) else { throw XMPRatingError.outOfRange }
        var result = text
        if let prefix = prefix(in: text) {
            if !replace(in: &result, pattern: "(" + prefix + ":Rating\\s*=\\s*[\"'])-?\\d+([\"'])", with: "$1\(rating)$2"),
               !replace(in: &result, pattern: "(<" + prefix + ":Rating>)\\s*-?\\d+\\s*(</" + prefix + ":Rating>)", with: "$1\(rating)$2") {
                // Declared but no rating yet: add it right after the declaration, inside the same element.
                guard replace(in: &result, pattern: "(xmlns:" + prefix + "\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: namespace) + "[\"'])", with: "$1 " + prefix + ":Rating=\"\(rating)\"") else { throw XMPRatingError.unrecognized }
            }
            touch(&result, prefix: prefix, now: now)
        } else {
            guard replace(in: &result, pattern: "(<rdf:Description)(\\s)", with: "$1 xmlns:xmp=\"\(namespace)\" xmp:Rating=\"\(rating)\"$2") else { throw XMPRatingError.unrecognized }
        }
        guard Self.rating(in: result) == rating, wellFormed(result) else { throw XMPRatingError.unrecognized }
        return result
    }

    /// Changes only the flag (and the metadata date), adding or removing xmpDM:good the way Lightroom writes it.
    public static func updated(_ text: String, flag: XMPFlag?, now: Date = Date()) throws -> String {
        var result = text
        let value = flag.map { $0 == .picked ? "True" : "False" }
        if let prefix = prefix(in: text, namespace: dynamicMedia) {
            if let value {
                if !replace(in: &result, pattern: "(" + prefix + ":good\\s*=\\s*[\"'])[A-Za-z]+([\"'])", with: "$1" + value + "$2"),
                   !replace(in: &result, pattern: "(<" + prefix + ":good>)\\s*[A-Za-z]+\\s*(</" + prefix + ":good>)", with: "$1" + value + "$2") {
                    guard replace(in: &result, pattern: "(xmlns:" + prefix + "\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: dynamicMedia) + "[\"'])", with: "$1 " + prefix + ":good=\"" + value + "\"") else { throw XMPRatingError.unrecognized }
                }
            } else {
                _ = replace(in: &result, pattern: "\\s+" + prefix + ":good\\s*=\\s*[\"'][A-Za-z]+[\"']", with: "")
                    || replace(in: &result, pattern: "\\s*<" + prefix + ":good>\\s*[A-Za-z]+\\s*</" + prefix + ":good>", with: "")
            }
        } else if let value {
            // No DynamicMedia namespace yet: declare it next to the xmp one (or on the description) with the flag.
            let insertion = "xmlns:xmpDM=\"\(dynamicMedia)\" xmpDM:good=\"" + value + "\""
            guard replace(in: &result, pattern: "(xmlns:[A-Za-z_][\\w.-]*\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: namespace) + "[\"'])", with: "$1 " + insertion)
                    || replace(in: &result, pattern: "(<rdf:Description)(\\s)", with: "$1 " + insertion + "$2") else { throw XMPRatingError.unrecognized }
        }
        if result == text { return text }
        if let prefix = prefix(in: result) { touch(&result, prefix: prefix, now: now) }
        guard Self.flag(in: result) == flag, wellFormed(result) else { throw XMPRatingError.unrecognized }
        return result
    }

    /// Every write reads the sidecar, changes its stars or flag and writes it back. Two writes to one sidecar at once
    /// would each start from the same old text and the later one would drop the other's change (stars pressed, then P
    /// before the stars were written), so they take turns. One lock for all sidecars: each write is a small file and a
    /// handful of milliseconds, so there is nothing to gain from a lock per file.
    private static let writing = NSLock()

    /// What the sidecar held just before a write, and whether it was written.
    public struct Outcome: Equatable, Sendable {
        public let before: XMPMarks
        public let written: Bool
    }
    /// The marks in a RAW file's sidecar; none without one. Read inside the lock, so nothing written here comes between.
    private static func marksLocked(for raw: URL) throws -> XMPMarks {
        let url = sidecar(for: raw)
        guard FileManager.default.fileExists(atPath: url.path) else { return XMPMarks() }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { throw XMPRatingError.unreadable }
        return XMPMarks(rating: rating(in: text), flag: flag(in: text)).meaning
    }

    /// Writes the flag into the sidecar of a RAW file. A sidecar that cannot be understood is left alone. With `expected`,
    /// only while the flag there is still that one (the stars may have changed): another program writes the file too.
    @discardableResult
    public static func write(flag: XMPFlag?, for raw: URL, ifStill expected: XMPMarks? = nil, now: Date = Date()) throws -> Outcome {
        guard OriginalScanner.rawExtensions.contains(raw.pathExtension.lowercased()) else { throw XMPRatingError.notRaw }
        return try writing.withLock {
            let before = try marksLocked(for: raw)
            if let expected, expected.flag != before.flag { return Outcome(before: before, written: false) }
            try writeLocked(flag: flag, for: raw, now: now)
            return Outcome(before: before, written: true)
        }
    }
    private static func writeLocked(flag: XMPFlag?, for raw: URL, now: Date) throws {
        let url = sidecar(for: raw), text: String
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url), let existing = String(data: data, encoding: .utf8) else { throw XMPRatingError.unreadable }
            text = try updated(try legacyConverted(existing, now: now), flag: flag, now: now)
            if text == existing { return }
        } else {
            guard flag != nil else { return }
            text = minimal(marks: XMPMarks(flag: flag))
        }
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// Earlier versions of Atlas wrote a reject as a rating of -1 (the Bridge convention). Lightroom keeps rejects in the
    /// flag instead, so such a sidecar becomes unrated and rejected. Returns whether the file was changed.
    @discardableResult
    public static func convertLegacyReject(for raw: URL, now: Date = Date()) throws -> Bool {
        try writing.withLock { try convertLegacyRejectLocked(for: raw, now: now) }
    }
    private static func convertLegacyRejectLocked(for raw: URL, now: Date) throws -> Bool {
        let url = sidecar(for: raw)
        guard let data = try? Data(contentsOf: url), let existing = String(data: data, encoding: .utf8), rating(in: existing) == -1 else { return false }
        try Data(try legacyConverted(existing, now: now).utf8).write(to: url, options: .atomic)
        return true
    }
    /// A sidecar holding the old reject rating, as Lightroom keeps it (unrated and rejected), before the person's own
    /// change is applied: setting stars keeps the reject, clearing the flag leaves it unrated. Other sidecars unchanged.
    private static func legacyConverted(_ text: String, now: Date) throws -> String {
        guard rating(in: text) == -1 else { return text }
        return try updated(try updated(text, rating: 0, now: now), flag: .rejected, now: now)
    }

    /// Writes the stars into the sidecar of a RAW file. A sidecar that cannot be understood is left alone. With `expected`,
    /// only while the stars there are still those (the flag may have changed); none and 0 are the same.
    @discardableResult
    public static func write(_ rating: Int, for raw: URL, ifStill expected: XMPMarks? = nil, now: Date = Date()) throws -> Outcome {
        guard OriginalScanner.rawExtensions.contains(raw.pathExtension.lowercased()) else { throw XMPRatingError.notRaw }
        guard range.contains(rating) else { throw XMPRatingError.outOfRange }
        return try writing.withLock {
            let before = try marksLocked(for: raw)
            if let expected, (expected.rating ?? 0) != (before.rating ?? 0) { return Outcome(before: before, written: false) }
            try writeLocked(rating, for: raw, now: now)
            return Outcome(before: before, written: true)
        }
    }
    private static func writeLocked(_ rating: Int, for raw: URL, now: Date) throws {
        let url = sidecar(for: raw), text: String
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url), let existing = String(data: data, encoding: .utf8) else { throw XMPRatingError.unreadable }
            text = try updated(try legacyConverted(existing, now: now), rating: rating, now: now)
            if text == existing { return }
        } else {
            text = minimal(rating: rating)
        }
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // MARK: when it was taken

    private static let exif = "http://ns.adobe.com/exif/1.0/"

    /// The time Lightroom shows for the photo and writes into what it exports, as it stands in the sidecar
    /// ("2026-12-02T14:51:02.07", with or without a zone): exif:DateTimeOriginal alone, which is also all that Lightroom
    /// changes when a time is put right there (tried 2026-12-25).
    public static func captureTime(in text: String) -> String? {
        let prefix = self.prefix(in: text, namespace: exif) ?? "exif"
        for pattern in [prefix + ":DateTimeOriginal\\s*=\\s*[\"']([^\"']*)[\"']", "<" + prefix + ":DateTimeOriginal>\\s*([^<]*?)\\s*</" + prefix + ":DateTimeOriginal>"] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { continue }
            return String(text[range])
        }
        return nil
    }
    /// The same sidecar with another capture time, or (nil) without one; nothing else but the metadata date is changed.
    public static func updated(_ text: String, captureTime: String?, now: Date = Date()) throws -> String {
        if Self.captureTime(in: text) == captureTime { return text }
        var result = text
        if let prefix = prefix(in: text, namespace: exif) {
            if let captureTime {
                if !replace(in: &result, pattern: "(" + prefix + ":DateTimeOriginal\\s*=\\s*[\"'])[^\"']*([\"'])", with: "$1" + captureTime + "$2"),
                   !replace(in: &result, pattern: "(<" + prefix + ":DateTimeOriginal>)[^<]*(</" + prefix + ":DateTimeOriginal>)", with: "$1" + captureTime + "$2") {
                    guard replace(in: &result, pattern: "(xmlns:" + prefix + "\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: exif) + "[\"'])", with: "$1 " + prefix + ":DateTimeOriginal=\"" + captureTime + "\"") else { throw XMPRatingError.unrecognized }
                }
            } else {
                _ = replace(in: &result, pattern: "\\s+" + prefix + ":DateTimeOriginal\\s*=\\s*[\"'][^\"']*[\"']", with: "")
                    || replace(in: &result, pattern: "\\s*<" + prefix + ":DateTimeOriginal>[^<]*</" + prefix + ":DateTimeOriginal>", with: "")
            }
        } else if let captureTime {
            guard replace(in: &result, pattern: "(<rdf:Description)(\\s)", with: "$1 xmlns:exif=\"\(exif)\" exif:DateTimeOriginal=\"" + captureTime + "\"$2") else { throw XMPRatingError.unrecognized }
        }
        if let prefix = prefix(in: result) { touch(&result, prefix: prefix, now: now) }
        guard Self.captureTime(in: result) == captureTime, wellFormed(result) else { throw XMPRatingError.unrecognized }
        return result
    }
    /// Writes a corrected time ("yyyy-MM-ddTHH:mm:ss", the camera's wall clock put right) beside a RAW, with the part of the
    /// second and the zone the sidecar or the camera has; `offset` in minutes stands for another zone. With `restores` the
    /// camera's time is put back, and no sidecar is made for it; `forgetsZone` when the zone in it was said here too. A sidecar that cannot be understood is left alone.
    /// Whether anything was written.
    @discardableResult
    public static func write(captureTime: String?, offset: Int64? = nil, restores: Bool = false, forgetsZone: Bool = false, for raw: URL, now: Date = Date()) throws -> Bool {
        guard OriginalScanner.rawExtensions.contains(raw.pathExtension.lowercased()) else { throw XMPRatingError.notRaw }
        return try writing.withLock {
            let url = sidecar(for: raw), there = FileManager.default.fileExists(atPath: url.path)
            if !there, restores || captureTime == nil { return false }
            var text = minimal(marks: XMPMarks())
            if there {
                guard let data = try? Data(contentsOf: url), let existing = String(data: data, encoding: .utf8) else { throw XMPRatingError.unreadable }
                text = existing
            }
            let value = captureTime.map { time in
                let old = Self.captureTime(in: text).flatMap { $0.count > 19 ? String($0.dropFirst(19)) : nil }
                return time + rest(forgetsZone ? cameraRest(raw) : old ?? cameraRest(raw), offset: offset)
            }
            let changed = try updated(text, captureTime: value, now: now)
            if there, changed == text { return false }
            try Data(changed.utf8).write(to: url, options: .atomic)
            return true
        }
    }
    /// ".75+09:00" with its zone changed to `offset` when one is given.
    private static func rest(_ text: String, offset: Int64?) -> String {
        guard let offset else { return text }
        let part = text.hasPrefix(".") ? String(text.prefix(while: { $0 == "." || $0.isNumber })) : ""
        return part + (offset < 0 ? "-" : "+") + String(format: "%02d:%02d", abs(offset) / 60, abs(offset) % 60)
    }
    /// What the camera wrote after the second: its part, and the zone.
    private static func cameraRest(_ raw: URL) -> String {
        let source = CGImageSourceCreateWithURL(raw as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let exif = source.flatMap { (CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any])?[kCGImagePropertyExifDictionary as String] as? [String: Any] }
        let part = (exif?[kCGImagePropertyExifSubsecTimeOriginal as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let zone = (exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (!part.isEmpty && part.allSatisfy(\.isNumber) ? "." + part : "") + (RawTimeZone.isZone(zone) ? zone : RawTimeZone.read(raw) ?? "")
    }

    private static func touch(_ text: inout String, prefix: String, now: Date) {
        let stamp = Self.stamp(now)
        _ = replace(in: &text, pattern: "(" + prefix + ":MetadataDate\\s*=\\s*[\"'])[^\"']*([\"'])", with: "$1" + stamp + "$2")
            || replace(in: &text, pattern: "(<" + prefix + ":MetadataDate>)[^<]*(</" + prefix + ":MetadataDate>)", with: "$1" + stamp + "$2")
    }

    private static func prefix(in text: String, namespace: String = namespace) -> String? {
        guard let match = text.range(of: "xmlns:([A-Za-z_][\\w.-]*)\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: namespace) + "[\"']", options: .regularExpression) else { return nil }
        let declaration = String(text[match])
        return declaration.split(separator: "=").first.map { String($0.dropFirst("xmlns:".count)).trimmingCharacters(in: .whitespaces) }
    }

    private static func replace(in text: inout String, pattern: String, with template: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range, in: text) else { return false }
        text.replaceSubrange(range, with: regex.replacementString(for: match, in: text, offset: 0, template: template))
        return true
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter(); formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func wellFormed(_ text: String) -> Bool {
        let body = text.replacingOccurrences(of: "<\\?xpacket[^>]*\\?>", with: "", options: .regularExpression)
        return XMLParser(data: Data(body.utf8)).parse()
    }
}
