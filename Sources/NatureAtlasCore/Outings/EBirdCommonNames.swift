import Foundation

/// Where eBird places a species: its position in the taxonomic sequence, and its order and family.
public struct EBirdTaxonomyEntry: Codable, Equatable, Sendable {
    public let sequence: Double
    public let orderScientific: String
    public let familyScientific: String
    /// The family's name in the list's language ("鸬鹚科"), when eBird has one.
    public let familyName: String
    /// The species' scientific name, to place species whose eBird code is not known.
    public let scientific: String?
    public init(sequence: Double, orderScientific: String, familyScientific: String, familyName: String, scientific: String? = nil) {
        self.sequence = sequence; self.orderScientific = orderScientific; self.familyScientific = familyScientific; self.familyName = familyName
        self.scientific = scientific
    }
}

/// eBird's own species names in one language, fetched as a whole list so no individual sighting is revealed.
/// The same list also gives each species' place in the taxonomic sequence and its family's local name.
public actor EBirdCommonNames {
    struct Saved: Codable { let locale: String; let names: [String: String]; let fetchedAt: Double; var taxonomy: [String: EBirdTaxonomyEntry]? }
    private let directory: URL
    private let transport: any EBirdRegionTransport
    private let now: @Sendable () -> Date
    private var memory: [String: Saved] = [:]

    public init(directory: URL? = nil, transport: any EBirdRegionTransport = URLSessionEBirdTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory ?? AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/Names", isDirectory: true)
        self.transport = transport; self.now = now
    }

    private static func locale(_ language: NameLanguage) -> String {
        switch language { case .chinese: "zh_SIM"; case .japanese: "ja"; case .english: "en" }
    }

    private func stored(_ locale: String) -> Saved? {
        if let saved = memory[locale] { return saved }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(locale + ".json")), let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.locale == locale else { return nil }
        memory[locale] = saved; return saved
    }

    public func cached(_ language: NameLanguage) -> [String: String] { stored(Self.locale(language))?.names ?? [:] }
    public func cachedTaxonomy(_ language: NameLanguage) -> [String: EBirdTaxonomyEntry] { stored(Self.locale(language))?.taxonomy ?? [:] }
    /// The sequence and families, refreshed with the names.
    public func taxonomy(_ language: NameLanguage) async throws -> [String: EBirdTaxonomyEntry] {
        _ = try await names(language)
        return cachedTaxonomy(language)
    }

    /// Refreshes a missing or month-old list. A failure keeps whatever is already there.
    public func names(_ language: NameLanguage) async throws -> [String: String] {
        let locale = Self.locale(language), old = stored(locale)
        // A list saved before the sequence was kept is fetched again once.
        if let old, let kept = old.taxonomy, kept.isEmpty || kept.values.first?.scientific != nil,
           now().timeIntervalSince1970 - old.fetchedAt < EBirdRegionStore.lifetime { return old.names }
        do {
            guard let url = URL(string: "https://api.ebird.org/v2/ref/taxonomy/ebird?fmt=csv&cat=species&locale=" + locale) else { throw EBirdRegionError.invalidResponse }
            let (status, data) = try await transport.get(url, key: "")
            guard status == 200 else { throw EBirdRegionError.unavailable(status) }
            let saved = Saved(locale: locale, names: try Self.parse(data), fetchedAt: now().timeIntervalSince1970, taxonomy: Self.parseTaxonomy(data))
            memory[locale] = saved
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent(locale + ".json"), options: .atomic)
            return saved.names
        } catch { if let old { return old.names }; throw error }
    }

    static func parse(_ data: Data) throws -> [String: String] {
        let table = try CSVReader.parse(data), headers = table.headers.map { $0.uppercased() }
        guard let code = headers.firstIndex(of: "SPECIES_CODE"), let name = headers.firstIndex(of: "COMMON_NAME") else { throw EBirdRegionError.invalidResponse }
        var result: [String: String] = [:]
        for row in table.rows where row.values.count > max(code, name) {
            let key = row.values[code].trimmingCharacters(in: .whitespaces), value = row.values[name].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty { result[key] = value }
        }
        guard !result.isEmpty else { throw EBirdRegionError.invalidResponse }
        return result
    }

    /// Empty, not missing, when the list lacks the columns, so it is not fetched again and again.
    static func parseTaxonomy(_ data: Data) -> [String: EBirdTaxonomyEntry] {
        guard let table = try? CSVReader.parse(data) else { return [:] }
        let headers = table.headers.map { $0.uppercased() }
        guard let code = headers.firstIndex(of: "SPECIES_CODE"), let sequence = headers.firstIndex(of: "TAXON_ORDER") else { return [:] }
        let scientific = headers.firstIndex(of: "SCIENTIFIC_NAME") ?? headers.firstIndex(of: "SCI_NAME")
        let order = headers.firstIndex(of: "ORDER") ?? headers.firstIndex(of: "ORDER1"), family = headers.firstIndex(of: "FAMILY_SCI_NAME"), familyName = headers.firstIndex(of: "FAMILY_COM_NAME")
        func value(_ row: [String], _ index: Int?) -> String { index.flatMap { row.indices.contains($0) ? row[$0].trimmingCharacters(in: .whitespaces) : nil } ?? "" }
        var result: [String: EBirdTaxonomyEntry] = [:]
        for row in table.rows {
            let key = value(row.values, code)
            guard !key.isEmpty, let position = Double(value(row.values, sequence)) else { continue }
            result[key] = EBirdTaxonomyEntry(sequence: position, orderScientific: value(row.values, order), familyScientific: value(row.values, family), familyName: value(row.values, familyName),
                                             scientific: value(row.values, scientific).isEmpty ? nil : value(row.values, scientific))
        }
        return result
    }
}
