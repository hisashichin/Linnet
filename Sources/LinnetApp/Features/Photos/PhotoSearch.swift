import Foundation
import LinnetCore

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

    /// Words split on spaces, with the spaces people put around 年 月 日 dropped first ("2026 年 11 月" is one word); a date in
    /// English ("Nov 2026", "Nov 30, 2026") is one word with its spaces.
    static func split(_ search: String) -> [String] {
        // Only between a number and 年 月 日, so "2026 年 11 月 鸥" stays two words.
        let joined = search.replacingOccurrences(of: #"(\d)\s+([年月日])"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"([年月])\s+(\d)"#, with: "$1$2", options: .regularExpression)
        var left = joined.split(whereSeparator: \.isWhitespace)[...], words: [String] = []
        while let first = left.first {
            let date = month(first) == nil ? nil : [3, 2].first { $0 <= left.count && !dayPatterns(left.prefix($0).joined(separator: " ")).isEmpty }
            words.append(left.prefix(date ?? 1).joined(separator: " ")); left = left.dropFirst(date ?? 1)
        }
        return words
    }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    /// The month of an English name, in full or cut to three letters or more (Nov, Sept).
    private static func month(_ name: some StringProtocol) -> Int? {
        let name = name.lowercased().trimmingCharacters(in: .punctuationCharacters)
        return name.count < 3 ? nil : months.firstIndex { $0.hasPrefix(name) }.map { $0 + 1 }
    }
    /// A date in English in the numbers `dayPatterns` reads: Nov 30, 2026 → 2026-11-30.
    private static func numbered(_ word: String) -> String? {
        let parts = word.split { " ,.".contains($0) }
        guard let name = parts.first, let month = month(name) else { return nil }
        switch parts.count {
        // Alone, "jun" is more often the beginning of a bird's name in pinyin (军舰鸟), except where the interface writes months so.
        case 1: return InterfaceLanguage.current == .english || months.contains(name.lowercased()) ? "\(month)月" : nil
        case 2: return parts[1].count == 4 ? "\(parts[1])-\(month)" : "\(month)/\(parts[1])"
        case 3: return "\(parts[2])-\(month)-\(parts[1])"
        default: return nil
        }
    }

    /// The outing's place in any of the ways it is shown: its full name, its short name, the province's and the country's
    /// names (京都府, 日本); a part of a name is enough, so 京都 finds 京都府.
    static func matches(_ outing: Outing, _ word: String) -> Bool {
        let regions = [OutingRegions.province(outing).map(OutingRegions.provinceName), OutingRegions.country(outing).map(OutingRegions.countryName)]
        return ([outing.placeName, shortPlaceName(outing.placeName)] + regions.compactMap { $0 })
            .contains { $0.localizedCaseInsensitiveContains(word) } || matches(outing, monthInName: word)
    }
    /// "Port May 2026": what reads as a month may be a word of the place's name, and the rest the day.
    private static func matches(_ outing: Outing, monthInName word: String) -> Bool {
        let parts = word.split(separator: " ", maxSplits: 1).map(String.init)
        return parts.count == 2 && outing.placeName.split { !$0.isLetter }.contains { $0.caseInsensitiveCompare(parts[0]) == .orderedSame } && OutingsModel.dateMatches(outing.date, parts[1])
    }

    /// A date as people type it, as LIKE patterns on the local capture time ("2026-11-19T16:01:22"):
    /// 2026-11-19, 2026/11/19, 2026年11月19日 → that day; 2026年11月, 2026-11 → that month; 2026年, 2026 → that year;
    /// 11月19日, 11/19 → that day in any year; 11月 → that month in any year. The same in English: Nov 19, 2026; Nov 2026; Nov 19; November.
    static func dayPatterns(_ word: String) -> [String] {
        if let numbered = numbered(word) { return dayPatterns(numbered) }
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
