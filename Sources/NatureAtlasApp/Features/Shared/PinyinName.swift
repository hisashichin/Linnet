import Foundation

/// A Chinese name as it is typed on a Latin keyboard: 绿头鸭 is found by "lvtouya" (or "lutouya"), by its first letters
/// "lty", and by a part of either from any of its characters on ("touya", "ty"). Never from the middle of a syllable, or
/// English words would find birds that have nothing to do with them.
struct PinyinName: Sendable {
    private struct Form: Sendable {
        let letters: [UInt8]
        /// Where each character's syllable begins.
        let starts: [Int]
        let initials: Bool
    }
    private let forms: [Form]

    /// Characters read otherwise in birds' names than macOS reads them by themselves (长尾, 西藏, 地鸫, 佛法僧, 民都洛, 杓鹬).
    private static let readings: [Character: String] = ["长": "chang", "藏": "zang", "地": "di", "佛": "fo", "都": "du", "杓": "shao"]

    /// Nil for a name without Chinese characters, and for a Japanese one.
    init?(_ name: String) {
        func han(_ scalar: Unicode.Scalar) -> Bool { (0x3400...0x9FFF).contains(scalar.value) || scalar.value >= 0x20000 }
        guard name.unicodeScalars.contains(where: han), !name.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) else { return nil }
        var syllables: [String] = []
        for part in name.split(whereSeparator: { !$0.unicodeScalars.allSatisfy(han) }) {
            let characters = Array(part), read = (String(part).applyingTransform(.mandarinToLatin, reverse: false) ?? "").split(separator: " ")
            guard read.count == characters.count else { continue }
            syllables += zip(characters, read).map { character, latin in
                Self.readings[character] ?? String(latin).precomposedStringWithCanonicalMapping.map { "üǖǘǚǜ".contains($0) ? "v" : String($0) }.joined()
                    .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            }
        }
        guard !syllables.isEmpty else { return nil }
        func form(_ parts: [String], initials: Bool = false) -> Form {
            var letters: [UInt8] = [], starts: [Int] = []
            for part in parts { starts.append(letters.count); letters += Array(part.utf8) }
            return Form(letters: letters, starts: starts, initials: initials)
        }
        var forms = [form(syllables)]
        if syllables.contains(where: { $0.contains("v") }) { forms.append(form(syllables.map { $0.replacingOccurrences(of: "v", with: "u") })) }
        if syllables.count > 1 { forms.append(form(syllables.map { String($0.prefix(1)) }, initials: true)) }
        self.forms = forms
    }

    /// The letters of a word typed for it, or nil when it cannot be pinyin: another script, a digit, a single letter.
    static func query(_ word: String) -> [UInt8]? {
        let letters = Array(word.lowercased().replacingOccurrences(of: "ü", with: "v").utf8).filter { $0 != 0x20 && $0 != 0x27 }
        return letters.count > 1 && letters.allSatisfy { (0x61...0x7A).contains($0) } ? letters : nil
    }

    /// 0 the whole name, 1 its beginning or all its first letters, 2 from a later character on; nil when it does not match.
    func rank(_ query: [UInt8]) -> Int? {
        var best: Int?
        for form in forms where form.letters.count >= query.count {
            for (index, start) in form.starts.enumerated() where form.letters.count - start >= query.count && form.letters[start] == query[0] {
                guard form.letters[start..<(start + query.count)].elementsEqual(query) else { continue }
                if index == 0, form.letters.count == query.count, !form.initials { return 0 }
                best = min(best ?? 2, index == 0 && (!form.initials || form.letters.count == query.count) ? 1 : 2)
                break
            }
        }
        return best
    }

    /// Whether the word is in the name as written, or typed for it in pinyin. For the search fields of the pages.
    static func found(_ word: String, in name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        if name.localizedCaseInsensitiveContains(word) { return true }
        guard let letters = query(word) else { return false }
        return kept(name)?.rank(letters) != nil
    }
    private final class Box { let value: PinyinName?; init(_ value: PinyinName?) { self.value = value } }
    /// Read once for each name.
    nonisolated(unsafe) private static let read = NSCache<NSString, Box>()
    private static func kept(_ name: String) -> PinyinName? {
        if let box = read.object(forKey: name as NSString) { return box.value }
        let value = PinyinName(name); read.setObject(Box(value), forKey: name as NSString); return value
    }
}
