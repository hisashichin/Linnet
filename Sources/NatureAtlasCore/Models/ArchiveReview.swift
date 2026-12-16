import Foundation

public struct StatisticsFilter: Equatable, Sendable {
    public var personID: UUID?
    public var year: Int?
    public init(personID: UUID? = nil, year: Int? = nil) { self.personID = personID; self.year = year }
}

public struct ArchiveStatistics: Equatable, Sendable {
    public let observationRecords: Int
    public let observedSpecies: Int
    public let photographedSpecies: Int
    public let personalPhotos: Int
    public let featuredPhotos: Int
    public let undatedPersonalPhotos: Int
    public let registeredEvents: Int
    public let ungroupedObservationRecords: Int
    public let checklistRecords: Int
    public let unresolvedObservationRecords: Int
    public let exactCountRecords: Int
    public let knownCountSubtotal: Int64?
    public let unknownCountRecords: Int
    public let unrecordedCountRecords: Int
}

public struct PersonStatistics: Identifiable, Sendable {
    public var id: UUID { person.id }
    public let person: Person
    public let summary: ArchiveStatistics
}

public struct AnnualSpeciesCount: Identifiable, Sendable {
    public var id: Int { year }
    public let year: Int
    public let newSpecies: Int
}

public struct StatisticsReport: Sendable {
    public let summary: ArchiveStatistics
    public let people: [PersonStatistics]
    public let observedGroups: [ObservationGroupCount]
    public let unclassifiedGroupRecords: Int
    public let regions: [LocationRegionCoverage]
    public let unassignedRegionRecords: Int
    public let annualNewSpecies: [AnnualSpeciesCount]
    public let availableYears: [Int]
}

public struct LifeListEntry: Identifiable, Sendable {
    public var id: UUID { taxon.id }
    public let taxon: Taxon
    public let firstObservedOn: String
    public let lastObservedOn: String
    public let periodObservationCount: Int
}

public struct LifeListPage: Sendable {
    public let entries: [LifeListEntry]
    public let total: Int
}

public enum InboxCategory: String, CaseIterable, Identifiable, Sendable {
    case unassociatedPhotos, unidentifiedPhotos, candidatePhotos, missingDates, missingDevices
    case unlinkedObservations, observationCandidates, unconfirmedObservations, pendingMappings, importIssues, sourceConflicts
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .unassociatedPhotos: "未关联照片"
        case .unidentifiedPhotos: "未鉴定照片"
        case .candidatePhotos: "候选物种鉴定"
        case .missingDates: "缺少拍摄日期"
        case .missingDevices: "未知拍摄设备"
        case .unlinkedObservations: "尚未关联观察"
        case .observationCandidates: "候选观察匹配"
        case .unconfirmedObservations: "观察分类待确认"
        case .pendingMappings: "待确认来源名称"
        case .importIssues: "导入异常"
        case .sourceConflicts: "来源冲突与保留变化"
        }
    }
}

public struct InboxFilter: Equatable, Sendable {
    public var personID: UUID?
    public var includeExternalReferences = false
    public init(personID: UUID? = nil, includeExternalReferences: Bool = false) {
        self.personID = personID; self.includeExternalReferences = includeExternalReferences
    }
}

public struct InboxCount: Identifiable, Sendable {
    public var id: InboxCategory { category }
    public let category: InboxCategory
    public let count: Int
}

public struct InboxEntry: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let photoID: UUID?
    public let observationID: UUID?
    public let mappingID: UUID?
    public let photoImportBatchID: UUID?
    public let observationImportBatchID: UUID?
}

public struct InboxPage: Sendable {
    public let entries: [InboxEntry]
    public let total: Int
}

public struct ObservationMatchCandidate: Identifiable, Sendable {
    public var id: UUID { entry.id }
    public let entry: ObservationJournalEntry
    public let reasons: [String]
}

public struct LocationMapEntry: Identifiable, Sendable {
    public var id: UUID { location.id }
    public let location: Location
    public let observationCount: Int
    public let confirmedSpeciesCount: Int
    public let firstObservedOn: String?
    public let lastObservedOn: String?
    public var hasDisplayableCoordinates: Bool {
        location.fields.coordinatePrecision != .withheld && location.fields.latitude != nil && location.fields.longitude != nil
    }
}

public struct LocationMapPage: Sendable {
    public let entries: [LocationMapEntry]
    public let total: Int
    public let locatedCount: Int
    public let observationsWithoutLocation: Int
    /// Full filtered overview; omitted on requests for an additional list page.
    public let overview: LocationMapOverview?
}
