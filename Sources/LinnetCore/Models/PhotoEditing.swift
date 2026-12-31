import Foundation

/// Explicit patches distinguish “leave as is” from clearing an optional value.
public enum FieldChange<Value: Equatable & Sendable>: Equatable, Sendable {
    case unchanged
    case set(Value)
    var isChanged: Bool { if case .set = self { return true }; return false }
    func applying(to value: Value) -> Value { if case .set(let replacement) = self { return replacement }; return value }
}

public enum PhotoTaxonChange: Equatable, Sendable {
    case identify(UUID, AssociationStatus)
    case remove(UUID)
    var taxonID: UUID { switch self { case .identify(let id, _), .remove(let id): id } }
}

public struct PhotoEdit: Equatable, Sendable {
    public var rating: FieldChange<Int64?> = .unchanged
    public var featured: FieldChange<Bool> = .unchanged
    public var personalRepresentative: FieldChange<Bool> = .unchanged
    public var title: FieldChange<String> = .unchanged
    public var description: FieldChange<String> = .unchanged
    public var photographerID: FieldChange<UUID> = .unchanged
    /// `.set(nil)` returns to the time read from the file.
    public var correctedCaptureLocal: FieldChange<String?> = .unchanged
    public var correctedOffsetMinutes: FieldChange<Int64?> = .unchanged
    public var cameraDeviceID: FieldChange<UUID?> = .unchanged
    public var nonBird: FieldChange<Bool> = .unchanged
    public var taxa: [PhotoTaxonChange] = []
    /// The species named in `taxa` take the place of those the photo has, instead of joining them.
    public var replacesTaxa = false
    public var addObservations: Set<UUID> = []
    public var removeObservations: Set<UUID> = []
    public init() {}
    public var isEmpty: Bool {
        !rating.isChanged && !featured.isChanged && !personalRepresentative.isChanged && !title.isChanged &&
        !description.isChanged && !photographerID.isChanged && !correctedCaptureLocal.isChanged && !correctedOffsetMinutes.isChanged && !cameraDeviceID.isChanged && !nonBird.isChanged && taxa.isEmpty && addObservations.isEmpty && removeObservations.isEmpty
    }
}

public struct PhotoEditToken: Equatable, Sendable {
    public let photoID: UUID
    public let revision: Int64
    let associationStamp: String
}

/// Photos given a species in one go, with what each was before, so it can be taken back whole.
public struct PhotoIdentification: Sendable {
    struct Before: Sendable { let links: [PhotoTaxon]; let nonBirdAt: String? }
    /// As the photos stood right after: a later change to any of them refuses the undo.
    let tokens: [PhotoEditToken]
    let before: [UUID: Before]
    public var count: Int { tokens.count }
    public var photoIDs: [UUID] { tokens.map(\.photoID) }
}

public struct IdentifiedPhotoTaxon: Identifiable, Equatable, Sendable {
    public var id: UUID { link.id }
    public let link: PhotoTaxon
    public let taxon: Taxon
}

public struct LinkedPhotoObservation: Identifiable, Equatable, Sendable {
    public var id: UUID { link.id }
    public let link: PhotoObservation
    public let observation: Observation
}

public struct PhotoDetail: Equatable, Sendable {
    public let photo: Photo
    public let taxa: [IdentifiedPhotoTaxon]
    public let observations: [LinkedPhotoObservation]
    public let editToken: PhotoEditToken
    /// Marked as not a bird: it is not among the works to identify.
    public var isNonBird = false
}

/// One word of a photo search: the photo matches it as text (file name, title, description, author, the library's own
/// species names), or shows one of these species (found by any name the app knows them by), or was taken on a day
/// matching one of these patterns: SQL LIKE on the local capture time, such as "2026-11-19%" or "____-11-%" (a place
/// becomes the days of its outings).
public struct PhotoSearchWord: Codable, Equatable, Sendable {
    public var text: String
    public var taxonIDs: [UUID]
    public var dayPatterns: [String]
    public init(text: String, taxonIDs: [UUID] = [], dayPatterns: [String] = []) {
        self.text = text; self.taxonIDs = taxonIDs; self.dayPatterns = dayPatterns
    }
}

public struct PhotoBrowseFilter: Codable, Equatable, Sendable {
    /// A transient deep link into one independent observation's linked works.
    public var observationID: UUID?
    /// Opt-in qualification for LifeDex activity navigation; optional preserves legacy preferences.
    public var lifeDexEvidenceOnly: Bool?
    public var personID: UUID?
    public var search = ""
    public var featuredOnly = false
    public var personalRepresentativesOnly = false
    public var mediaRole: MediaRole?
    public var identificationStatus: IdentificationStatus?
    public var taxonID: UUID?
    public var minimumRating: Int64?
    public var identificationStatuses: Set<IdentificationStatus> = []
    public var taxonIDs: Set<UUID> = []
    public var sort = PhotoSortField.priority
    public var direction = BrowseSortDirection.descending
    /// The search as the app understood it, one entry per word; when present it replaces `search`, and a photo must
    /// match every word.
    public var searchWords: [PhotoSearchWord]?
    public init() {}
    public var hasFilters: Bool {
        observationID != nil || lifeDexEvidenceOnly == true || featuredOnly || personalRepresentativesOnly || mediaRole != nil || identificationStatus != nil || taxonID != nil || minimumRating != nil || !identificationStatuses.isEmpty || !taxonIDs.isEmpty
    }
    public mutating func clearFilters() {
        let old = self; self = Self(); search = old.search; personID = old.personID; sort = old.sort; direction = old.direction
    }
}

public struct PhotoBrowsePage: Sendable {
    public let photos: [Photo]
    public let total: Int
}

public struct SpeciesFilter: Equatable, Sendable {
    public var personID: UUID?
    public var search = ""
    public var observedOnly = false
    public var photographedOnly = false
    public init() {}
}

public struct SpeciesEntry: Identifiable, Equatable, Sendable {
    public var id: UUID { taxon.id }
    public let taxon: Taxon
    public let observationCount: Int
    public let personalPhotoCount: Int
    public let referencePhotoCount: Int
    public let firstObservedOn: String?
    public let lastObservedOn: String?
    public let coverPhotoID: UUID?
}

public struct SpeciesPage: Sendable {
    public let entries: [SpeciesEntry]
    public let total: Int
}

public struct SpeciesDetail: Sendable {
    public let entry: SpeciesEntry
    public let names: [TaxonName]
    public let observations: ObservationJournalPage
    public let personalPhotos: PhotoBrowsePage
    public let referencePhotos: PhotoBrowsePage
    public let confirmedPersonalPhotoIDs: Set<UUID>
    /// Global cover stamp is independent of the current person perspective.
    public let coverStamp: String
    public let explicitCoverPhotoID: UUID?
}

public enum PhotoEditingError: Error, LocalizedError {
    case invalid(String)
    case stale
    public var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .stale: L("记录已有变更，请重新打开后再编辑。")
        }
    }
}
