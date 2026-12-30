import LinnetCore
import SwiftUI

/// Whether eBird has published a taxonomy newer than the official tables kept in the library. While the app is open, at most once a
/// day and never with 设置's "仅使用离线缓存", one small public request reads the version eBird marks as latest (no key,
/// nothing about the library sent); no month is assumed, so a release is seen whenever it comes. 设置's 分类表 row
/// then says "v2027 已发布"; downloading and applying it stays 检查更新's, with its preview.
@MainActor
final class EBirdReleaseWatch: ObservableObject {
    static let shared = EBirdReleaseWatch()
    private static let versionKey = "ebird.taxonomy.latestVersion", checkedKey = "ebird.taxonomy.latestCheckedAt"
    static let interval: TimeInterval = 86_400
    /// The latest version eBird listed when last asked; kept between launches.
    @Published private(set) var latest: String? = UserDefaults.standard.string(forKey: versionKey)
    /// Under tests nothing is asked for.
    var enabled = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil

    /// Asks eBird when the last answer is a day old or more.
    func checkIfDue(store: LibraryStore, client: TaxonomyHTTPClient, now: Date = Date()) async {
        guard enabled, (try? await store.taxonomySyncSettings().offlineOnly) == false else { return }
        let checked = UserDefaults.standard.object(forKey: Self.checkedKey) as? Date
        if let checked, now.timeIntervalSince(checked) < Self.interval { return }
        guard let version = try? await TaxonomySyncService.latestEBirdVersion(client: client) else { return }
        latest = version
        UserDefaults.standard.set(version, forKey: Self.versionKey); UserDefaults.standard.set(now, forKey: Self.checkedKey)
    }

    /// The version to mention: eBird's latest when it is newer than the newest table kept (or none is kept).
    static func newer(latest: String?, installed: String?) -> String? {
        guard let latest else { return nil }
        guard let installed else { return latest }
        return latest.compare(installed, options: .numeric) == .orderedDescending ? latest : nil
    }
}
