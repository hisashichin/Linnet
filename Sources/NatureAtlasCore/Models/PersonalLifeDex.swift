import Foundation

public enum LifeDexError: Error, LocalizedError, Sendable {
    case invalidScope, stalePreview, missingEvidence, invalidConceptChange, corruptSequence, staleReidentification
    public var errorDescription: String? {
        switch self {
        case .invalidScope: "请选择明确的、启用的个人档案；测试归属不能初始化个人图鉴。"
        case .stalePreview: "图鉴证据或编号已变化，请重新生成预览。"
        case .missingEvidence: "未找到指定的原始证据。"
        case .invalidConceptChange: "请明确分类拆分或合并前后的物种及审核依据。"
        case .corruptSequence: "图鉴编号与序列不一致；请保留资料库并检查审计记录。"
        case .staleReidentification: "图鉴编号或记录已变化，无法沿用编号；请重新打开物种页查看。"
        }
    }
}

public enum LifeDexEvidenceKind: String, Codable, Sendable { case observation, photo }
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
    public let permanentNumber: Int
    public var formattedNumber: String { String(format: "No. %04d", permanentNumber) }
    public let awardedDiscovery: LifeDexDiscovery?
    public let state: LifeDexState
    public let representativePhoto: Photo?
    public let lastCommittedState: LifeDexState
    public var needsReconciliation: Bool { state != lastCommittedState }
}

public struct PersonalLifeDexPage: Sendable {
    public let personID: UUID
    public let isInitialized: Bool
    public let entries: [PersonalLifeDexEntry]
    public let total: Int
    public let nextNumber: Int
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

struct PreparedLifeDexPreview: Sendable { let preview: LifeDexPreview; let fingerprint: String }
