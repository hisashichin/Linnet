import Foundation

public struct LocationMapPoint: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let precision: CoordinatePrecision
    public let observationCount: Int
}

public struct LocationRegionCoverage: Identifiable, Sendable {
    public var id: String { code }
    public let code: String
    public let observationCount: Int
    public var localizedName: String { Locale.current.localizedString(forRegionCode: code) ?? code }
}

public struct LocationMapOverview: Sendable {
    public let points: [LocationMapPoint]
    public let regions: [LocationRegionCoverage]
    public let unassignedObservationCount: Int
    public static let empty = LocationMapOverview(points: [], regions: [], unassignedObservationCount: 0)
}

/// Use explicit source region codes only. Never infer a country from a name or coordinate.
enum MapRegionCode {
    private static let valid = Set(Locale.Region.isoRegions.map(\.identifier)).union(["XK"])

    static func normalize(_ hint: String?, source: DataSource, isSubdivision: Bool) -> String? {
        guard let hint else { return nil }
        let text = hint.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let code = isSubdivision && source == .ebird ? String(text.split(separator: "-", omittingEmptySubsequences: false).first ?? "") : text
        guard code.count == 2, valid.contains(code) else { return nil }
        return code
    }
}
