import NatureAtlasCore
import SwiftUI

/// Every species' IUCN status. AviList's table, which comes with the app, gives most of them at once; a person who
/// saves an IUCN token has the rest (species eBird and BirdLife draw differently) asked for in one batch in the
/// background: when the token is saved, when the atlas is read with such a species that has no status kept (at launch
/// and after an import), or when 检查更新 is pressed. The keychain is read once per batch, and only when something is
/// due, because reading it may ask the person; species pages read only AviList and the kept statuses.
@MainActor
final class IUCNSync: ObservableObject {
    static let shared = IUCNSync()
    let store = IUCNStatusStore()
    /// The categories that come with the app; empty when the table cannot be read.
    let aviList: AviListStatuses = Bundle.main.url(forResource: "avilist-iucn", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? AviListStatuses(data: $0) } ?? .empty
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// Bumped as statuses are kept, so pages showing them read again.
    @Published private(set) var revision = 0
    /// Why the last batch stopped short, in the person's words; nil when it finished.
    @Published private(set) var problem: String?
    @Published private(set) var names: [String] = []
    /// The atlas' names AviList gives no category for: the ones the token's batch asks the Red List about.
    var uncovered: [String] { names.filter { aviList.status($0) == nil } }
    /// Each species' kept category by scientific name, for the atlas' order by conservation status.
    @Published private(set) var categories: [String: String] = [:]
    private var task: Task<Void, Never>?
    /// Batches that went through to the end, so the left rail can tell a finished batch from a stopped one.
    private(set) var completedBatches = 0
    /// The pause between two species, so a batch never presses the service.
    var pause: Duration = .milliseconds(400)
    /// Under tests the atlas is read too, and the person's real token may be in the keychain: nothing is asked for.
    var enabled = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    /// 设置's "仅使用离线缓存": no batch starts by itself; 检查更新 still asks, as the person pressed it.
    @Published var offline = false

    /// The atlas' scientific names, as it was just read; asks for any that are due.
    func update(names: [String], offline: Bool) {
        self.offline = offline
        let unique = Array(Set(names)).sorted()
        guard unique != self.names else { return }
        self.names = unique
        Task { await readCategories() }
        start(force: false)
    }

    /// Asks for what is due; with `force`, for every species again.
    func start(force: Bool) {
        guard enabled, !running, force || !offline, IUCNKeychain.hasKey else { return }
        let names = uncovered
        guard !names.isEmpty else { return }
        running = true; problem = nil
        task = Task { [weak self] in
            guard let self else { return }
            let due = force ? names : await store.due(names)
            done = 0; total = due.count
            defer { running = false; total = 0 }
            guard !due.isEmpty else { return }
            for (index, name) in due.enumerated() {
                if Task.isCancelled { return }
                do {
                    if let status = try await store.status(name, force: force, token: { IUCNKeychain.sessionToken() }) { categories[name] = status.category }
                    revision += 1
                } catch let error as IUCNError where error == .noKey || error == .rejectedKey {
                    problem = error.errorDescription; return
                } catch {
                    problem = L("部分物种暂时无法取得，稍后将自动重试。")
                }
                done = index + 1
                if index + 1 < due.count { try? await Task.sleep(for: pause) }
            }
            if !Task.isCancelled { completedBatches += 1 }
        }
    }

    /// The species' status: AviList's, else the one kept from the Red List.
    func status(_ scientific: String) async -> IUCNStatus? {
        if let status = aviList.status(scientific) { return status }
        return await store.cached(scientific)
    }
    private func readCategories() async {
        var result = await store.categories(uncovered)
        for name in names { if let status = aviList.status(name) { result[name] = status.category } }
        categories = result
    }

    /// The token was removed: nothing more is asked for.
    func stop() { task?.cancel(); task = nil; running = false; total = 0 }
}
