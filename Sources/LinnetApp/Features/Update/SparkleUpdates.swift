import LinnetCore
import AppKit
import Sparkle

/// Sparkle behind `AppUpdates`: it reads the release feed, downloads, checks the signature and puts the new version in
/// place; everything shown is the app's own. Only the app's target has this file; the tests use a stand-in engine.
@MainActor final class SparkleUpdates: NSObject, UpdateEngine, SPUUserDriver, SPUUpdaterDelegate {
    /// Set in a copy made to try an update with (see Docs/ARCHITECTURE.md): the feed it reads instead.
    static let feedKey = "LinnetUpdateFeed"
    /// The version last found, kept so that after quitting the icon is there again at once, not a day later.
    private static let knownKey = "updates.found"
    private static var testFeed: String? { (Bundle.main.object(forInfoDictionaryKey: feedKey) as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private var updater: SPUUpdater?
    private let updates: AppUpdates
    private var foundReply: ((SPUUserUpdateChoice) -> Void)?
    private var readyReply: ((SPUUserUpdateChoice) -> Void)?
    private var cancelDownload: (() -> Void)?
    /// A check made only to go on with the download ("重试", or after "停止").
    private var downloadsWhenFound = false
    private var expected: Int64?

    static func startIfAllowed() {
        guard FormalLibrary.isFormalBuild || testFeed != nil else { return }
        AppUpdates.shared.start(SparkleUpdates(AppUpdates.shared))
    }
    private init(_ updates: AppUpdates) { self.updates = updates }

    func start() {
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        do { try updater.start() } catch { self.updater = nil; return }
        guard updater.automaticallyChecksForUpdates else { return }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        var known = UserDefaults.standard.string(forKey: Self.knownKey)
        if let found = known, found.compare(current, options: .numeric) != .orderedDescending { UserDefaults.standard.removeObject(forKey: Self.knownKey); known = nil }
        if known != nil || AppUpdates.looksWhenOpened(last: updater.lastUpdateCheckDate) { updater.checkForUpdatesInBackground() }
    }
    var checksAutomatically: Bool { get { updater?.automaticallyChecksForUpdates ?? false } set { updater?.automaticallyChecksForUpdates = newValue } }
    var lastCheck: Date? { updater?.lastUpdateCheckDate }

    func check() { if let updater { updater.checkForUpdates() } else { updates.failed(UpdateProblem(reason: L("更新组件未能启动"))) } }
    func download() {
        if let reply = foundReply { foundReply = nil; reply(.install) } else { downloadsWhenFound = true; check() }
    }
    func stopDownload() { downloadsWhenFound = false; cancelDownload?(); cancelDownload = nil }
    func skip() {
        UserDefaults.standard.removeObject(forKey: Self.knownKey)
        if let reply = foundReply { foundReply = nil; reply(.skip) }
    }
    func relaunch() { if let reply = readyReply { readyReply = nil; reply(.install) } }

    // MARK: SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? { MainActor.assumeIsolated { Self.testFeed } }

    // MARK: SPUUserDriver

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        UserDefaults.standard.set(item.displayVersionString, forKey: Self.knownKey)
        if downloadsWhenFound { downloadsWhenFound = false; reply(.install); return }
        // Downloaded earlier and only waiting: nothing to ask but when.
        let update = AppUpdate(version: item.displayVersionString, date: item.date, bytes: Int64(item.contentLength), notes: AppUpdate.notes(from: item.itemDescription ?? ""))
        updates.found(update)
        if state.stage == .installing { readyReply = reply; updates.ready() } else { foundReply = reply }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        downloadsWhenFound = false; UserDefaults.standard.removeObject(forKey: Self.knownKey); updates.nothingNewer(); acknowledgement()
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        downloadsWhenFound = false; updates.failed(UpdateProblem(error as NSError, reading: updates.update == nil)); acknowledgement()
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) { cancelDownload = cancellation; expected = nil }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { expected = Int64(expectedContentLength) }
    func showDownloadDidReceiveData(ofLength length: UInt64) { updates.received(Int64(length), of: expected) }
    func showDownloadDidStartExtractingUpdate() { cancelDownload = nil; updates.preparing() }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { readyReply = reply; updates.ready() }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() {}
    func dismissUpdateInstallation() { foundReply = nil; readyReply = nil; cancelDownload = nil }
}
