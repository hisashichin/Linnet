import Foundation

/// Portable, strongly typed entity envelopes. Fields are separate from identity/revision.
public struct ArchiveRecord<Fields: Codable & Equatable & Sendable>: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let fields: Fields
    public let metadata: RecordMetadata
}

public enum DataSource: String, Codable, CaseIterable, Sendable { case manual, ebird, inaturalist }
public enum IdentificationStatus: String, Codable, Sendable { case unidentified, candidate, confirmed }
public enum TaxonRank: String, Codable, Sendable { case kingdom, phylum, `class`, order, family, genus, species, subspecies, unknown }
public enum TaxonStatus: String, Codable, Sendable { case accepted, synonym, unresolved }
public enum MappingStatus: String, Codable, Sendable { case pending, confirmed, rejected }
public enum CoordinatePrecision: String, Codable, Sendable { case precise, approximate, obscured, withheld, unknown }
public enum MediaRole: String, Codable, Sendable { case personal; case externalReference = "external_reference" }
public enum PhotoFileState: String, Codable, Sendable { case pending, ready, missing }
/// Where a work's file is kept: inside the library (copied in by the import of old), or in its photographer's works folder.
public enum PhotoStorage: String, Codable, Sendable { case library, folder }
public enum NameKind: String, Codable, Sendable { case common, scientific, synonym }
public enum NameLanguage: String, Codable, Sendable { case chinese = "zh-Hans", japanese = "ja", english = "en"
    /// Whether a bird's name is written in this language, told by its letters: of eBird's 11,000 species every Japanese name has kana in
    /// it and no Chinese one has. A name in neither, English or any other, counts as English.
    public func writes(_ name: String) -> Bool {
        var kana = false, han = false
        for scalar in name.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FA, 0x31F0...0x31FF, 0xFF66...0xFF9D: kana = true
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: han = true
            default: break
            }
        }
        return switch self { case .japanese: kana; case .chinese: han && !kana; case .english: !han && !kana }
    }
}
public enum AssociationStatus: String, Codable, Sendable { case candidate, confirmed }

public enum IndividualCount: Codable, Equatable, Sendable {
    case exact(Int64)
    case unknown
    case notRecorded
}

public struct SourceAccountFields: Codable, Equatable, Sendable {
    public var personID: UUID
    public var source: DataSource
    public var username: String
    public var externalUserID: String?
    public var isActive = true
    public init(personID: UUID, source: DataSource, username: String) {
        self.personID = personID; self.source = source; self.username = username
    }
}
public typealias SourceAccount = ArchiveRecord<SourceAccountFields>

public struct TaxonomicLineage: Codable, Equatable, Sendable {
    public var kingdom: String?
    public var phylum: String?
    public var className: String?
    public var orderName: String?
    public var family: String?
    public var genus: String?
    public var speciesEpithet: String?
    public init() {}
}

public struct TaxonFields: Codable, Equatable, Sendable {
    public var scientificName: String
    public var chineseName: String?
    public var japaneseName: String?
    public var englishName: String?
    public var lineage = TaxonomicLineage()
    public var rank: TaxonRank = .species
    public var classificationSource = "manual"
    public var status: TaxonStatus = .unresolved
    public init(scientificName: String) { self.scientificName = scientificName }

    public func displayName(preferredLanguages: [NameLanguage]) -> String {
        for language in preferredLanguages {
            let name: String?
            switch language {
            case .chinese: name = chineseName
            case .japanese: name = japaneseName
            case .english: name = englishName
            }
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        }
        return scientificName
    }
}
public typealias Taxon = ArchiveRecord<TaxonFields>

public struct TaxonNameFields: Codable, Equatable, Sendable {
    public var taxonID: UUID
    public var name: String
    public var language: String
    public var kind: NameKind
    public var source: String
    public init(taxonID: UUID, name: String, language: String, kind: NameKind, source: String) {
        self.taxonID = taxonID; self.name = name; self.language = language; self.kind = kind; self.source = source
    }
}
public typealias TaxonName = ArchiveRecord<TaxonNameFields>

public struct TaxonMappingFields: Codable, Equatable, Sendable {
    public var source: DataSource
    public var sourceTaxonID: String?
    public var taxonomyVersion = ""
    public var originalScientificName: String
    public var originalCommonName: String?
    public var taxonID: UUID?
    public var status: MappingStatus = .pending
    public init(source: DataSource, originalScientificName: String) {
        self.source = source; self.originalScientificName = originalScientificName
    }
}
public typealias TaxonSourceMapping = ArchiveRecord<TaxonMappingFields>

public struct LocationFields: Codable, Equatable, Sendable {
    public var name: String
    public var latitude: Double?
    public var longitude: Double?
    public var accuracyMeters: Double?
    public var coordinatePrecision: CoordinatePrecision = .unknown
    public var source: DataSource = .manual
    public var sourceLocationID: String?
    public init(name: String) { self.name = name }
}
public typealias Location = ArchiveRecord<LocationFields>

public struct FieldSessionFields: Codable, Equatable, Sendable {
    /// Date-only and wall-clock strings never acquire the current Mac's timezone.
    public var activityDate: String
    public var startTime: String?
    public var endTime: String?
    public var utcOffsetMinutes: Int64?
    public var locationID: UUID?
    public var notes = ""
    public init(activityDate: String) { self.activityDate = activityDate }
}
public typealias FieldSession = ArchiveRecord<FieldSessionFields>

