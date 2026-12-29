import Foundation

/// Reads attribution only. Filenames, taxon candidates, CSV identities and source paths are ignored.
public struct ExternalAttributionCatalog: Sendable {
    private let byHash: [String: ExternalPhotoAttribution]

    public init(data: Data) throws {
        struct Catalog: Decodable {
            let format_version: Int
            let images: [Entry]
        }
        struct Entry: Decodable {
            let sha256: String
            let author: String
            let source_page: String
            let license: String
            let license_url: String
        }
        guard data.count <= 20_000_000 else { throw PhotoImportError.missingAttribution }
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        guard catalog.format_version == 1, catalog.images.count <= 10_000 else { throw PhotoImportError.missingAttribution }
        var result: [String: ExternalPhotoAttribution] = [:]
        for entry in catalog.images {
            guard entry.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  !entry.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !entry.license.isEmpty else { throw PhotoImportError.missingAttribution }
            for value in [entry.source_page, entry.license_url] {
                guard let url = URL(string: value), ["https", "http"].contains(url.scheme), url.host != nil else { throw PhotoImportError.missingAttribution }
            }
            var attribution = ExternalPhotoAttribution()
            attribution.author = entry.author; attribution.sourceURL = entry.source_page
            attribution.license = entry.license; attribution.licenseURL = entry.license_url
            if let existing = result[entry.sha256], existing != attribution { throw PhotoImportError.missingAttribution }
            result[entry.sha256] = attribution
        }
        byHash = result
    }

    public func applying(to drafts: [JPEGImportDraft]) -> (drafts: [JPEGImportDraft], matched: Int) {
        var count = 0
        let updated = drafts.map { draft in
            guard let attribution = byHash[draft.source.sha256] else { return draft }
            var copy = draft; copy.attribution = attribution; copy.mediaRole = .externalReference; copy.photographerID = nil
            count += 1; return copy
        }
        return (updated, count)
    }
}
