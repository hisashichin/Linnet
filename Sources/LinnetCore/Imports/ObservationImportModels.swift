import Foundation
import CryptoKit

public enum ObservationImportError: Error, LocalizedError, Sendable, Equatable {
    case unsafeFile, unsupportedEncoding, limitExceeded, unknownFormat, lifeList, missingSelection, stalePreview, sourceChanged
    case malformed(Int, String)
    case invalid(String)
    /// Nearly a MyEBirdData: these columns of it are not there.
    case missingColumns([String])
    /// MyEBirdData by its checklist numbers, under a header that cannot be used, with a row that is not as eBird's are.
    case unfamiliarLayout(line: Int, String)

    public var errorDescription: String? {
        switch self {
        case .unsafeFile: L("无法读取此文件，请选择本机的 CSV 文件。")
        case .unsupportedEncoding: L("无法识别文件的文字编码，请使用从 eBird 直接下载的文件。")
        case .limitExceeded: L("文件过大，上限为 50 MB 或 10 万行。")
        case .unknownFormat: L("无法识别此文件，请选择从 eBird 下载的 MyEBirdData（ZIP 或 CSV）。")
        case .lifeList: L("此文件是物种汇总，不含各次记录。请选择 MyEBirdData。")
        case .missingSelection: L("请选择来源账号。")
        case .stalePreview: L("资料库已有变更，请重新选择文件。")
        case .sourceChanged: L("文件已有变更，请重新选择。")
        case .malformed(let line, let reason): L("第 \(line) 行：\(reason)")
        case .invalid(let reason): reason
        case .unfamiliarLayout(let line, let column): L("表头无法识别，第 \(line) 行的\(column)也与 eBird 的格式不符，eBird 的导出格式可能有变更。")
        case .missingColumns(let names): L("缺少 \(names.joined(separator: L("、"))) 列，请选择从 eBird 下载的完整 MyEBirdData（ZIP 或 CSV）。")
        }
    }
}

public enum ObservationCSVFormat: String, Codable, Sendable {
    case ebirdMyData, ebirdLifeList, inaturalist
    public var title: String {
        switch self { case .ebirdMyData: "eBird MyEBirdData"; case .ebirdLifeList: L("eBird / Life List 汇总"); case .inaturalist: "iNaturalist Observation" }
    }
    public var source: DataSource { self == .inaturalist ? .inaturalist : .ebird }
}

public struct CSVObservationRow: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let line: Int
    public let raw: [String: String]
    public var observation: ObservationFields?
    public var checklist: ChecklistFields?
    public var location: LocationFields?
    public var sourceUsername: String?
    public var sourceUserID: String?
    public var taxonomyVersion = ""
    public var issue: String?
    public var warnings: [String] = []
}

public struct ObservationImportFile: Sendable {
    public let url: URL?
    public let filename: String
    public let sha256: String
    public let format: ObservationCSVFormat
    public let encoding: String
    public let headers: [String]
    public let fieldMapping: [String: String]
    public let rows: [CSVObservationRow]
}

public enum ObservationChangePolicy: String, CaseIterable, Codable, Sendable {
    case keepExisting, updateSource, reconcileChecklists
    public var title: String {
        switch self {
        case .keepExisting: L("保留已有记录")
        case .updateSource: L("仅更新内容（不作废已有记录）")
        case .reconcileChecklists: L("以文件为准（更名的沿用原记录，文件中没有的作废）")
        }
    }
    public var writesChanges: Bool { self != .keepExisting }
}

public enum ObservationImportDisposition: String, Codable, Sendable {
    case new, duplicate, changed, conflict, invalid
    public var title: String {
        switch self { case .new: L("新增"); case .duplicate: L("已存在"); case .changed: L("有变更"); case .conflict: L("冲突，保留原记录"); case .invalid: L("需要修正") }
    }
}

public struct ObservationImportPreviewRow: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let disposition: ObservationImportDisposition
    public let message: String?
    public let existingObservationID: UUID?
    public let existingRevision: Int64?
    public let checklistID: UUID?
    public let checklistRevision: Int64?
    public let mappingID: UUID?
    public let mappingRevision: Int64?
    public let taxonID: UUID?
}

/// One stored eBird entry that the file no longer lists under the same identity.
public struct ObservationReconciliation: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case renamed, withdrawn }
    public var id: UUID { observationID }
    public let observationID: UUID
    public let revision: Int64
    public let kind: Kind
    public let submissionID: String
    public let observedOn: String
    public let oldName: String
    public let newName: String?
    public let rowID: Int?
    public let reason: String
}

public struct WithdrawnObservation: Identifiable, Sendable {
    public var id: UUID { observation.id }
    public let observation: Observation
    public let reason: String
    public let bySource: Bool
    public let withdrawnAt: String
}

