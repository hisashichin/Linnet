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
        case .unassociatedPhotos: L("未关联照片")
        case .unidentifiedPhotos: L("未鉴定照片")
        case .candidatePhotos: L("候选物种鉴定")
        case .missingDates: L("缺少拍摄日期")
        case .missingDevices: L("相机未记录")
        case .unlinkedObservations: L("尚未关联观察")
        case .observationCandidates: L("候选观察匹配")
        case .unconfirmedObservations: L("记录的物种待确认")
        case .pendingMappings: L("名称待对照")
        case .importIssues: L("导入异常")
        case .sourceConflicts: L("与清单不一致")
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
    /// The line of the checklist file it is about.
    public var source: CSVSourceLine? = nil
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
