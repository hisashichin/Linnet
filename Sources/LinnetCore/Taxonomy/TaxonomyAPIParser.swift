import Foundation

public enum TaxonomyAPIParser {
    public static func inaturalist(_ data: Data, url: URL, expectedID: String?, expectedName: String, now: Date = Date()) throws -> TaxonomyRemoteRecord {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let results = root["results"] as? [[String: Any]] else { throw TaxonomySyncError.invalidResponse(L("iNaturalist 未返回资料")) }
        let matches = results.filter { item in
            if let expectedID { return String(describing: item["id"] ?? "") == expectedID }
            return (item["name"] as? String) == expectedName && item["rank"] as? String == "species"
        }
        guard matches.count == 1, let item = matches.first, let id = item["id"] as? Int, let name = item["name"] as? String, let rank = item["rank"] as? String else { throw TaxonomySyncError.invalidResponse(L("iNaturalist 有多个同名物种，需人工核对")) }
        let ancestors = (item["ancestors"] as? [[String: Any]] ?? []).compactMap { row -> TaxonomyAncestor? in
            guard let id = row["id"] as? Int, let rank = row["rank"] as? String, let name = row["name"] as? String else { return nil }
            return TaxonomyAncestor(externalID: String(id), rank: rank, scientificName: name)
        }
        var lineage = TaxonomicLineage()
        for ancestor in ancestors { assign(&lineage, rank: ancestor.rank, name: ancestor.scientificName) }
        if rank == "species", name.split(separator: " ").count == 2 { lineage.genus = lineage.genus ?? String(name.split(separator: " ")[0]); lineage.speciesEpithet = String(name.split(separator: " ")[1]) }
        var seen = Set<String>()
        let names = (item["names"] as? [[String: Any]] ?? []).sorted { ($0["position"] as? Int ?? 1000) < ($1["position"] as? Int ?? 1000) }.compactMap { row -> TaxonomyVernacularName? in
            guard row["is_valid"] as? Bool == true, let value = row["name"] as? String, let locale = row["locale"] as? String, locale != "sci", !value.isEmpty, value != name else { return nil }
            let language: String
            switch locale { case "zh-CN", "zh-Hans": language = "zh-Hans"; case "zh", "zh-TW", "zh-Hant": language = "zh-Hant"; default: language = locale }
            guard seen.insert(language + ":" + value).inserted else { return nil }
            return TaxonomyVernacularName(language: language, name: value)
        }
        // Only the public scientific projection is retained, not embedded photos or encyclopedia text.
        let projection: [String: Any] = ["id": id, "name": name, "rank": rank, "is_active": item["is_active"] as? Bool ?? false,
            "provisional": item["provisional"] as? Bool ?? false, "names": item["names"] as? [[String: Any]] ?? [],
            "ancestors": ancestors.map { ["id": $0.externalID, "rank": $0.rank, "name": $0.scientificName] },
            "current_synonymous_taxon_ids": item["current_synonymous_taxon_ids"] ?? NSNull(), "taxon_changes_count": item["taxon_changes_count"] ?? NSNull(),
            "responseSHA256": ImportCanonical.hash(data)]
        let status = item["is_active"] as? Bool == true && item["provisional"] as? Bool != true ? "accepted" : "inactive"
        return TaxonomyRemoteRecord(provider: .inaturalist, externalID: String(id), version: "unversioned-api-v1", scientificName: name, rank: rank, status: status,
            lineage: lineage, ancestors: ancestors, names: names, sourceURL: url, license: "iNaturalist public taxonomy; contributor terms/CC BY-NC where applicable; no media reused", fetchedAt: now, evidenceJSON: try json(projection))
    }

