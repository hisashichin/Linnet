import Foundation

public enum PhotoNaming {
    public static let defaultTemplate = "{date:yyyyMMdd}_{time:HHmmss}_{photographer}_{camera}_{originalStem}.{ext}"

    public static func relativePath(template: String = defaultTemplate, captureLocal: String?, photographer: String, camera: String, originalFilename: String) throws -> String {
        if let captureLocal { try DataValidation.localTimestamp(captureLocal) }
        guard !template.isEmpty, template.utf8.count <= 400, !template.contains("/"), !template.contains("\\"), !template.contains("\0") else { throw PhotoImportError.invalidTemplate }
        let date = captureLocal.map { String($0.prefix(10)) }
        let time = captureLocal.map { String($0.suffix(8)) }
        let stem = (originalFilename as NSString).deletingPathExtension
        var output = ""; var remaining = template[...]
        while let start = remaining.firstIndex(of: "{") {
            let literal = remaining[..<start]
            guard !literal.contains("}") else { throw PhotoImportError.invalidTemplate }
            output += literal
            guard let end = remaining[start...].firstIndex(of: "}") else { throw PhotoImportError.invalidTemplate }
            let token = String(remaining[remaining.index(after: start)..<end])
            switch token {
            case "date:yyyyMMdd": output += date?.replacingOccurrences(of: "-", with: "") ?? "UNDATED"
            case "date:yyyy-MM-dd": output += date ?? "UNDATED"
            case "time:HHmmss": output += time?.replacingOccurrences(of: ":", with: "") ?? "NOTIME"
            case "time:HH-mm-ss": output += time?.replacingOccurrences(of: ":", with: "-") ?? "NOTIME"
            case "photographer": output += safeComponent(photographer)
            case "camera": output += safeComponent(camera)
            case "originalStem": output += safeComponent(stem)
            case "ext": output += "jpg"
            default: throw PhotoImportError.invalidTemplate
            }
            remaining = remaining[remaining.index(after: end)...]
        }
        guard !remaining.contains("}") else { throw PhotoImportError.invalidTemplate }
        output += remaining
        output = safeComponent(output)
        guard output.lowercased().hasSuffix(".jpg"), output != ".jpg" else { throw PhotoImportError.invalidTemplate }
        // Reserve bytes for conflict suffixes on APFS / HFS+.
        if output.utf8.count > 200 { output = bounded(String(output.dropLast(4)), bytes: 196) + ".jpg" }
        let folder = date.map { "Photos/\($0.prefix(4))/\($0.dropFirst(5).prefix(2))/\($0.suffix(2))" } ?? "Photos/Undated"
        return folder + "/" + output
    }

    static func conflicted(_ relativePath: String, suffix: Int) -> String {
        guard suffix > 1 else { return relativePath }
        return String(relativePath.dropLast(4)) + "__\(suffix).jpg"
    }

    private static func safeComponent(_ input: String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|{}"))
        let string = input.unicodeScalars.map { forbidden.contains($0) ? "_" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return string.isEmpty || string == "." || string == ".." ? "UNNAMED" : string
    }

    private static func bounded(_ value: String, bytes: Int) -> String {
        var result = ""
        for character in value { if (result + String(character)).utf8.count > bytes { break }; result.append(character) }
        return result
    }
}
