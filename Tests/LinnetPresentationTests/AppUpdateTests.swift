import SwiftUI
import XCTest

@MainActor final class AppUpdateTests: XCTestCase {
    /// Stands in for Sparkle: remembers what it was asked.
    private final class Engine: UpdateEngine {
        var asked: [String] = []
        var checksAutomatically = true
        var lastCheck: Date?
        func start() { asked.append("start") }
        func check() { asked.append("check") }
        func download() { asked.append("download") }
        func stopDownload() { asked.append("stop") }
        func skip() { asked.append("skip") }
        func relaunch() { asked.append("relaunch") }
    }
    private let update = AppUpdate(version: "1.0.2", bytes: 100_000_000, notes: [])
    private func ready() -> (AppUpdates, Engine) {
        let updates = AppUpdates(), engine = Engine(); updates.start(engine); engine.asked = []; return (updates, engine)
    }

    func testNotesAreReadAsLinesUnderTheirTitles() {
        XCTAssertEqual(AppUpdate.notes(from: "新增日语界面\n\n修正搜索\n"), [.init(title: nil, lines: ["新增日语界面", "修正搜索"])])
        XCTAssertEqual(AppUpdate.notes(from: "## 新增\n- 日语界面\n## 改进\n## 修正\n搜索"), [.init(title: "新增", lines: ["日语界面"]), .init(title: "修正", lines: ["搜索"])])
        XCTAssertTrue(AppUpdate.notes(from: " \n").isEmpty)
    }
    func testFromFoundToReopened() {
        let (updates, engine) = ready()
        updates.found(update); XCTAssertEqual(updates.update?.version, "1.0.2")
        updates.relaunch(); XCTAssertEqual(engine.asked, [], "nothing is downloaded yet")
        updates.download(); updates.received(30_000_000, of: 120_000_000); updates.received(10_000_000, of: 120_000_000)
        guard case .downloading(let now, let done) = updates.phase else { return XCTFail() }
        XCTAssertEqual(done, 40_000_000); XCTAssertEqual(now.bytes, 120_000_000, "the server's own size")
        updates.preparing(); updates.ready(); updates.relaunch()
        XCTAssertEqual(engine.asked, ["download", "relaunch"])
    }
    /// Stopped, the version is still there to be had; failed, it says why and can be tried again.
    func testADownloadCanBeStoppedOrFailAndBeTakenUpAgain() {
        let (updates, engine) = ready()
        updates.found(update); updates.download(); updates.stopDownload(); XCTAssertEqual(updates.phase, .found(update))
        updates.received(1, of: 2); XCTAssertEqual(updates.phase, .found(update), "what still arrives is not shown")
        let problem = UpdateProblem(title: "下载中断", reason: "无法连接 GitHub")
        updates.download(); updates.failed(problem); XCTAssertEqual(updates.phase, .failed(update, problem))
        updates.download(); XCTAssertEqual(engine.asked, ["download", "stop", "download", "download"])
    }
    func testASkippedVersionLeavesNothingBehind() {
        let (updates, engine) = ready()
        updates.found(update); updates.showsCard = true; updates.skip()
        XCTAssertNil(updates.update); XCTAssertFalse(updates.showsCard); XCTAssertEqual(engine.asked, ["skip"])
    }
    /// A check asked for is answered on the 关于 page; with a version already found there is nothing to ask.
    func testChecking() {
        let (updates, engine) = ready()
        updates.check(); updates.check(); XCTAssertEqual(engine.asked, ["check"]); XCTAssertEqual(updates.phase, .checking)
        updates.failed(UpdateProblem(reason: "未连接网络")); XCTAssertEqual(updates.phase, .unreachable("未连接网络")); XCTAssertNil(updates.update)
        updates.check(); updates.nothingNewer(); XCTAssertEqual(updates.phase, .latest)
        updates.found(update); updates.check(); XCTAssertEqual(updates.phase, .found(update)); XCTAssertEqual(engine.asked.count, 2)
    }
    private func host(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VStack { Spacer(); HStack { view; Spacer() } }); window.orderBack(nil); return window
    }
    private func settle() async { for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(30)) } }
    private func panels(_ window: NSWindow) -> [Int] { (window.childWindows ?? []).filter(\.isVisible).map(\.windowNumber) }

    /// The card stays open beside its icon from the first word to 重新打开; it was gone just as it was to offer that.
    func testTheCardStaysFromFoundToReady() async throws {
        let (updates, _) = ready(), window = host(UpdateButton(updates: updates).environmentObject(AppModel())); defer { window.orderOut(nil) }
        updates.found(update); await settle(); updates.showsCard = true; await settle()
        let card = panels(window); XCTAssertEqual(card.count, 1)
        for (what, step) in [("downloading", { updates.download() }), ("preparing", { updates.preparing() }), ("ready", { updates.ready() }), ("failed", { updates.failed(UpdateProblem(reason: "test")) })] as [(String, () -> Void)] {
            step(); await settle(); XCTAssertEqual(panels(window), card, what); XCTAssertTrue(updates.showsCard, what)
        }
    }
    /// Whatever a button is drawn with, its open panel is there.
    func testAPanelOutlivesAChangeOfItsButtonsIcon() async throws {
        final class Shown: ObservableObject { @Published var open = false; @Published var other = false }
        struct Trigger: View {
            @ObservedObject var shown: Shown
            var body: some View {
                Button { shown.open.toggle() } label: { if shown.other { Image(systemName: "star").resizable().scaledToFit().frame(width: 20, height: 20) } else { Circle().frame(width: 20, height: 20) } }
                    .atlasFloatingMenu(isPresented: $shown.open, takesKeyboardFocus: false) { Text(verbatim: "panel") }
            }
        }
        let shown = Shown(), window = host(Trigger(shown: shown)); defer { window.orderOut(nil) }
        shown.open = true; await settle(); XCTAssertEqual(panels(window).count, 1)
        for _ in 0..<2 { shown.other.toggle(); await settle(); XCTAssertEqual(panels(window).count, 1); XCTAssertTrue(shown.open) }
        shown.open = false; await settle(); XCTAssertEqual(panels(window).count, 0)
    }
    func testOpenedItLooksUnlessItDidWithinTheHour() {
        let now = Date(timeIntervalSince1970: 1_798_790_000)
        XCTAssertTrue(AppUpdates.looksWhenOpened(last: nil, now: now)); XCTAssertFalse(AppUpdates.looksWhenOpened(last: now, now: now))
        XCTAssertFalse(AppUpdates.looksWhenOpened(last: now - 3599, now: now)); XCTAssertTrue(AppUpdates.looksWhenOpened(last: now - 3600, now: now))
        XCTAssertTrue(AppUpdates.looksWhenOpened(last: now + 86_400, now: now), "the clock was put back since")
    }
    func testWithoutAnEngineNothingIsOffered() {
        let updates = AppUpdates(); XCTAssertFalse(updates.isAvailable)
        updates.check(); XCTAssertEqual(updates.phase, .idle)
    }
    func testProblemsAreSaidInWords() {
        func sparkle(_ code: Int, _ inner: NSError? = nil) -> NSError { NSError(domain: "SUSparkleErrorDomain", code: code, userInfo: inner.map { [NSUnderlyingErrorKey: $0] } ?? [:]) }
        func said(_ error: NSError) -> String { let problem = UpdateProblem(error); return problem.title + "：" + problem.reason }
        XCTAssertEqual(said(sparkle(2001, NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))), "下载中断：未连接网络")
        XCTAssertEqual(said(sparkle(2001, sparkle(2001, NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))), "下载中断：无法连接 GitHub")
        XCTAssertEqual(said(sparkle(1000)), "下载中断：无法从 GitHub 读取更新")
        // A package that was changed on its way comes as a failed installation, its signature's error within.
        XCTAssertEqual(said(sparkle(4005, sparkle(3001))), "更新未完成：安装包验证未通过，未安装")
        XCTAssertEqual(UpdateProblem(sparkle(1002, sparkle(3001)), reading: true).reason, "更新信息验证未通过，已忽略")
        XCTAssertEqual(said(sparkle(4005)), "更新未完成：安装时出错，仍为原来的版本")
    }
    /// The keys and the address the app is shipped with: a release that cannot be updated could never be put right.
    func testTheAppKnowsWhereItsUpdatesComeFrom() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let info = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("Sources/LinnetApp/Resources/Info.plist")))
        XCTAssertTrue(try XCTUnwrap(info["SUFeedURL"] as? String).hasPrefix("https://"))
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(info["SUPublicEDKey"] as? String))?.count, 32)
        for key in ["SUEnableAutomaticChecks", "SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed"] { XCTAssertEqual(info[key] as? Bool, true, key) }
    }
}