/// How a MyEBirdData file compares with the checklists the chosen account already has in the library: the ground for
/// asking before an import that may be the wrong file (another member's download, or an older one).
public struct ObservationAccountComparison: Codable, Equatable, Sendable {
    /// The account's checklists in the library that still have records (not withdrawn).
    public let storedChecklists: Int
    /// Of those, how many the file lists too.
    public let sharedChecklists: Int
    /// The latest day among them, yyyy-MM-dd.
    public let storedLatestDate: String?
    /// The latest day in the file, yyyy-MM-dd.
    public let fileLatestDate: String?
    public init(storedChecklists: Int = 0, sharedChecklists: Int = 0, storedLatestDate: String? = nil, fileLatestDate: String? = nil) {
        self.storedChecklists = storedChecklists; self.sharedChecklists = sharedChecklists
        self.storedLatestDate = storedLatestDate; self.fileLatestDate = fileLatestDate
    }
}

/// Why a file may not be the account's latest complete download. Asked about before importing; never refused.
public enum ObservationImportDoubt: Equatable, Sendable {
    /// None of the account's checklists in the library is in the file: likely another member's download.
    case noSharedChecklist(stored: Int)
    /// The file ends before the account's latest checklist in the library: likely an older download.
    case olderFile(fileLatest: String, storedLatest: String)
}

public struct ObservationImportPlan: Sendable {
    public let file: ObservationImportFile
    public let libraryID: UUID
    public let accountID: UUID
    public let observerIDs: [UUID]
    public let policy: ObservationChangePolicy
    public let rows: [ObservationImportPreviewRow]
    /// Always computed for review; written only under `.reconcileChecklists`.
    public let reconciliations: [ObservationReconciliation]
    public var comparison = ObservationAccountComparison()
    let signature: String
    /// Set for a MyEBirdData file that does not look like the account's latest complete download.
    public var doubt: ObservationImportDoubt? {
        guard file.format == .ebirdMyData, comparison.storedChecklists > 0 else { return nil }
        if comparison.sharedChecklists == 0 { return .noSharedChecklist(stored: comparison.storedChecklists) }
        if let file = comparison.fileLatestDate, let stored = comparison.storedLatestDate, file < stored { return .olderFile(fileLatest: file, storedLatest: stored) }
        return nil
    }
    /// The records this import will withdraw: only under 按文件核对, which writes the withdrawals.
    public var withdrawalsApplied: Int { policy == .reconcileChecklists ? withdrawalCount : 0 }
    /// Importing asks first when it withdraws records, or when the file may be the wrong one (its new species would get
    /// permanent numbers, which cannot be taken back).
    public var needsConfirmation: Bool { doubt != nil || withdrawalsApplied > 0 }
    public var renameCount: Int { reconciliations.filter { $0.kind == .renamed }.count }
    public var withdrawalCount: Int { reconciliations.filter { $0.kind == .withdrawn }.count }
    public var missingChecklistCount: Int { Set(reconciliations.filter { $0.reason == L("文件中已无此清单") }.map(\.submissionID)).count }
    public var newCount: Int { rows.filter { $0.disposition == .new }.count }
    public var duplicateCount: Int { rows.filter { $0.disposition == .duplicate }.count }
    public var changedCount: Int { rows.filter { $0.disposition == .changed }.count }
    /// Of those, the ones this import writes: none where what the library has is kept.
    public var changesApplied: Int { policy.writesChanges ? changedCount : 0 }
    public var conflictCount: Int { rows.filter { $0.disposition == .conflict }.count }
    public var invalidCount: Int { rows.filter { $0.disposition == .invalid }.count }
    public var pendingMappingCount: Int { rows.filter { $0.taxonID == nil && $0.disposition != .invalid }.count }
    public var canImport: Bool { !rows.isEmpty && invalidCount == 0 }
}

public struct ObservationImportProgress: Sendable {
    public let completed: Int
    public let total: Int
}

public struct ObservationImportResult: Sendable {
    public let batchID: UUID
    public let inserted: Int
    public let updated: Int
    public let duplicates: Int
    public let conflicts: Int
    public let cancelled: Bool
    public var withdrawn = 0
}

public struct ObservationImportBatch: Identifiable, Sendable {
    public let id: UUID
    public let filename: String
    public let format: String
    public let status: String
    public let createdAt: String
    public let inserted: Int
    public let updated: Int
    public let duplicates: Int
    public let conflicts: Int
    public let message: String?
    /// The source account the file was imported with; nil in batches written before accounts were kept here.
    public var sourceAccountID: UUID? = nil
    /// `ObservationChangePolicy`: what was to become of records that differ.
    public var policy = ""
    /// It took records out that the file no longer had: the one thing one that went through has something to say of.
    public var withdrew: Bool { status == "completed" && message != nil }
}

