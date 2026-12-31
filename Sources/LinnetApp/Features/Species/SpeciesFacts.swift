import LinnetCore
import SwiftUI

/// The months of the year a species was ever recorded in, all years together.
enum SpeciesMonths {
    /// From the "yyyy-MM" of every outing it was on, and its first date (a first sighting may come from a photo alone).
    nonisolated static func seen(_ months: Set<String>, first: String?) -> Set<Int> {
        Set(months.union(first.map { [$0] } ?? []).compactMap { value in
            let parts = value.split(separator: "-")
            return parts.count >= 2 ? Int(parts[1]).flatMap { (1...12).contains($0) ? $0 : nil } : nil
        })
    }
}

func lifeDexFirstLocations(store: LibraryStore, record: LifeDexCardRecord) async throws -> [UUID: Location] {
    var locations: [UUID: Location] = [:]
    for entry in record.entries {
        guard let discovery = entry.state.discovery else { continue }
        for evidence in discovery.evidence where locations[entry.owner.id] == nil {
            try Task.checkCancellation()
            if evidence.kind == .observation {
                var exact = ObservationJournalFilter(); exact.observationID = evidence.recordID
                if let original = try await store.observationJournal(exact, limit: 1).entries.first,
                   original.observation.fields.observedOn == discovery.firstKnownOn, original.observation.fields.taxonID == record.id,
                   original.observers.contains(where: { $0.id == entry.owner.id }) { locations[entry.owner.id] = original.location }
            } else if evidence.kind == .photo {
                let photo = try await store.photoDetail(id: evidence.recordID).photo
                if photo.fields.photographerPersonID == entry.owner.id, let id = photo.fields.locationID {
                    locations[entry.owner.id] = try await store.locations(limit: 10_000).first { $0.id == id }
                }
            }
        }
    }
    return locations
}

extension IUCNStatus {
    private static let names = ["EX": "绝灭", "EW": "野外绝灭", "CR": "极危", "EN": "濒危", "VU": "易危", "NT": "近危", "LC": "无危", "DD": "数据缺乏", "NE": "未予评估"]
    static func name(of category: String) -> String { names[category].map { L(text: $0) } ?? category }
    var name: String { Self.name(of: category) }
    /// The Red List's own colours, so the categories read as they do everywhere else.
    static func colors(_ category: String) -> (fill: Color, text: Color) {
        func rgb(_ hex: Int) -> Color { Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
        let dark = rgb(0x0E2A0B)
        switch category {
        case "EX": return (rgb(0x000000), .white)
        case "EW": return (rgb(0x542344), .white)
        case "CR": return (rgb(0xD81E05), .white)
        case "EN": return (rgb(0xFC7F3F), rgb(0x2A1206))
        case "VU": return (rgb(0xF9E814), rgb(0x2A2600))
        case "NT": return (rgb(0xCCE226), rgb(0x232A06))
        case "LC": return (rgb(0x60C659), dark)
        default: return (rgb(0xD1D1C6), rgb(0x2A2A26))
        }
    }
}

/// The category's code alone in its colour, for the atlas ordered by conservation status; a hollow dash for a species
/// that is not assessed.
struct IUCNCodeChip: View {
    let category: String?
    var body: some View {
        let graded = category.flatMap(IUCNStatus.severity) != nil || category == "DD"
        let colors = IUCNStatus.colors(category ?? "")
        Text(graded ? category ?? "" : "–").font(AtlasStyle.Scale.badge).monospaced()
            .foregroundStyle(graded ? colors.text : AtlasStyle.Palette.faint)
            .padding(.horizontal, 5).frame(minWidth: 24, minHeight: 16)
            .background { if graded { Capsule().fill(colors.fill) } }
            .overlay { if !graded { Capsule().strokeBorder(AtlasStyle.Palette.ink.opacity(0.22), lineWidth: 1) } }
            .fixedSize()
            .accessibilityLabel(graded ? "IUCN " + IUCNStatus.name(of: category ?? "") : L("IUCN 等级未取得"))
    }
}
