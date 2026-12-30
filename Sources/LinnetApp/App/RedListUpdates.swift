import LinnetCore
import SwiftUI

/// Whether a later Red List than the app's table is out, and bringing the table up to date. As with eBird's yearly table it is only asked
/// about, once a day; the 21 MB are fetched when the person says so in 设置 › 物种资料. The table made from them is kept in the caches and
/// used until the app itself comes with one as late.
@MainActor
final class RedListUpdates: ObservableObject {
    static let shared = RedListUpdates()
    enum Step: Equatable { case checking, downloading(done: Int64, total: Int64?), reading }
    static let interval: TimeInterval = 86_400
    private static let publishedKey = "iucn.redList.latestPublished", checkedKey = "iucn.redList.latestCheckedAt"
    private let defaults: UserDefaults, sync: IUCNSync
    /// The day the latest one was published ("2026-07-28"), as last heard; kept between launches.
    @Published private(set) var latest: String?
    @Published private(set) var step: Step?
    /// When it was last asked for by hand and found to be the one the app has.
    @Published private(set) var foundCurrent: Date?
    @Published private(set) var problem: String?
    /// Updates that went through to the end, for the left rail.
    private(set) var completed = 0
    private var task: Task<Void, Never>?
    /// Under tests nothing is asked for.
    var enabled = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    /// The archive, saying as it comes how much of it is there.
    var fetch: @Sendable (_ progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws -> Data = { try await RedListDownload.archive(progress: $0) }

    init(defaults: UserDefaults = .standard, sync: IUCNSync = .shared) { self.defaults = defaults; self.sync = sync; latest = defaults.string(forKey: Self.publishedKey) }

    /// The day the one to mention was published: later than the table in use.
    var newer: String? { latest.flatMap { $0 > sync.birds.published && !sync.birds.published.isEmpty ? $0 : nil } }
    var isUpdating: Bool { switch step { case .downloading, .reading: true; case .checking, nil: false } }

    /// Asks when the last answer is a day old or more, unless 离线使用 is on.
    func checkIfDue(offline: Bool, client: TaxonomyHTTPClient, now: Date = Date()) async {
        guard enabled, !offline, step == nil else { return }
        if let checked = defaults.object(forKey: Self.checkedKey) as? Date, now.timeIntervalSince(checked) < Self.interval, checked <= now { return }
        guard let day = try? await RedListArchive.latest(client: client) else { return }
        heard(day, now)
    }
    private func heard(_ day: String, _ now: Date) { latest = day; defaults.set(day, forKey: Self.publishedKey); defaults.set(now, forKey: Self.checkedKey) }

    /// 检查更新: asked for by hand.
    func check(client: TaxonomyHTTPClient) {
        guard step == nil else { return }
        step = .checking; problem = nil; foundCurrent = nil
        task = Task {
            defer { step = nil }
            do { heard(try await RedListArchive.latest(client: client), Date()); if newer == nil { foundCurrent = Date() } }
            catch { if !Task.isCancelled { problem = L("暂时无法连接 GBIF，请稍后再试。") } }
        }
    }
    /// 下载更新.
    func update() {
        guard step == nil else { return }
        step = .downloading(done: 0, total: nil); problem = nil; foundCurrent = nil
        task = Task {
            defer { step = nil }
            do {
                let zip = try await fetch { done, total in Task { @MainActor in if case .downloading? = self.step { self.step = .downloading(done: done, total: total) } } }
                try Task.checkCancellation(); step = .reading
                let birds = sync.birds, made = try await Task.detached(priority: .userInitiated) { try birds.updated(from: zip) }.value
                try Task.checkCancellation()
                try sync.use(made.birds, keeping: made.data)
                // The archive says itself when it is from; what GBIF said of it would otherwise be mentioned again and again.
                latest = made.birds.published; defaults.set(made.birds.published, forKey: Self.publishedKey); completed += 1
            } catch { if !Task.isCancelled { problem = error is URLError ? L("下载没有完成，请稍后再试。") : L("下载的资料无法使用，已保留现有的资料。") } }
        }
    }
    func stop() { task?.cancel() }
    /// Until what runs has ended, for the tests.
    func settled() async { await task?.value }
}

/// The archive from GBIF's own server and no other, kept in a temporary file only while it comes. That server often drops the connection
/// before the end; it goes on from where it was, as it allows.
enum RedListDownload {
    static let limit: Int64 = 120_000_000
    static func archive(progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws -> Data {
        var request = URLRequest(url: RedListArchive.download, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Linnet (public taxonomy cache)", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await goingOn { rest in
            let watch = Watch(progress)
            if let rest { return try await URLSession.shared.download(resumeFrom: rest, delegate: watch) }
            return try await URLSession.shared.download(for: request, delegate: watch)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        // 206: the rest of one begun before.
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206, let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file)
    }
    /// Again after a lost connection, with what is needed to go on from there; five times in all, and not when it was stopped.
    static func goingOn<T: Sendable>(pause: Duration = .seconds(1), isolation: isolated (any Actor)? = #isolation, _ start: (_ rest: Data?) async throws -> T) async throws -> T {
        var rest: Data?
        for _ in 0..<4 {
            do { return try await start(rest) }
            catch let error as URLError where error.code != .cancelled && error.code != .notConnectedToInternet { rest = error.downloadTaskResumeData }
            try await Task.sleep(for: pause)
        }
        return try await start(rest)
    }
    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Int64, Int64?) -> Void
        private var watching: NSKeyValueObservation?, said: Int64 = 0
        init(_ progress: @escaping @Sendable (Int64, Int64?) -> Void) { self.progress = progress }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            // About once for every half megabyte: enough for a line of text.
            watching = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
                guard let self else { return }
                let done = task.countOfBytesReceived, all = task.countOfBytesExpectedToReceive
                if done > RedListDownload.limit { task.cancel(); return }
                if done - said >= 500_000 || done == all { said = done; progress(done, all > 0 ? all : nil) }
            }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

extension AppModel {
    /// Whether eBird has a newer taxonomy, and whether a later Red List is out: each asked at most once a day, also when the app stays open
    /// for days. 设置 says so; nothing is downloaded.
    func watchReleases(_ library: LibraryStore) {
        releaseWatch?.cancel(); let client = taxonomyHTTPClient
        if RedListUpdates.shared.enabled { Task.detached(priority: .background) { IUCNSync.forgetTheKey() } }
        releaseWatch = Task {
            while !Task.isCancelled {
                await EBirdReleaseWatch.shared.checkIfDue(store: library, client: client)
                await RedListUpdates.shared.checkIfDue(offline: (try? await library.taxonomySyncSettings().offlineOnly) ?? true, client: client)
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }
}
