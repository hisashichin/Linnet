import Foundation

public struct TaxonomySyncProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let message: String
}

/// A service belongs to one LibraryStore. Closing/switching that store cannot redirect writes.
public actor TaxonomySyncService {
    private let store: LibraryStore
    private let client: TaxonomyHTTPClient
    public private(set) var lastWarnings: [String] = []
    /// Species the last check could not get for want of the network or the service, to be asked for another time.
    private var missed = 0
    private static let notListed = L("分类表中没有此物种，需人工核对")
    public init(store: LibraryStore, client: TaxonomyHTTPClient = TaxonomyHTTPClient()) { self.store = store; self.client = client }

    /// `forceRefresh` asks eBird again for every species; without it a species' kept copy is used while fresh (30 days).
    /// `checkReference` (on with `forceRefresh` unless said otherwise) first looks for a newer official table, as
    /// 设置's 检查更新 always does, even when the species' copies are still fresh.
    public func check(forceRefresh: Bool = false, checkReference: Bool? = nil, progress: (@Sendable (TaxonomySyncProgress) -> Void)? = nil) async throws -> TaxonomySyncPreview {
        lastWarnings = []; missed = 0
        let settings = try await store.taxonomySyncSettings()
        var targets = try await store.taxonomySyncTargets()
        var candidates: [TaxonomySyncCandidate] = [], warnings: [String] = [], missing: [TaxonomySyncTarget] = []
        if (checkReference ?? forceRefresh) && !settings.offlineOnly && targets.contains(where: { $0.provider == .ebird }) {
            do {
                progress?(TaxonomySyncProgress(completed: 0, total: targets.count, message: L("检查 eBird 分类表")))
                _ = try await checkEBirdReferenceUpdate()
                targets = try await store.taxonomySyncTargets()
            } catch is CancellationError { throw CancellationError() }
            catch { warnings.append(L("eBird 分类表未能更新，继续使用现有版本：") + error.localizedDescription) }
        }
        for target in targets {
            try Task.checkCancellation()
            if let cached = try await store.cachedTaxonomyRecord(for: target, allowExpired: settings.offlineOnly), !forceRefresh || settings.offlineOnly {
                candidates.append(TaxonomySyncCandidate(target: target, record: cached))
            } else if settings.offlineOnly { warnings.append(target.scientificName + L("：本机没有资料")) }
            else if !forceRefresh, let failure = try await store.recentTaxonomyFailure(for: target) {
                warnings.append(target.scientificName + L("：") + failure)
                if failure != Self.notListed { missed += 1 }
            }
            else { missing.append(target) }
        }
        let birdGroups = Dictionary(grouping: missing.filter { $0.provider == .ebird }, by: \.version)
        var supportedVersions = Set<String>()
        if !birdGroups.isEmpty {
            do {
                let data = try await client.json(at: URL(string: "https://api.ebird.org/v2/ref/taxonomy/versions")!)
                guard let versions = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw TaxonomySyncError.invalidResponse(L("无法读取 eBird 的版本列表")) }
                supportedVersions = Set(versions.compactMap { ($0["authorityVer"] as? NSNumber)?.stringValue })
                if let latest = versions.first(where: { $0["latest"] as? Bool == true })?["authorityVer"] as? NSNumber,
                   !birdGroups.keys.contains(latest.stringValue) { warnings.append(L("eBird 已发布 \(latest.stringValue) 版，本机为其他版本，请先更新分类表。")) }
            } catch { warnings.append(L("无法检查 eBird 的版本：") + error.localizedDescription) }
        }
        for version in birdGroups.keys.sorted() {
            var birds = birdGroups[version]!
            guard supportedVersions.contains(version) else {
                warnings.append(L("eBird \(version) 版校验失败，未作更新。"))
                for target in birds { try await fallback(target, error: TaxonomySyncError.unsupportedVersion, candidates: &candidates) }
                continue
            }
            // Ten at a time, a second apart, a first import of 300 species took two minutes, with an empty atlas and nothing
            // to add meanwhile. eBird's whole list of species is three requests (some 10 MB), however many there are.
            if birds.count > Self.wholeListFrom {
                do {
                    progress?(TaxonomySyncProgress(completed: candidates.count, total: targets.count, message: L("取得 eBird 名称与分类")))
                    let (localized, sourceURL) = try await eBirdNames(["cat": "species"], version: version)
                    let records = Dictionary(try TaxonomyAPIParser.ebird(localized, targets: birds, version: version, url: sourceURL).map { ($0.externalID, $0) }, uniquingKeysWith: { first, _ in first })
                    var left: [TaxonomySyncTarget] = []
                    for target in birds {
                        guard let record = target.externalID.flatMap({ records[$0] }) else { left.append(target); continue }
                        try await store.cacheTaxonomyRecord(record)
                        candidates.append(TaxonomySyncCandidate(target: target, record: record))
                    }
                    birds = left // Forms and the like, asked for by their codes.
                    progress?(TaxonomySyncProgress(completed: candidates.count, total: targets.count, message: L("取得 eBird 名称与分类")))
                } catch is CancellationError { throw CancellationError() }
                catch {} // Asked for a few at a time instead, which says what did not come.
            }
            for offset in stride(from: 0, to: birds.count, by: 10) {
                try Task.checkCancellation()
                let batch = Array(birds[offset..<min(birds.count, offset + 10)])
                do {
                    let (localized, sourceURL) = try await eBirdNames(["species": batch.compactMap(\.externalID).joined(separator: ",")], version: version)
                    let records = try TaxonomyAPIParser.ebird(localized, targets: batch, version: version, url: sourceURL)
                    for target in batch {
                        guard let record = records.first(where: { $0.externalID == target.externalID }) else {
                            try await store.recordTaxonomyFailure(for: target, reason: Self.notListed)
                            warnings.append(target.scientificName + L("：分类表中没有此物种")); continue
                        }
                        try await store.cacheTaxonomyRecord(record)
                        candidates.append(TaxonomySyncCandidate(target: target, record: record))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch {
                    warnings.append(L("部分 eBird 资料未取得：") + error.localizedDescription)
                    for target in batch { try await fallback(target, error: error, candidates: &candidates) }
                }
                progress?(TaxonomySyncProgress(completed: candidates.count, total: targets.count, message: L("取得 eBird 名称与分类")))
            }
        }
        for target in missing where target.provider == .inaturalist {
            try Task.checkCancellation()
            do {
                let url: URL
                if let id = target.externalID {
                    guard id.allSatisfy(\.isNumber), Int64(id).map({ $0 > 0 }) == true else { throw TaxonomySyncError.invalidResponse(L("iNaturalist Taxon ID 无效")) }
                    url = try Self.url("https://api.inaturalist.org/v1/taxa/" + id, ["all_names": "true"])
                } else { url = try Self.url("https://api.inaturalist.org/v1/taxa", ["q": target.scientificName, "rank": "species", "all_names": "true", "per_page": "30"]) }
                let data = try await client.json(at: url)
                let record = try TaxonomyAPIParser.inaturalist(data, url: url, expectedID: target.externalID, expectedName: target.scientificName)
                try await store.cacheTaxonomyRecord(record)
                candidates.append(TaxonomySyncCandidate(target: target, record: record))
            } catch is CancellationError { throw CancellationError() }
            catch {
                warnings.append(target.scientificName + L("：") + error.localizedDescription)
                try await fallback(target, error: error, candidates: &candidates)
            }
            progress?(TaxonomySyncProgress(completed: candidates.count, total: targets.count, message: target.scientificName))
        }
        let preview = try await store.previewTaxonomySync(candidates, warnings: Array(Set(warnings)).sorted())
        lastWarnings = preview.warnings
        return preview
    }

    /// From how many species on the whole list is asked for instead.
    static let wholeListFrom = 30
    /// eBird's entries in the three languages of the app, for the species `which` names.
    private func eBirdNames(_ which: [String: String], version: String) async throws -> ([String: Data], URL) {
        var localized: [String: Data] = [:], source: URL!
        for (language, locale) in [("en", "en"), ("zh-Hans", "zh_SIM"), ("ja", "ja")] {
            source = try Self.url("https://api.ebird.org/v2/ref/taxonomy/ebird", which.merging(["fmt": "json", "locale": locale, "version": version]) { $1 })
            localized[language] = try await client.json(at: source)
        }
        return (localized, source)
    }

    /// Auxiliary evidence only. A fuzzy name, synonym or different checklist is never a binding.
    public func auxiliaryCheck(taxon: Taxon) async throws -> TaxonomySyncPreview {
        guard try await !store.taxonomySyncSettings().offlineOnly else { throw TaxonomySyncError.offline }
        var candidates: [TaxonomySyncCandidate] = [], warnings: [String] = []
        let f = taxon.fields
        do {
            let metadata = try await client.json(at: URL(string: "https://api.gbif.org/v1/dataset/d7dddbf4-2cf0-4f39-9b2a-bb099caae36c")!)
            var query = ["name": f.scientificName, "strict": "true", "verbose": "true", "rank": "SPECIES"]
            query["kingdom"] = f.lineage.kingdom; query["class"] = f.lineage.className; query["family"] = f.lineage.family
            let url = try Self.url("https://api.gbif.org/v1/species/match", query)
            let record = try TaxonomyAPIParser.gbif(await client.json(at: url), metadata: metadata, url: url)
            candidates.append(TaxonomySyncCandidate(target: TaxonomySyncTarget(provider: .gbif, externalID: nil, version: record.version, scientificName: f.scientificName, lineage: f.lineage, taxonID: taxon.id), record: record))
        } catch { warnings.append(L("GBIF：") + error.localizedDescription) }
        do {
            let metadata = try await client.json(at: URL(string: "https://api.checklistbank.org/dataset/3LR")!)
            guard let root = try JSONSerialization.jsonObject(with: metadata) as? [String: Any], let key = root["key"] as? Int else { throw TaxonomySyncError.invalidResponse(L("COL 返回的资料不完整")) }
            let url = try Self.url("https://api.checklistbank.org/dataset/\(key)/nameusage/search", ["q": f.scientificName, "limit": "100"])
            let record = try TaxonomyAPIParser.catalogueOfLife(await client.json(at: url), metadata: metadata, name: f.scientificName, url: url)
            candidates.append(TaxonomySyncCandidate(target: TaxonomySyncTarget(provider: .catalogueOfLife, externalID: nil, version: record.version, scientificName: f.scientificName, lineage: f.lineage, taxonID: taxon.id), record: record))
        } catch { warnings.append(L("Catalogue of Life：") + error.localizedDescription) }
        return try await store.previewTaxonomySync(candidates, warnings: warnings)
    }

    /// Opt-in enrichment starts after the import transaction has committed. It never awards numbers.
    public func afterImport() async throws -> TaxonomySyncReceipt? {
        let settings = try await store.taxonomySyncSettings()
        guard settings.automaticAfterImport else { return nil }
        if !settings.offlineOnly { try await store.setNamesPending(true) }
        // A new library has no official table, and without one no eBird name can be matched: the atlas stayed empty until
        // the person found 检查更新. The first import fetches it (3 MB, from Cornell, nothing about the library sent).
        if !settings.offlineOnly, try await store.needsEBirdReference() { _ = try await checkEBirdReferenceUpdate() }
        // First, so that a species met only as one of its forms gets its names with the others.
        try await store.countFormsAsSpecies()
        let preview = try await check(forceRefresh: false)
        let receipt = preview.applicableCount > 0 || preview.reviewCount > 0 ? try await store.applyTaxonomySync(preview) : nil
        if missed == 0 { try await store.setNamesPending(false) }
        return receipt
    }

    /// The newest taxonomy version eBird lists: one small public request, no key and nothing about the library sent.
    /// 设置 uses it to say a newer official table is out; nothing is downloaded or changed.
    public static func latestEBirdVersion(client: TaxonomyHTTPClient) async throws -> String {
        try latestEBirdVersion(in: await client.json(at: URL(string: "https://api.ebird.org/v2/ref/taxonomy/versions")!))
    }
    /// The version eBird's list marks as latest ("2026").
    public static func latestEBirdVersion(in data: Data) throws -> String {
        guard let versions = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let version = (versions.first { $0["latest"] as? Bool == true }?["authorityVer"] as? NSNumber)?.stringValue else { throw TaxonomySyncError.invalidResponse(L("eBird 的版本列表中没有最新版本")) }
        return version
    }

    public func checkEBirdReferenceUpdate() async throws -> TaxonomySyncPreview {
        guard try await !store.taxonomySyncSettings().offlineOnly else { throw TaxonomySyncError.offline }
        let version = try await Self.latestEBirdVersion(client: client)
        let page = try await client.json(at: URL(string: "https://www.birds.cornell.edu/clementschecklist/download/")!)
        guard let html = String(data: page, encoding: .utf8) else { throw TaxonomySyncError.invalidResponse(L("无法读取 eBird 分类表的下载页")) }
        let pattern = "href=[\\\"']([^\\\"']+\\.csv(?:\\?[^\\\"']*)?)[\\\"']"
        let regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let urls = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match -> URL? in
            guard let range = Range(match.range(at: 1), in: html) else { return nil }
            let value = String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
            guard let url = URL(string: value, relativeTo: URL(string: "https://www.birds.cornell.edu")), url.host == "www.birds.cornell.edu",
                  url.lastPathComponent.lowercased().hasPrefix("ebird_taxonomy_v" + version), url.pathExtension.lowercased() == "csv" else { return nil }
            return url.absoluteURL
        }
        guard let url = urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }).last else { throw TaxonomySyncError.unsupportedVersion }
        let csv = try await client.json(at: url)
        let manifest = TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(csv), sourceURL: url,
            citation: "Clements et al. The eBird/Clements checklist of Birds of the World: v" + version + ". Cornell Lab of Ornithology.", retrievedOn: String(RecordTimestamp.encode(Date()).prefix(10)))
        return try await store.previewEBirdReferenceUpdate(csv: csv, manifest: manifest)
    }

    private func fallback(_ target: TaxonomySyncTarget, error: Error, candidates: inout [TaxonomySyncCandidate]) async throws {
        try await store.recordTaxonomyFailure(for: target, reason: error.localizedDescription)
        if let cached = try await store.cachedTaxonomyRecord(for: target, allowExpired: true) { candidates.append(TaxonomySyncCandidate(target: target, record: cached)) } else { missed += 1 }
    }

    static func url(_ base: String, _ query: [String: String]) throws -> URL {
        guard var components = URLComponents(string: base) else { throw TaxonomySyncError.invalidResponse(L("URL 无效")) }
        components.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]!) }
        guard let url = components.url else { throw TaxonomySyncError.invalidResponse(L("查询无效")) }; return url
    }
}

private struct TaxonomyFailureCache: Codable { let reason: String; let retryOn: String }
extension LibraryStore {
    public func recordTaxonomyFailure(for target: TaxonomySyncTarget, reason: String) throws {
        let failure = TaxonomyFailureCache(reason: reason, retryOn: RecordTimestamp.encode(Date().addingTimeInterval(86400)))
        try taxonomyMetadata("taxonomy.failure." + ImportCanonical.hash(Data(target.id.utf8)), value: ImportCanonical.json(failure), database: connection())
    }
    public func recentTaxonomyFailure(for target: TaxonomySyncTarget) throws -> String? {
        guard let row = try connection().query("SELECT value FROM library_metadata WHERE key=?", [.text("taxonomy.failure." + ImportCanonical.hash(Data(target.id.utf8)))]).first else { return nil }
        let failure = try JSONDecoder().decode(TaxonomyFailureCache.self, from: Data(row.string("value").utf8))
        return try RecordTimestamp.decode(failure.retryOn) > Date() ? failure.reason : nil
    }
}
