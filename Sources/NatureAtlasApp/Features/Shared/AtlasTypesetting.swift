import Foundation
import NatureAtlasCore
import SwiftUI

/// Which language a piece of text is set in, so each is drawn with its own glyphs: Japanese place and species names
/// with Japanese forms, Traditional Chinese with Traditional forms, Latin text (English names, scientific names,
/// English place names) with the Latin font and its own punctuation. The interface's own language is set once at each
/// root (`atlasInterfaceTypesetting`); Simplified Chinese names are set as such when that is another.
enum AtlasTypesetting {
    static let japanese = Locale.Language(identifier: "ja")
    static let traditional = Locale.Language(identifier: "zh-Hant")
    static let english = Locale.Language(identifier: "en")
    static let korean = Locale.Language(identifier: "ko")
    static let simplified = Locale.Language(identifier: "zh-Hans")
    /// The language to set a text in where it differs from the interface's own.
    static func setting(of text: String, region: String? = nil) -> Locale.Language? {
        if let language = language(of: text, region: region) { return language }
        guard InterfaceLanguage.current != .chinese, text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) else { return nil }
        return simplified
    }

    /// `region` is an eBird region code (JP-13, TW, CN-45) when the text is a place whose region is known; it settles
    /// Han-only names. Without one, Han text in Traditional or Japanese forms is taken as Japanese, as most of the
    /// library's places outside mainland China are in Japan.
    static func language(of text: String, region: String? = nil) -> Locale.Language? {
        var kana = false, hangul = false, han = false, latin = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: kana = true
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: hangul = true
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3005: han = true
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin = true
            default: break
            }
        }
        if kana { return japanese }
        if hangul { return korean }
        if han {
            let country = region.map { String($0.prefix(2)).uppercased() }
            switch country {
            case "JP": return japanese
            case "TW", "HK", "MO": return traditional
            case "CN": return nil
            default: return hasTraditionalForms(text) ? japanese : nil
            }
        }
        return latin ? english : nil
    }

    /// The country a recorded place lies in, as far as its glyphs depend on it: Japan, Taiwan, Hong Kong or Macau.
    static func region(latitude: Double?, longitude: Double?) -> String? {
        guard let lat = latitude, let lon = longitude else { return nil }
        if (21.8...25.4).contains(lat), (119.3...122.1).contains(lon) { return "TW" }
        if (22.1...22.6).contains(lat), (113.8...114.5).contains(lon) { return "HK" }
        if (22.1...22.25).contains(lat), (113.5...113.65).contains(lon) { return "MO" }
        if (24.0...45.6).contains(lat), (122.9...153.99).contains(lon) { return "JP" }
        return nil
    }
    /// A recorded place's name, set by where it lies.
    static func place(_ name: String, location: Location?) -> Text {
        text(name, region: region(latitude: location?.fields.latitude, longitude: location?.fields.longitude))
    }

    nonisolated(unsafe) private static let cache = NSCache<NSString, NSNumber>()
    /// Whether the text holds forms Simplified Chinese writes otherwise (園, 遊, 臨): Japanese or Traditional text.
    static func hasTraditionalForms(_ text: String) -> Bool {
        if let known = cache.object(forKey: text as NSString) { return known.boolValue }
        let simplified = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        let result = simplified != text
        cache.setObject(NSNumber(value: result), forKey: text as NSString)
        return result
    }

    /// The text as a `Text`, set in its own language; join pieces with `+` so each keeps its own.
    static func text(_ string: String, region: String? = nil) -> Text {
        let value = Text(verbatim: string)
        guard let language = setting(of: string, region: region) else { return value }
        return value.typesettingLanguage(language)
    }
}

extension View {
    /// The interface's own text in its language's glyphs (Simplified Chinese unless another is chosen), at every root that draws text (the window, the toolbar's
    /// items, floating menus, tooltips, the works grid's squares). Left alone, the system picks a font per character by
    /// the Mac's languages: with Japanese first, 已、就 came from a Japanese font and 验、证 (which Japanese does not
    /// write) from a Chinese one, so "已就绪" and "已保存" stood a size apart. Japanese and other names set their own.
    func atlasInterfaceTypesetting() -> some View {
        typesettingLanguage(Locale.Language(identifier: InterfaceLanguage.current.rawValue))
            .environment(\.locale, Locale(identifier: InterfaceLanguage.current.rawValue))
    }

    /// Sets the view's text in the language `text` is written in (see `AtlasTypesetting.language`).
    func typeset(_ text: String, region: String? = nil) -> some View {
        let language = AtlasTypesetting.setting(of: text, region: region)
        return typesettingLanguage(language ?? AtlasTypesetting.simplified, isEnabled: language != nil)
    }
    /// eBird names a place in its own language; set it with that language's glyphs.
    func placeTypesetting(_ outing: Outing) -> some View { typeset(outing.placeName, region: outing.regionCode) }
}

extension Text {
    /// Pieces of one line, each keeping its own language, colour and weight.
    static func run(_ parts: [Text], separator: String? = nil) -> Text {
        guard var line = parts.first else { return Text(verbatim: "") }
        for part in parts.dropFirst() {
            if let separator { line = Text("\(line)\(Text(verbatim: separator))\(part)") } else { line = Text("\(line)\(part)") }
        }
        return line
    }
}
