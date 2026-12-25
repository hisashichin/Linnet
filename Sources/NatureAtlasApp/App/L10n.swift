import Foundation
import NatureAtlasCore

/// The texts kept by name in `Localizable.strings` (Chinese), in the interface's language.
enum L10n {
    private static let chinese = Bundle.main.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    static func text(_ key: String) -> String { L(text: chinese.localizedString(forKey: key, value: nil, table: nil)) }
}
