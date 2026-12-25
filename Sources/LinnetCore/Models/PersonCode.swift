import Foundation

public enum PersonCode {
    /// What a member's avatar can show and still be read. Libraries made before may hold longer ones (the record allows
    /// twelve), which stay as they are until edited.
    public static let maximumLength = 6
    /// What is typed as a code: letters and digits, capitals, no more than six.
    public static func typed(_ text: String) -> String {
        String(text.folding(options: .widthInsensitive, locale: nil).uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(maximumLength))
    }

    /// The file-name code a name gives: the initials of its words ("Helen Clark" → HC), a Chinese name by its syllables
    /// ("陈华" → CH), a single word by its first two letters; a number is added when someone already has it.
    public static func suggested(for name: String, taken: some Collection<String>) -> String {
        let latin = (name.applyingTransform(.toLatin, reverse: false) ?? name).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = latin.uppercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        var base = words.count > 1 ? String(words.prefix(4).compactMap(\.first)) : String((words.first ?? "").prefix(2))
        if base.isEmpty { base = "P" }
        let used = Set(taken.map { $0.uppercased() })
        var code = base, number = 2
        while used.contains(code) { code = base + String(number); number += 1 }
        return code
    }
}
