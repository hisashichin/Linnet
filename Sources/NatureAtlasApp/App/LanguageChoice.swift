import AppKit
import NatureAtlasCore
import SwiftUI

/// The interface's language as the person chooses it, in 设置 › 通用 and on the first page of the setup.
extension InterfaceLanguage {
    static let key = "workspace.interfaceLanguage"
    /// Each in its own name, so it is found whatever the interface is in.
    var title: String { switch self { case .chinese: "简体中文"; case .japanese: "日本語"; case .english: "English" } }

    /// Called first of all when the app opens, before any text is made. The choice is handed to the system before anything
    /// is asked of the app's bundle: the bundle settles on a language at the first question, and the system's menus follow it.
    @MainActor static func start(defaults: UserDefaults = .standard) {
        let own = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }?["AppleLanguages"] as? [String]
        let language = opening(chosen: defaults.string(forKey: key), systemSettings: own?.first, usedBefore: LibraryPreferences.restoredRoot() != nil, system: Locale.preferredLanguages)
        // Kept from the first time on: a library made today would otherwise count as one in use before there was a choice.
        language.choose(defaults: defaults)
        if let file = Bundle.main.url(forResource: "Translations", withExtension: "json"), let data = try? Data(contentsOf: file) {
            do { try load(data) } catch { assertionFailure("Translations.json: \(error)") }
        }
    }
    /// The one chosen, unless 系统设置 has since been told another for this app (the two are written together here, so they
    /// differ only then); else Chinese for a library in use since before there was a choice; else as the Mac is set.
    static func opening(chosen: String?, systemSettings: String?, usedBefore: Bool, system: [String]) -> InterfaceLanguage {
        if let chosen = chosen.flatMap(InterfaceLanguage.init(rawValue:)) { return systemSettings.map { best(for: [$0]) } ?? chosen }
        return usedBefore ? .chinese : best(for: system)
    }
    /// The system's own menus and panels take their language from this when the app next opens.
    func choose(defaults: UserDefaults = .standard) {
        Self.use(self)
        defaults.set(rawValue, forKey: Self.key)
        defaults.set([rawValue], forKey: "AppleLanguages")
    }
    /// Whether the system's menus still speak another language than the one chosen.
    static var awaitsReopening: Bool { Bundle.main.preferredLocalizations.first != current.rawValue }
}
