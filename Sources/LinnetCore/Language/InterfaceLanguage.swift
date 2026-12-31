import Foundation
import Synchronization

/// The languages the interface is written in. Simplified Chinese is the one in the code itself.
public enum InterfaceLanguage: String, CaseIterable, Sendable {
    case chinese = "zh-Hans", japanese = "ja", english = "en"

    /// The one in use, and its translations (`Translations.json`: the Chinese, then English and Japanese). Changed on the
    /// main thread when the app opens and when another is chosen; read wherever a text is made.
    public static var current: InterfaceLanguage { state.withLock { $0.language } }
    public static func use(_ language: InterfaceLanguage) { state.withLock { $0.language = language } }
    /// The first of these languages the interface has, else English.
    public static func best(for languages: [String]) -> InterfaceLanguage {
        for code in languages.map({ $0.lowercased() }) {
            if code.hasPrefix("zh") { return .chinese }
            if code.hasPrefix("ja") { return .japanese }
            if code.hasPrefix("en") { return .english }
        }
        return .english
    }
    public static func load(_ file: Data) throws {
        var table: [String: [String]] = [:]
        for rows in try JSONDecoder().decode([String: [[String]]].self, from: file).values {
            for row in rows where row.count == 3 { table[row[0]] = [row[1], JapaneseLines.kept(row[2])] }
        }
        state.withLock { $0.table = table }
    }

    private struct State { var language = InterfaceLanguage.chinese; var table: [String: [String]] = [:] }
    private static let state = Mutex(State())
    fileprivate static func translation(of key: String) -> String? {
        state.withLock { state in
            guard state.language != .chinese, let row = state.table[key] else { return nil }
            return row[state.language == .english ? 0 : 1]
        }
    }
}

/// Japanese has no spaces, so a line may end inside a word ("アップデートし／てください"). A sentence is given word joiners, which show
/// nothing and take no room, wherever the next character belongs to what stands before it: a line then ends after the kana that close
/// a word, after a particle, or at a mark. Short texts stand on one line and are left as they are.
public enum JapaneseLines {
    static let shortest = 18
    public static func kept(_ text: String) -> String {
        guard text.count >= shortest else { return text }
        let characters = Array(text)
        var result = ""
        for (index, next) in characters.enumerated() {
            if index > 0, isLetter(characters[index - 1]), isLetter(next), !endsWord(characters, at: index - 1) { result.append("\u{2060}") }
            result.append(next)
        }
        return result
    }
    /// Whether a line may end after this kana, by what stands on both sides of it. There is no dictionary here: it knows the few cases
    /// the interface's own sentences have.
    private static func endsWord(_ text: [Character], at index: Int) -> Bool {
        let kana = text[index], next = text[index + 1], before = index > 0 ? text[index - 1] : " "
        guard isHiragana(kana) else { return false }
        if isHiragana(next) {
            // を is nothing but a particle; the others are one right after a kanji or katakana, unless they are the end of a verb (上がる, 確定できる).
            if kana == "を" { return true }
            guard isLetter(before), !isHiragana(before) else { return false }
            switch kana {
            case "は": return true
            case "の": return !"みで".contains(next)
            case "に": return !"はも".contains(next)
            case "が": return !"るりっれら".contains(next)
            case "で": return !"きすしはも".contains(next)
            case "と": return !"すしはも".contains(next)
            case "も": return !"るりっ".contains(next)
            default: return false
            }
        }
        // The kana inside a verb made of two (読み込む, 取り下げる, ダウンロードし直す), and この and その, stay with what follows.
        if isLetter(before), !isHiragana(before) { return !"いきしちみりぎびえけせてねべめれげ".contains(kana) }
        if "おご".contains(kana) { return false }
        return !(kana == "の" && "こそ".contains(before))
    }
    private static func scalar(_ character: Character) -> UInt32 { character.unicodeScalars.first?.value ?? 0 }
    private static func isHiragana(_ character: Character) -> Bool { (0x3041...0x309F).contains(scalar(character)) }
    /// Kana, the long mark, 々 and kanji.
    private static func isLetter(_ character: Character) -> Bool { let code = scalar(character); return (0x3041...0x30FA).contains(code) || (0x30FC...0x30FF).contains(code) || code == 0x3005 || (0x4E00...0x9FFF).contains(code) }
}

extension Int {
    /// "1347", "12,480": a comma from five digits on, where the eye can no longer take a number in at once. The same in all three languages.
    public var grouped: String {
        guard magnitude >= 10_000 else { return "\(self)" }
        var digits = String(magnitude), at = digits.endIndex
        while let next = digits.index(at, offsetBy: -3, limitedBy: digits.startIndex), next > digits.startIndex { digits.insert(",", at: next); at = next }
        return (self < 0 ? "-" : "") + digits
    }
}

/// A text of the interface as the code writes it, in Chinese, with its values apart: "已复制 \(n) 张" is looked up as
/// "已复制 {0} 张", so a translation can put the values where its own language has them.
public struct Phrase: ExpressibleByStringInterpolation, Sendable {
    let key: String
    let values: [String]
    public init(stringLiteral value: String) { key = value; values = [] }
    public init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; values = stringInterpolation.values }
    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + interpolationCount * 3) }
        public mutating func appendLiteral(_ literal: String) { key += literal }
        public mutating func appendInterpolation<T>(_ value: T) { key += "{\(values.count)}"; values.append("\(value)") }
        /// A count is written as everywhere else in the interface ("296,420"); a year has four digits and stays as it is.
        public mutating func appendInterpolation(_ value: Int) { key += "{\(values.count)}"; values.append(value.grouped) }
    }
}

/// The text in the interface's language. `as` tells apart uses one Chinese word covers and other languages do not
/// ("选片" the step, "选片" the button): it is looked up as "选片|button" first.
public func L(_ phrase: Phrase, as use: String? = nil) -> String {
    let translated = use.flatMap { InterfaceLanguage.translation(of: phrase.key + "|" + $0) } ?? InterfaceLanguage.translation(of: phrase.key)
    return Phrase.fill(translated ?? phrase.key, phrase.values)
}
/// For a text kept as a value (an enum's raw value, which is also what is saved).
public func L(text: String) -> String { InterfaceLanguage.translation(of: text) ?? text }

extension Phrase {
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    /// "{0}" is the first value; "{0|photo|photos}" is the first word when that value is 1, else the second (either may
    /// hold values of its own); "{1:month}" and "{1:mon}" name the month of that number in English, in full or in three letters.
    static func fill(_ template: some StringProtocol, _ values: [String]) -> String {
        guard !values.isEmpty, template.contains("{") else { return String(template) }
        var result = "", rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = closing(open, in: rest) {
            result += rest[..<open]
            let parts = rest[rest.index(after: open)..<close].split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            let named = parts[0].split(separator: ":")
            if named.count == 2, let index = Int(named[0]), values.indices.contains(index), let month = Int(values[index]), (1...12).contains(month) {
                result += named[1] == "mon" ? String(months[month - 1].prefix(3)) : months[month - 1]
            } else if let index = Int(parts[0]), values.indices.contains(index) {
                result += parts.count == 3 ? fill(values[index] == "1" ? parts[1] : parts[2], values) : values[index]
            } else { result += rest[open...close] }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
    private static func closing(_ open: Substring.Index, in text: Substring) -> Substring.Index? {
        var depth = 0
        for index in text[open...].indices {
            if text[index] == "{" { depth += 1 } else if text[index] == "}" { depth -= 1; if depth == 0 { return index } }
        }
        return nil
    }
}
