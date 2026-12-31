import Foundation

public enum LifeDexError: Error, LocalizedError, Sendable {
    case invalidScope, stalePreview, missingEvidence, invalidConceptChange, corruptSequence
    public var errorDescription: String? {
        switch self {
        case .invalidScope: L("请选择启用的成员。")
        case .stalePreview: L("图鉴已有变更，请重试。")
        case .missingEvidence: L("未找到相应的记录。")
        case .invalidConceptChange: L("请选择拆分或合并前后的物种。")
        case .corruptSequence: L("图鉴编号不连续，请从备份恢复或联系开发者。")
        }
    }
}

/// `original`: an original named in the identification desk. Of a member's originals of one species only the first taken is kept, for a
/// species can have hundreds; naming it was the person's own decision, so it needs no assessment.
public enum LifeDexEvidenceKind: String, Codable, Sendable { case observation, photo, original }
public enum LifeDexEvidenceDisposition: String, Codable, Sendable { case verified, excludedTest, needsReview }

public struct LifeDexEvidenceSelection: Codable, Equatable, Sendable {
    public let kind: LifeDexEvidenceKind
    public let recordID: UUID
    public init(kind: LifeDexEvidenceKind, recordID: UUID) { self.kind = kind; self.recordID = recordID }
}

public struct LifeDexEvidenceAssessment: Codable, Equatable, Sendable {
    public let kind: LifeDexEvidenceKind
    public let recordID: UUID
    public let disposition: LifeDexEvidenceDisposition
    public let sourceFingerprint: String
    public let reason: String
    public let assessedAt: String
    public let revision: Int64
}

public struct LifeDexReviewItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String { [personID?.uuidString ?? "unassigned", taxonID?.uuidString ?? "unclassified", evidenceKind?.rawValue ?? "taxon", recordID?.uuidString ?? "", reason].joined(separator: ":") }
    public let personID: UUID?
    public let taxonID: UUID?
    public let evidenceKind: LifeDexEvidenceKind?
    public let recordID: UUID?
    public let reason: String
}

public struct LifeDexEvidence: Codable, Equatable, Sendable {
    public let kind: LifeDexEvidenceKind
    public let recordID: UUID
    public let localDate: String?
    public let sourceFingerprint: String
}

public struct LifeDexDiscovery: Codable, Equatable, Sendable {
    /// Calendar date in the evidence's original local calendar; no timezone is fabricated.
    public let firstKnownOn: String
    public let evidence: [LifeDexEvidence]
    public let hasUndatedEvidence: Bool
}

public struct LifeDexState: Codable, Equatable, Sendable {
    public let observed: Bool
    public let photographed: Bool
    public let discovery: LifeDexDiscovery?
    public let evidence: [LifeDexEvidence]
    public let representativePhotoID: UUID?
    public let reviewReasons: [String]
    public var canAllocateNumber: Bool { (observed || photographed) && discovery != nil && !reviewReasons.contains("date_conflict") && !reviewReasons.contains("concept_change") }
}

public struct LifeDexEntryProposal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let personID: UUID
    public let taxonID: UUID
    public let permanentNumber: Int
    public let isNew: Bool
    public let state: LifeDexState
}

public struct LifeDexPersonPreview: Codable, Equatable, Sendable {
    public let person: Person
    public let isInitialization: Bool
    public let nextNumberBefore: Int
    public let nextNumberAfter: Int
    public let newEntries: Int
    public let updatedEntries: Int
}

public struct LifeDexPreview: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let libraryID: UUID
    public let policyVersion: String
    public let createdAt: String
    public let people: [LifeDexPersonPreview]
    public let entries: [LifeDexEntryProposal]
    public let reviews: [LifeDexReviewItem]
    public var newEntryCount: Int { entries.filter(\.isNew).count }
    public var changedEntryCount: Int { people.reduce(0) { $0 + $1.updatedEntries } }
    /// The same plan with only these species, and what there is to ask about them.
    func keeping(_ entries: [LifeDexEntryProposal]) -> LifeDexPreview {
        let species = Set(entries.map { LifeDexOwnerTaxon(personID: $0.personID, taxonID: $0.taxonID) })
        return LifeDexPreview(id: id, libraryID: libraryID, policyVersion: policyVersion, createdAt: createdAt, people: people, entries: entries, reviews: reviews.filter { review in
            guard let person = review.personID, let taxon = review.taxonID else { return false }
            return species.contains(LifeDexOwnerTaxon(personID: person, taxonID: taxon))
        })
    }
}

public struct LifeDexApplyReceipt: Codable, Sendable {
    public let preview: LifeDexPreview
    public let appliedAt: String
    public var wasAlreadyApplied = false
}

public struct PersonalLifeDexEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let owner: Person
    public let taxon: Taxon
    /// Its place among the owner's species by when each was first seen; another one after an earlier sighting is added. Kept, but not shown,
    /// while nothing dates the species (`counts`).
    public let number: Int
    public var formattedNumber: String { String(format: "No. %04d", number) }
    public let awardedDiscovery: LifeDexDiscovery?
    public let state: LifeDexState
    /// Whether it is among the species counted: one without a record or photo that dates it waits for an answer (待核对).
    public var counts: Bool { state.discovery != nil }
    public let representativePhoto: Photo?
    /// The photos nobody has put above each other (no cover marked, featured alike, as many stars), the representative one among them;
    /// empty when it is the only one.
    public let equalPhotos: [Photo]
    public let lastCommittedState: LifeDexState
    public var needsReconciliation: Bool { state != lastCommittedState }
}

public struct PersonalLifeDexPage: Sendable {
    public let personID: UUID
    public let isInitialized: Bool
    public let entries: [PersonalLifeDexEntry]
    public let total: Int
}

public struct JointLifeDexEntry: Sendable, Identifiable {
    public var id: UUID { taxon.id }
    public let taxon: Taxon
    /// Personal ledgers only. Deliberately no joint permanent number.
    public let personalEntries: [PersonalLifeDexEntry]
}

public enum LifeDexConceptChangeKind: String, Codable, Sendable { case split, merge }
public struct LifeDexConceptChange: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let kind: LifeDexConceptChangeKind
    public let fromTaxonIDs: [UUID]
    public let toTaxonIDs: [UUID]
    public let reason: String
    public let recordedAt: String
}

/// `fingerprint`: of every record when the plan was made, for one that waits to be looked at; none for one applied at once.
struct PreparedLifeDexPreview: Sendable { let preview: LifeDexPreview; let fingerprint: String?; let state: DatabaseState }
/// How much a connection has written and what it has seen others write.
struct DatabaseState: Equatable, Sendable { let changes: Int64; let version: Int64 }
