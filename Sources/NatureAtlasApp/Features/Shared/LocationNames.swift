import Foundation
import NatureAtlasCore

/// Place names are shown exactly as eBird and iNaturalist give them, so they match what the person sees there.
func compactLocationName(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

/// eBird writes many places as "local name (English name)", and people there as "上海植物园(Shanghai Botanical Garden (SBG))".
/// Split so the second can sit on its own quieter line: the local name first in Chinese and Japanese, the English one
/// first in English. A name in one script stays whole, its brackets and all ("Central Park (general area)").
func locationNameParts(_ name: String, language: InterfaceLanguage = .current) -> (primary: String, secondary: String?) {
    let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    // eBird writes the space before the bracket for some places and not for others; full-width brackets occur too.
    guard let last = name.last, ")）".contains(last) else { return (name, nil) }
    var depth = 0, open: String.Index?
    for index in name.indices.reversed() {
        if ")）".contains(name[index]) { depth += 1 } else if "(（".contains(name[index]) { depth -= 1 }
        if depth == 0 { open = index; break }
    }
    guard let open else { return (name, nil) }
    func isLocal(_ character: Character) -> Bool { character.isLetter && character.unicodeScalars.contains { $0.value >= 0x250 } }
    let local = name[..<open].trimmingCharacters(in: .whitespaces)
    let english = name[name.index(after: open)...].dropLast().trimmingCharacters(in: .whitespaces)
    guard local.contains(where: isLocal), english.contains(where: \.isLetter), !english.contains(where: isLocal) else { return (name, nil) }
    return language == .english ? (english, local) : (local, english)
}

/// "台東区--上野恩賜公園・不忍池" read as "上野恩賜公園": the part after the city, up to the first "・".
func shortPlaceName(_ name: String) -> String {
    let primary = locationNameParts(name).primary
    return primary.components(separatedBy: "--").last?.components(separatedBy: "・").first ?? primary
}
