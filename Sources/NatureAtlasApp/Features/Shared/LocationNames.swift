import Foundation

/// Place names are shown exactly as eBird and iNaturalist give them, so they match what the person sees there.
func compactLocationName(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

/// eBird writes many places as "Japanese name (English name)". Split there so the English can sit on its own quieter line;
/// a name without a Latin-script part in trailing parentheses stays whole.
func locationNameParts(_ name: String) -> (primary: String, secondary: String?) {
    let name = compactLocationName(name)
    // eBird writes the space before the bracket for some places and not for others; full-width brackets occur too.
    guard name.hasSuffix(")") || name.hasSuffix("）"),
          let open = name.range(of: name.hasSuffix(")") ? "(" : "（", options: .backwards) else { return (name, nil) }
    let primary = String(name[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
    let inner = String(name[open.upperBound..<name.index(before: name.endIndex)]).trimmingCharacters(in: .whitespaces)
    guard !primary.isEmpty, !inner.isEmpty, inner.unicodeScalars.contains(where: { ("A"..."z").contains($0) }),
          !inner.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }) else { return (name, nil) }
    return (primary, inner)
}

/// "台東区--上野恩賜公園・不忍池" read as "上野恩賜公園": the part after the city, up to the first "・".
func shortPlaceName(_ name: String) -> String {
    let primary = locationNameParts(name).primary
    return primary.components(separatedBy: "--").last?.components(separatedBy: "・").first ?? primary
}
