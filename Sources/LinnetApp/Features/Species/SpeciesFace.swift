import AppKit
import LinnetCore
import SwiftUI

/// How the names of birds are set on a species' page: Songti, Hiragino Mincho or Baskerville by the language of the
/// name, Baskerville's italic for the scientific one. All of them come with macOS.
enum SpeciesFace: Equatable {
    case chinese, japanese, latin, scientific
    static func of(_ name: String, language: NameLanguage? = nil) -> SpeciesFace {
        switch AtlasTypesetting.language(of: name) {
        case AtlasTypesetting.english: return .latin
        case AtlasTypesetting.japanese: return .japanese
        case nil where !name.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }: return .latin
        default: return language == .japanese ? .japanese : .chinese
        }
    }
    var font: String {
        switch self { case .chinese: "STSongti-SC-Regular"; case .japanese: "HiraMinProN-W3"; case .latin: "Baskerville"; case .scientific: "Baskerville-Italic" }
    }
    /// Room between the letters, as a part of their size.
    var tracking: CGFloat { switch self { case .chinese: 0.06; case .japanese: 0.05; case .latin: 0; case .scientific: 0.01 } }
    /// Faces of one size look unlike in size: these stand well beside each other.
    var title: CGFloat { switch self { case .chinese: 28; case .japanese: 26.5; case .latin: 29; case .scientific: 27 } }
    var second: CGFloat { self == .latin ? 16.5 : 15.5 }
    var language: Locale.Language { switch self { case .chinese: AtlasTypesetting.simplified; case .japanese: AtlasTypesetting.japanese; case .latin, .scientific: AtlasTypesetting.english } }

    func text(_ string: String, size: CGFloat) -> Text {
        Text(verbatim: string).font(.custom(font, fixedSize: size)).tracking(size * tracking).typesettingLanguage(language)
    }
    func width(_ string: String, size: CGFloat) -> CGFloat {
        let face = NSFont(name: font, size: size) ?? .systemFont(ofSize: size)
        return (string as NSString).size(withAttributes: [.font: face, .kern: size * tracking]).width
    }
    /// The size at which a name fits a line, down to `least` of the full one.
    func fitted(_ string: String, in room: CGFloat, full: CGFloat, least: CGFloat) -> CGFloat {
        let wide = width(string, size: full)
        return wide <= room ? full : max(full * least, (full * room / wide * 2).rounded(.down) / 2)
    }
    /// A title whole on one line, smaller where it must be; only two names in one (“A / B”) take two lines.
    func title(_ name: String, in room: CGFloat) -> (lines: [String], size: CGFloat) {
        let size = fitted(name, in: room, full: title, least: 0.6)
        if width(name, size: size) <= room { return ([name], size) }
        guard let bar = name.firstIndex(of: "/") else { return ([name], size) }
        let lines = [String(name[...bar]), String(name[name.index(after: bar)...])].map { $0.trimmingCharacters(in: .whitespaces) }
        return (lines, lines.map { fitted($0, in: room, full: 21, least: 0.66) }.min() ?? 21)
    }
}
