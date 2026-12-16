import Foundation

public enum TaxonomyProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case ebird, inaturalist, gbif, catalogueOfLife, avilist
    public var id: String { rawValue }
    public var title: String {
        switch self { case .ebird: "eBird / Clements"; case .inaturalist: "iNaturalist"; case .gbif: "GBIF"; case .catalogueOfLife: "Catalogue of Life"; case .avilist: "AviList" }
    }
    public var isAuxiliary: Bool { self == .gbif || self == .catalogueOfLife || self == .avilist }
}

public enum TaxonomySyncError: Error, LocalizedError, Sendable {
    case invalidResponse(String), offline, http(Int), throttled, stalePreview, unsupportedVersion, unsafeIdentity, backupRequired
    public var errorDescription: String? {
        switch self {
        case .invalidResponse(let reason): "分类资料无效：" + reason
        case .offline: "当前使用离线资料；缺少的资料将在联网后重试。"
        case .http(let status): "分类服务暂不可用（HTTP \(status)），原始记录已保留。"
        case .throttled: "分类服务请求较多，已停止本轮请求；请稍后重试。"
        case .stalePreview: "分类、证据或名称偏好已变化，请重新检查更新。"
        case .unsupportedVersion: "没有该分类版本的可靠参考资料；保留原分类并等待核对。"
        case .unsafeIdentity: "物种身份存在冲突，不能自动更改。"
        case .backupRequired: "完整备份未完成，分类资料没有应用。"
        }
    }
}

public struct TaxonomyVernacularName: Codable, Equatable, Sendable, Identifiable {
    public var id: String { language + ":" + name }
    public let language: String
    public let name: String
    public init(language: String, name: String) { self.language = language; self.name = name }
}

public struct TaxonomyAncestor: Codable, Equatable, Sendable {
    public let externalID: String
    public let rank: String
    public let scientificName: String
    public init(externalID: String, rank: String, scientificName: String) { self.externalID = externalID; self.rank = rank; self.scientificName = scientificName }
}

/// A bounded public scientific record. No observation, location, media or account data is requested.
public struct TaxonomyRemoteRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String { provider.rawValue + ":" + externalID + ":" + version + ":" + payloadSHA256 }
    public let provider: TaxonomyProvider
    public let externalID: String
    public let version: String
    public var conceptID: String?
    public let scientificName: String
    public let rank: String
    public let status: String
    public let acceptedID: String?
    public let lineage: TaxonomicLineage
    public let ancestors: [TaxonomyAncestor]
    public let names: [TaxonomyVernacularName]
    public let sourceURL: URL
    public let license: String
    public let fetchedAt: String
    public let expiresAt: String
    public let payloadSHA256: String
    public let evidenceJSON: String
    public init(provider: TaxonomyProvider, externalID: String, version: String, conceptID: String? = nil,
                scientificName: String, rank: String, status: String, acceptedID: String? = nil,
                lineage: TaxonomicLineage, ancestors: [TaxonomyAncestor] = [], names: [TaxonomyVernacularName],
                sourceURL: URL, license: String, fetchedAt: Date = Date(), lifetime: TimeInterval = 30 * 86400, evidenceJSON: String) {
        self.provider = provider; self.externalID = externalID; self.version = version; self.conceptID = conceptID
        self.scientificName = scientificName; self.rank = rank; self.status = status; self.acceptedID = acceptedID
        self.lineage = lineage; self.ancestors = ancestors; self.names = names; self.sourceURL = sourceURL; self.license = license
        self.fetchedAt = RecordTimestamp.encode(fetchedAt); self.expiresAt = RecordTimestamp.encode(fetchedAt.addingTimeInterval(lifetime))
        self.evidenceJSON = evidenceJSON; payloadSHA256 = ImportCanonical.hash(Data(evidenceJSON.utf8))
    }
}

