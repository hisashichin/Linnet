import Foundation

/// Stable product groups, independent of the number of populated taxonomy ranks.
public enum ObservationGroup: String, Codable, CaseIterable, Identifiable, Sendable {
    case birds, insects, mammals, reptiles, amphibians, fish, arachnids, crustaceans, molluscs, plants, fungi
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .birds: "鸟类"; case .insects: "昆虫"; case .mammals: "哺乳类"
        case .reptiles: "爬行类"; case .amphibians: "两栖类"; case .fish: "鱼类"
        case .arachnids: "蛛形类"; case .crustaceans: "甲壳类"; case .molluscs: "软体动物"
        case .plants: "植物"; case .fungi: "真菌"
        }
    }
    public static func resolve(className: String?, phylum: String?, kingdom: String?, source: DataSource, iconicName: String?) -> Self? {
        let classes: [String: Self] = [
            "aves": .birds, "insecta": .insects, "mammalia": .mammals, "reptilia": .reptiles,
            "amphibia": .amphibians, "actinopterygii": .fish, "actinopteri": .fish,
            "chondrichthyes": .fish, "elasmobranchii": .fish, "holocephali": .fish,
            "myxini": .fish, "petromyzontida": .fish, "cephalaspidomorphi": .fish,
            "dipnoi": .fish, "coelacanthimorpha": .fish, "arachnida": .arachnids,
            "malacostraca": .crustaceans, "branchiopoda": .crustaceans, "ostracoda": .crustaceans
        ]
        func normalized(_ text: String?) -> String { text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
        if let group = classes[normalized(className)] { return group }
        if normalized(phylum) == "mollusca" { return .molluscs }
        if normalized(phylum) == "crustacea" { return .crustaceans }
        if normalized(kingdom) == "plantae" { return .plants }
        if normalized(kingdom) == "fungi" { return .fungi }
        if source == .ebird { return .birds }
        if source == .inaturalist {
            let iconic: [String: Self] = ["aves": .birds, "insecta": .insects, "mammalia": .mammals,
                "reptilia": .reptiles, "amphibia": .amphibians, "actinopterygii": .fish,
                "arachnida": .arachnids, "mollusca": .molluscs, "plantae": .plants, "fungi": .fungi]
            return iconic[normalized(iconicName)]
        }
        return nil
    }
}

public struct ObservationGroupCount: Identifiable, Sendable {
    public var id: ObservationGroup { group }
    public let group: ObservationGroup
    public let recordCount: Int
}

public struct OverviewActivity: Identifiable, Sendable {
    public let id: String
    public let date: String
    public let observedTime: String?
    public let checklistID: UUID?
    public let sessionID: UUID?
    public let observationID: UUID
    public let recordCount: Int
    public let speciesCount: Int
    public let unresolvedCount: Int
    public let locationNames: [String]
    public let observerNames: [String]
    public let representativeNames: [String]
}
