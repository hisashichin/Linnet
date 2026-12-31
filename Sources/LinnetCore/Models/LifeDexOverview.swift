import Foundation

/// The atlas as one read of the library gives it: the numbered species of each member, and what is left to ask about.
public struct LifeDexOverview: Sendable {
    public let joint: [JointLifeDexEntry]
    public let questions: [LifeDexQuestion]
    public let initializedPeople: Set<UUID>
}

/// What the app cannot settle by itself about one member's species. Numbering, checking and backing up are automatic
/// (`autoAdmitLifeDex`), and one dated record that counts is enough for no question to be asked; only when there is none
/// does this say why. Meanwhile it is not counted among the species and shows no number; the place it had is kept for it.
public struct LifeDexQuestion: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        /// The only photo there is has no capture time, or two that name different days.
        case captureTimeMissing, captureDateConflict
        case photoMissing
        /// eBird has split, lumped or renamed the species.
        case taxonomyChanged
        /// The records' name and the species do not agree, or the library holds the species twice.
        case nameMismatch
    }
    public let personID: UUID
    public let taxon: Taxon
    /// Nil while nothing dates the species.
    public let number: Int?
    public let kind: Kind
    /// The photo to open for the first three.
    public let photoID: UUID?
    public var id: String { personID.uuidString + taxon.id.uuidString }
}