public struct ChecklistFields: Codable, Equatable, Sendable {
    public var sourceAccountID: UUID
    public var submissionID: String
    public var sessionID: UUID?
    public var locationID: UUID?
    public var observedOn: String
    public var observedTime: String?
    public var utcOffsetMinutes: Int64?
    public var protocolName = ""
    public var durationMinutes: Double?
    public var numberOfObservers: Int64?
    public var comments = ""
    public var rawPayload = "{}"
    public init(sourceAccountID: UUID, submissionID: String, observedOn: String) {
        self.sourceAccountID = sourceAccountID; self.submissionID = submissionID; self.observedOn = observedOn
    }
}
public typealias Checklist = ArchiveRecord<ChecklistFields>

public struct ObservationFields: Codable, Equatable, Sendable {
    public var source: DataSource = .manual
    public var sourceAccountID: UUID?
    public var sourceRecordID: String?
    /// eBird row identity within a Checklist, supplied by a future source adapter.
    public var sourceItemKey = ""
    public var checklistID: UUID?
    public var sessionID: UUID?
    public var taxonID: UUID?
    public var identificationStatus: IdentificationStatus = .unidentified
    public var originalScientificName: String?
    public var originalCommonName: String?
    public var originalTaxonID: String?
    public var observedOn: String
    public var observedTime: String?
    public var utcOffsetMinutes: Int64?
    public var locationID: UUID?
    public var count: IndividualCount = .notRecorded
    public var rawCount: String?
    public var qualityGrade: String?
    public var observationURL: String?
    public var description = ""
    public var rawPayload = "{}"
    public init(observedOn: String) { self.observedOn = observedOn }
}
public typealias Observation = ArchiveRecord<ObservationFields>

public struct PhotoFields: Codable, Equatable, Sendable {
    public var mediaRole: MediaRole = .personal
    /// Metadata registration is pending until the file service verifies the JPEG.
    public var fileState: PhotoFileState = .pending
    public var originalFilename: String
    public var storedFilename: String
    public var relativePath: String
    public var sha256: String
    public var photographerPersonID: UUID?
    public var cameraDeviceID: UUID?
    public var locationID: UUID?
    public var originalEXIFDateTime: String?
    public var captureLocal: String?
    public var utcOffsetMinutes: Int64?
    public var subsecond: String?
    public var correctedCaptureLocal: String?
    public var correctedOffsetMinutes: Int64?
    public var pixelWidth: Int64?
    public var pixelHeight: Int64?
    public var fileSize: Int64?
    public var exifJSON = "{}"
    public var rating: Int64?
    public var isFeatured = false
    public var isPersonalRepresentative = false
    public var title = ""
    public var description = ""
    public var identificationStatus: IdentificationStatus = .unidentified
    public var visibility = "private"
    public var externalAuthor: String?
    public var externalSourceURL: String?
    public var externalLicense: String?
    public var externalLicenseURL: String?
    /// Where the work's file is, relative to its photographer's works folder (成片文件夹), when it stays where the person
    /// keeps it; nil for a work whose file is kept inside the library (`relativePath`). A work in a folder is never copied,
    /// moved or rewritten; its `relativePath` is then only a key (`Photos/@folder/<id>/<file name>`), no file is there.
    public var folderPath: String?
    /// The folder file's modification time (milliseconds since 1970) when last read.
    public var folderModifiedMs: Int64?
    public var storage: PhotoStorage { folderPath == nil ? .library : .folder }
    public init(originalFilename: String, storedFilename: String, relativePath: String, sha256: String) {
        self.originalFilename = originalFilename; self.storedFilename = storedFilename
        self.relativePath = relativePath; self.sha256 = sha256
    }
}
public typealias Photo = ArchiveRecord<PhotoFields>

public struct ParticipantFields: Codable, Equatable, Sendable {
    public var sessionID: UUID
    public var personID: UUID
    public init(sessionID: UUID, personID: UUID) { self.sessionID = sessionID; self.personID = personID }
}
public typealias SessionParticipant = ArchiveRecord<ParticipantFields>

public struct ObserverFields: Codable, Equatable, Sendable {
    public var observationID: UUID
    public var personID: UUID
    public init(observationID: UUID, personID: UUID) { self.observationID = observationID; self.personID = personID }
}
public typealias ObservationObserver = ArchiveRecord<ObserverFields>

public struct PhotoTaxonFields: Codable, Equatable, Sendable {
    public var photoID: UUID
    public var taxonID: UUID
    public var status: AssociationStatus
    public var isRepresentative = false
    public init(photoID: UUID, taxonID: UUID, status: AssociationStatus) {
        self.photoID = photoID; self.taxonID = taxonID; self.status = status
    }
}
public typealias PhotoTaxon = ArchiveRecord<PhotoTaxonFields>

public struct PhotoObservationFields: Codable, Equatable, Sendable {
    public var photoID: UUID
    public var observationID: UUID
    public init(photoID: UUID, observationID: UUID) { self.photoID = photoID; self.observationID = observationID }
}
public typealias PhotoObservation = ArchiveRecord<PhotoObservationFields>

public struct PhotoSessionFields: Codable, Equatable, Sendable {
    public var photoID: UUID
    public var sessionID: UUID
    public init(photoID: UUID, sessionID: UUID) { self.photoID = photoID; self.sessionID = sessionID }
}
public typealias PhotoSession = ArchiveRecord<PhotoSessionFields>

public struct ArchiveInventory: Sendable, Equatable {
    public let sourceAccounts: Int
    public let taxa: Int
    public let locations: Int
    public let fieldSessions: Int
    public let checklists: Int
    public let observations: Int
    public let photoRecords: Int
}

public struct ObservationSummary: Sendable, Equatable {
    public let recordCount: Int
    public let observedSpeciesCount: Int
    public let knownCountSubtotal: Int64
    public let unknownCountRecords: Int
    public let unrecordedCountRecords: Int
}