public struct TaxonomySyncTarget: Codable, Equatable, Sendable, Identifiable {
    public var id: String { provider.rawValue + ":" + (externalID ?? scientificName) + ":" + version }
    public let provider: TaxonomyProvider
    public let externalID: String?
    public let version: String
    public let conceptID: String?
    public let scientificName: String
    public let lineage: TaxonomicLineage
    public let taxonID: UUID?
    public init(provider: TaxonomyProvider, externalID: String?, version: String, conceptID: String? = nil,
                scientificName: String, lineage: TaxonomicLineage, taxonID: UUID?) {
        self.provider = provider; self.externalID = externalID; self.version = version; self.conceptID = conceptID
        self.scientificName = scientificName; self.lineage = lineage; self.taxonID = taxonID
    }
}

public struct TaxonomySyncCandidate: Codable, Equatable, Sendable {
    public let target: TaxonomySyncTarget
    public let record: TaxonomyRemoteRecord
    public init(target: TaxonomySyncTarget, record: TaxonomyRemoteRecord) { self.target = target; self.record = record }
}

public enum TaxonomyDifferenceKind: String, Codable, Sendable {
    case names, lineage, unchanged, newSpecies, synonym, identityConflict, nonSpecies, auxiliary, unresolved
    public var title: String {
        switch self { case .names: "名称补充"; case .lineage: "分类资料更新"; case .unchanged: "没有变化"; case .newSpecies: "可靠来源匹配"; case .synonym: "同义名／接受名待审核"; case .identityConflict: "物种概念冲突"; case .nonSpecies: "未明确到物种"; case .auxiliary: "辅助核对"; case .unresolved: "身份待核对" }
    }
}

public struct TaxonomyDifference: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let candidate: TaxonomySyncCandidate
    public let kind: TaxonomyDifferenceKind
    public let reason: String
    public let taxonID: UUID?
    public let before: TaxonFields?
    public let after: TaxonFields?
    public let isSafe: Bool
    public let freezesIdentity: Bool
}

public struct TaxonomySyncPreview: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let libraryID: UUID
    public let fingerprint: String
    public let createdAt: String
    public let rows: [TaxonomyDifference]
    public let warnings: [String]
    public var applicableCount: Int { rows.filter(\.isSafe).count }
    public var reviewCount: Int { rows.filter { !$0.isSafe && $0.kind != .auxiliary && $0.kind != .unchanged }.count }
}

public struct TaxonomySyncReceipt: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let appliedAt: String
    public let appliedTaxa: Int
    public let createdTaxa: Int
    public let associatedObservations: Int
    public let storedNames: Int
    public let pendingReviews: Int
    public let backupPath: String
    public var wasAlreadyApplied = false
}

public struct TaxonomySourceStatus: Sendable, Identifiable {
    public var id: String { provider.rawValue }
    public let provider: TaxonomyProvider
    public let versions: [String]
    public let lastFetchedAt: String?
    /// How many species (distinct identities) have a snapshot kept; each fetch adds its own snapshot.
    public let cachedRecords: Int
    public let bindings: Int
    public let pendingReviews: Int
}

public struct TaxonomyNameOption: Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let language: String
    public let source: String
    public let isPreferred: Bool
    public let sourceURL: URL?
    public let license: String?
    public let fetchedAt: String?
}

public struct TaxonomySyncSettings: Codable, Equatable, Sendable {
    /// On unless the person turned it off: new species in an import get their classification right away and reach the
    /// atlas. Only public species IDs and scientific names are queried.
    public var automaticAfterImport = true
    public var offlineOnly = false
    public init() {}
}

/// A taxonomy review that still waits on the person, with the eBird checklists whose records use its species.
public struct TaxonomyPendingReview: Identifiable, Equatable, Sendable {
    public struct Checklist: Equatable, Sendable, Identifiable {
        public var id: String { submissionID }
        public let submissionID: String
        public let date: String
        public let place: String?
        public var url: URL? { URL(string: "https://ebird.org/checklist/" + submissionID) }
    }
    public let id: String
    public let kind: TaxonomyDifferenceKind
    public let reason: String
    public let scientificName: String
    public let chineseName: String?
    public let checklists: [Checklist]
}
