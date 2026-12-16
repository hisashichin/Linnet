import Foundation

public struct LifeDexOverview: Sendable {
    public let joint: [JointLifeDexEntry]
    /// Seen or photographed, but nobody in scope has a number for it yet.
    public let waitingTaxonIDs: Set<UUID>
    public let reviews: [LifeDexReviewItem]
    public let initializedPeople: Set<UUID>
}
