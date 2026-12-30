import LinnetCore
import SwiftUI

/// Every species' IUCN status, from the Red List's birds kept on this Mac: the table that comes with the app, or the one made since from a
/// later Red List (`RedListUpdates`). They are found by eBird's code, whatever either list calls them now, so nothing is looked up online.
@MainActor
final class IUCNSync: ObservableObject {
    static let shared = IUCNSync()
    /// Empty when neither table can be read.
    @Published private(set) var birds: RedListBirds
    /// Bumped with the categories, so the atlas' order by conservation status is made again.
    @Published private(set) var revision = 0
    @Published private(set) var species: [IUCNSpecies] = []
    /// Each species' category by scientific name, for that order; and how many of them the Red List has assessed by themselves.
    @Published private(set) var categories: [String: String] = [:]
    private(set) var assessed = 0
    /// 设置's 离线使用, which holds for the Red List's updates too.
    @Published var offline = false
    private let kept: URL

    init(kept: URL = AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/RedList/red-list-birds.json")) {
        func read(_ url: URL?) -> RedListBirds? { url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? RedListBirds(data: $0) } }
        self.kept = kept
        let own = read(Bundle.main.url(forResource: "red-list-birds", withExtension: "json")) ?? .empty
        // An app that comes with one as late has read it through since.
        birds = read(kept).flatMap { $0.published > own.published ? $0 : nil } ?? own
    }
    /// The atlas' species, as it was just read.
    func update(_ species: [IUCNSpecies], offline: Bool) {
        self.offline = offline
        let unique = Array(Set(species)).sorted { ($0.scientific, $0.code ?? "") < ($1.scientific, $1.code ?? "") }
        if unique != self.species { self.species = unique; sortOut() }
    }
    /// Takes up a later table: at once for every page, and from now on.
    func use(_ birds: RedListBirds, keeping data: Data) throws {
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: kept, options: .atomic)
        self.birds = birds; sortOut()
    }
    /// The species' own status, else that of the species the Red List counts it under, else that it is not assessed. Nil only for one the
    /// table does not have.
    func status(_ species: IUCNSpecies) -> IUCNStatus? {
        switch birds.answer(species) {
        case .own(let status), .within(let status): status
        case .notAssessed: IUCNStatus(category: "NE")
        case .unknown: nil
        }
    }
    private func sortOut() {
        let answers = species.map { ($0, status($0)) }
        categories = answers.reduce(into: [:]) { $0[$1.0.scientific] = $1.1?.category }
        assessed = answers.count { $0.1.map { $0.isAssessed && !$0.isWithin } ?? false }
        revision += 1
    }

    /// Until 1.3.0 a person's own IUCN key filled in what the table then did not have. Nothing asks for it any more: what the app kept of it,
    /// the key in the keychain and the answers in the caches, goes.
    nonisolated static func forgetTheKey() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: KeychainScope.service("org.natureatlasstudio.iucn-api"), kSecAttrAccount: "api-token"] as [CFString: Any] as CFDictionary)
        try? FileManager.default.removeItem(at: AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/IUCN", isDirectory: true))
    }
}
