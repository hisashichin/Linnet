import Foundation

enum TaxonomyIdentitySafety {
    static func inaturalistHistoryChanged(_ previous: TaxonomyRemoteRecord, _ current: TaxonomyRemoteRecord) -> Bool {
        guard previous.provider == .inaturalist, current.provider == .inaturalist else { return false }
        guard let old = try? JSONSerialization.jsonObject(with: Data(previous.evidenceJSON.utf8)) as? [String: Any],
              let new = try? JSONSerialization.jsonObject(with: Data(current.evidenceJSON.utf8)) as? [String: Any] else { return true }
        let oldCount = old["taxon_changes_count"] as? Int, newCount = new["taxon_changes_count"] as? Int
        func aliases(_ object: [String: Any]) -> Set<String> {
            Set((object["current_synonymous_taxon_ids"] as? [Int] ?? []).map(String.init))
        }
        return oldCount != newCount || aliases(old) != aliases(new)
    }
}
