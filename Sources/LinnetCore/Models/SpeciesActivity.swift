import Foundation

/// Browsing scope, never a login identity or a third LifeDex ledger.
public enum SpeciesActivityScope: Codable, Equatable, Hashable, Sendable {
    case person(UUID)
    case joint
}

public enum SpeciesActivityStatus: String, Codable, Sendable {
    case complete, needsReview, taxonUnavailable
}

public struct SpeciesActivitySummary: Equatable, Sendable, Identifiable {
    public var id: UUID { taxonID }
    public let taxonID: UUID
    public let scope: SpeciesActivityScope
    public let personIDs: [UUID]
    /// Nil means an unavailable Taxon, not zero evidence. Query failures throw.
    public let observationCount: Int?
    public let personalPhotoCount: Int?
    public let pendingObservationCount: Int
    public let pendingPhotoCount: Int
    public let reviewReasons: [String]
    public let status: SpeciesActivityStatus
    public let initializedPersonIDs: Set<UUID>
}

struct SpeciesActivityEvidence {
    var observations: Set<UUID> = []
    var photos: Set<UUID> = []
    var pendingObservations: Set<UUID> = []
    var pendingPhotos: Set<UUID> = []
    var reasons: Set<String> = []
}