    public static func ebird(_ localized: [String: Data], targets: [TaxonomySyncTarget], version: String, url: URL, now: Date = Date()) throws -> [TaxonomyRemoteRecord] {
        var records: [String: [String: [String: Any]]] = [:]
        for (language, data) in localized {
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw TaxonomySyncError.invalidResponse(L("eBird 返回的资料无法识别")) }
            for row in rows {
                guard let code = row["speciesCode"] as? String else { throw TaxonomySyncError.invalidResponse(L("eBird 返回的资料缺少物种代码")) }
                guard records[code]?[language] == nil else { throw TaxonomySyncError.invalidResponse(L("eBird 返回的物种有重复")) }
                records[code, default: [:]][language] = row
            }
        }
        return try targets.compactMap { target in
            guard let code = target.externalID, let locales = records[code], let item = locales["en"], let name = item["sciName"] as? String else { return nil }
            var lineage = TaxonomicLineage(); lineage.kingdom = "Animalia"; lineage.phylum = "Chordata"; lineage.className = "Aves"
            lineage.orderName = item["order"] as? String; lineage.family = item["familySciName"] as? String
            lineage.genus = name.split(separator: " ").first.map(String.init); lineage.speciesEpithet = name.split(separator: " ").count == 2 ? String(name.split(separator: " ")[1]) : nil
            var names: [TaxonomyVernacularName] = []
            for language in ["zh-Hans", "ja", "en"] {
                guard let row = locales[language], row["sciName"] as? String == name, row["category"] as? String == item["category"] as? String,
                      let value = row["comName"] as? String, !value.isEmpty, value != name else { continue }
                // Regional eBird locales can fall back to English; don't label that as a translation.
                if language != "en" && value.range(of: "[\\p{Han}\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) == nil { continue }
                names.append(TaxonomyVernacularName(language: language, name: value))
            }
            let corroborated = name == target.scientificName && (target.lineage.orderName == nil || target.lineage.orderName == lineage.orderName) && (target.lineage.family == nil || target.lineage.family == lineage.family)
            return TaxonomyRemoteRecord(provider: .ebird, externalID: code, version: version, conceptID: corroborated ? target.conceptID : nil,
                scientificName: name, rank: item["category"] as? String ?? "unknown", status: "accepted", lineage: lineage, names: names,
                sourceURL: url, license: "Cornell Lab / eBird common names, free official download; attribution retained; no general CC license asserted", fetchedAt: now,
                evidenceJSON: try json(["locales": locales, "requestedAndListedVersion": version, "verifiedReferenceConceptID": corroborated ? (target.conceptID ?? "") : ""]))
        }
    }

    public static func gbif(_ data: Data, metadata: Data, url: URL) throws -> TaxonomyRemoteRecord {
        guard let item = try JSONSerialization.jsonObject(with: data) as? [String: Any], let key = item["usageKey"] as? Int, let name = item["canonicalName"] as? String,
              let source = try JSONSerialization.jsonObject(with: metadata) as? [String: Any], let version = source["pubDate"] as? String else { throw TaxonomySyncError.invalidResponse(L("GBIF 返回的资料不完整")) }
        var lineage = TaxonomicLineage()
        for rank in ["kingdom", "phylum", "class", "order", "family", "genus"] { if let name = item[rank] as? String { assign(&lineage, rank: rank, name: name) } }
        let exact = item["matchType"] as? String == "EXACT" && (item["confidence"] as? Int ?? 0) >= 99
        return TaxonomyRemoteRecord(provider: .gbif, externalID: String(key), version: version, scientificName: name, rank: (item["rank"] as? String ?? "unknown").lowercased(),
            status: exact ? (item["status"] as? String ?? "unknown").lowercased() : "unverified", acceptedID: (item["acceptedUsageKey"] as? Int).map(String.init),
            lineage: lineage, names: [], sourceURL: url, license: source["license"] as? String ?? "Unspecified: consult source dataset", evidenceJSON: try json(["match": item, "datasetKey": source["key"] ?? "", "datasetVersion": version, "license": source["license"] ?? ""]))
    }

    public static func catalogueOfLife(_ data: Data, metadata: Data, name: String, url: URL) throws -> TaxonomyRemoteRecord {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = root["result"] as? [[String: Any]],
              let source = try JSONSerialization.jsonObject(with: metadata) as? [String: Any], let key = source["key"] as? Int, let version = source["version"] as? String else { throw TaxonomySyncError.invalidResponse(L("COL 返回的资料不完整")) }
        let matches = rows.filter { (($0["usage"] as? [String: Any])?["name"] as? [String: Any])?["scientificName"] as? String == name }
        guard matches.count == 1, let item = matches.first, let usage = item["usage"] as? [String: Any], let identity = usage["id"] as? String, let scientific = usage["name"] as? [String: Any] else { throw TaxonomySyncError.invalidResponse(L("COL 有多个同名物种，未自动采用")) }
        var lineage = TaxonomicLineage()
        for ancestor in item["classification"] as? [[String: Any]] ?? [] { if let rank = ancestor["rank"] as? String, let name = ancestor["name"] as? String { assign(&lineage, rank: rank, name: name) } }
        return TaxonomyRemoteRecord(provider: .catalogueOfLife, externalID: String(key) + ":" + identity, version: version, scientificName: name, rank: scientific["rank"] as? String ?? "unknown", status: usage["status"] as? String ?? "unknown", acceptedID: usage["acceptedId"] as? String, lineage: lineage, names: [], sourceURL: url, license: source["license"] as? String ?? "Unspecified: consult source dataset", evidenceJSON: try json(["result": item, "datasetKey": key, "version": version, "doi": source["doi"] ?? "", "license": source["license"] ?? ""]))
    }

    static func assign(_ lineage: inout TaxonomicLineage, rank: String, name: String) {
        switch rank { case "kingdom": lineage.kingdom = name; case "phylum": lineage.phylum = name; case "class": lineage.className = name; case "order": lineage.orderName = name; case "family": lineage.family = name; case "genus": lineage.genus = name; default: break }
    }
    static func json(_ object: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self) }
}
