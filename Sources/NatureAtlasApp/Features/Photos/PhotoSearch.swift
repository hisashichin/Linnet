import Foundation
import NatureAtlasCore

/// How the works wall reads a search: split into words (all must match), each word may be a bird's name in any language
/// the atlas knows, a place (the days of the outings there), a date, or plain text such as a file name.
@MainActor enum PhotoSearch {
    static func words(_ search: String, birds: (String) -> Set<UUID>, outings: [Outing]) -> [PhotoSearchWord] {
        split(search).map { word in
            let places = Set(outings.filter { matches($0, word) }.map { $0.date + "%" })
            return PhotoSearchWord(text: word, taxonIDs: birds(word).sorted { $0.uuidString < $1.uuidString },
                                   dayPatterns: dayPatterns(word) + places.sorted())
        }
    }

    /// Words split on spaces, with the spaces people put around 年 月 日 dropped first ("2026 年 11 月" is one word).
    static func split(_ search: String) -> [String] {
        // Only between a number and 年 月 日, so "2026 年 11 月 鸥" stays two words.
        let joined = search.replacingOccurrences(of: #"(\d)\s+([年月日])"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"([年月])\s+(\d)"#, with: "$1$2", options: .regularExpression)
        return joined.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The outing's place in any of the ways it is shown: its full name, its short name, the province's and the country's
    /// names (京都府, 日本); a part of a name is enough, so 京都 finds 京都府.
    static func matches(_ outing: Outing, _ word: String) -> Bool {
        let regions = [OutingRegions.province(outing).map(OutingRegions.provinceName), OutingRegions.country(outing).map(OutingRegions.countryName)]
        return ([outing.placeName, shortPlaceName(outing.placeName)] + regions.compactMap { $0 })
            .contains { $0.localizedCaseInsensitiveContains(word) }
    }

    /// A date as people type it, as LIKE patterns on the local capture time ("2026-11-19T16:01:22"):
    /// 2026-11-19, 2026/11/19, 2026年11月19日 → that day; 2026年11月, 2026-11 → that month; 2026年, 2026 → that year;
    /// 11月19日, 11/19 → that day in any year; 11月 → that month in any year.
    static func dayPatterns(_ word: String) -> [String] {
        func two(_ value: Int) -> String { String(format: "%02d", value) }
        func groups(_ pattern: String) -> [Int]? {
            guard let match = word.firstMatch(of: try! Regex(pattern)) else { return nil }
            return (1..<match.output.count).compactMap { match.output[$0].substring.flatMap { Int($0) } }
        }
        let year = 1900...2100, month = 1...12, day = 1...31
        if let g = groups(#"^(\d{4})(?:[-/.](\d{1,2})[-/.](\d{1,2})|年(\d{1,2})月(\d{1,2})日?)$"#), g.count == 3,
           year ~= g[0], month ~= g[1], day ~= g[2] { return ["\(g[0])-\(two(g[1]))-\(two(g[2]))%"] }
        if let g = groups(#"^(\d{4})(?:[-/.](\d{1,2})|年(\d{1,2})月?)$"#), g.count == 2, year ~= g[0], month ~= g[1] {
            return ["\(g[0])-\(two(g[1]))-%"]
        }
        if let g = groups(#"^(\d{4})年?$"#), g.count == 1, year ~= g[0] { return ["\(g[0])-%"] }
        if let g = groups(#"^(\d{1,2})(?:[/](\d{1,2})|月(\d{1,2})日?)$"#), g.count == 2, month ~= g[0], day ~= g[1] {
            return ["____-\(two(g[0]))-\(two(g[1]))%"]
        }
        if let g = groups(#"^(\d{1,2})月$"#), g.count == 1, month ~= g[0] { return ["____-\(two(g[0]))-%"] }
        return []
    }
}