/// What a line of a checklist file said, read back from the source fields kept with it (eBird's own column names); a field
/// missing or blank is nil.
public struct CSVSourceLine: Sendable, Equatable {
    public let commonName: String?
    public let scientificName: String?
    public let count: String?
    /// yyyy-MM-dd
    public let observedOn: String?
    public let location: String?
    public init(_ raw: [String: String]) {
        func field(_ names: String...) -> String? { names.lazy.compactMap { raw[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } }
        commonName = field("Common Name", "common_name"); scientificName = field("Scientific Name", "scientific_name")
        count = field("Count"); observedOn = field("Date", "observed_on"); location = field("Location", "place_guess")
    }
}

public struct ObservationImportLogItem: Identifiable, Sendable {
    public let id: UUID
    public let line: Int
    public let sourceRecordID: String?
    public let status: String
    public let message: String?
    /// What the line itself said, read back from the source fields kept with it, so an import can be shown by bird,
    /// day and place rather than by line number.
    public var commonName: String? = nil
    public var scientificName: String? = nil
    public var count: String? = nil
    public var observedOn: String? = nil
    public var location: String? = nil
}

public struct ObservationJournalEntry: Identifiable, Sendable {
    public var id: UUID { observation.id }
    public let observation: Observation
    public let location: Location?
    public let observers: [Person]
    public let account: SourceAccount?
    public let taxon: Taxon?
    public let thumbnailPhotoID: UUID?
    public init(observation: Observation, location: Location?, observers: [Person], account: SourceAccount?, taxon: Taxon? = nil, thumbnailPhotoID: UUID? = nil) {
        self.observation = observation; self.location = location; self.observers = observers; self.account = account
        self.taxon = taxon; self.thumbnailPhotoID = thumbnailPhotoID
    }
    public var group: ObservationGroup? {
        let f = observation.fields, l = taxon?.fields.lineage
        let raw = (try? JSONDecoder().decode([String: String].self, from: Data(f.rawPayload.utf8))) ?? [:]
        let iconic = raw.first { CSVReader.normalizeHeader($0.key) == "iconictaxonname" }?.value
        return ObservationGroup.resolve(className: l?.className, phylum: l?.phylum, kingdom: l?.kingdom, source: f.source, iconicName: iconic)
    }
}

public struct ObservationJournalFilter: Codable, Equatable, Sendable {
    /// Opt-in qualification for LifeDex activity navigation; optional preserves legacy preferences.
    public var lifeDexEvidenceOnly: Bool?
    public var checklistID: UUID?
    public var sessionID: UUID?
    public var personID: UUID?
    /// Explicit joint membership; nil retains unscoped archive browsing. Empty means no members.
    public var personIDs: Set<UUID>?
    public var taxonID: UUID?
    public var locationID: UUID?
    public var observationID: UUID?
    public var unconfirmedOnly = false
    public var source: DataSource?
    public var search = ""
    public var fromDate = ""
    public var throughDate = ""
    public var sources: Set<DataSource> = []
    public var taxonIDs: Set<UUID> = []
    public var groups: Set<ObservationGroup> = []
    public var identificationStatuses: Set<IdentificationStatus> = []
    public var taxonomy = TaxonomyBrowseFilter()
    public var sort = JournalSortField.observed
    public var direction = BrowseSortDirection.descending
    public var mappableOnly = false
    public init() {}
    public var hasFilters: Bool {
        lifeDexEvidenceOnly == true || checklistID != nil || sessionID != nil || taxonID != nil || locationID != nil || observationID != nil || unconfirmedOnly || source != nil || !fromDate.isEmpty || !throughDate.isEmpty || !sources.isEmpty || !taxonIDs.isEmpty || !groups.isEmpty || !identificationStatuses.isEmpty || taxonomy.isActive
    }
    public mutating func clearFilters() {
        let old = self; self = Self(); search = old.search; personID = old.personID; sort = old.sort; direction = old.direction
    }
}

public struct ObservationJournalPage: Sendable {
    public let entries: [ObservationJournalEntry]
    public let total: Int
}

enum ImportCanonical {
    static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    static func hash(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    /// Opening a library takes a fingerprint of every record: with 16,000 of them, a format string for each byte was a third of it.
    static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var text: [UInt8] = []; text.reserveCapacity(64)
        for byte in bytes { text.append(digits[Int(byte >> 4)]); text.append(digits[Int(byte & 15)]) }
        return String(decoding: text, as: UTF8.self)
    }
    static func hash(_ text: String) -> String { hash(Data(text.utf8)) }

    /// eBird renumbers its taxonomic order every year. That alone is not a change to what was observed.
    static func sameSourceContent(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        func content(_ text: String) -> [String: String]? {
            (try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)))?.filter { CSVReader.normalizeHeader($0.key) != "taxonomicorder" }
        }
        guard let left = content(a), let right = content(b) else { return false }
        return left == right
    }
}
