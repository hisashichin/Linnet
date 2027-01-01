import Foundation
import LinnetCore
import SwiftUI

/// A version that can be had, as the release feed describes it.
struct AppUpdate: Equatable {
    let version: String
    var date: Date?
    var bytes: Int64 = 0
    var notes: [Group] = []
    /// "新增", "改进", "修正" with their lines; a short release is one group without a title.
    struct Group: Equatable { var title: String?; var lines: [String] = [] }

    /// The feed's notes: a line for each change, "## 新增" above those that belong together.
    static func notes(from text: String) -> [Group] {
        var groups: [Group] = []
        for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix("#") { groups.append(Group(title: line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))); continue }
            let words = line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
            if groups.isEmpty { groups.append(Group()) }
            groups[groups.count - 1].lines.append(words)
        }
        return groups.filter { !$0.lines.isEmpty }
    }
    /// "1.0.2 · 120 MB"
    var size: String? { bytes > 0 ? Self.megabytes(bytes) + " MB" : nil }
    static func megabytes(_ bytes: Int64) -> String { (Double(bytes) / 1_000_000).rounded().formatted(.number.grouping(.never).precision(.fractionLength(0))) }
}

/// What does the checking, downloading and installing (Sparkle, in `SparkleUpdates`; a stand-in in the tests).
@MainActor protocol UpdateEngine: AnyObject {
    var checksAutomatically: Bool { get set }
    var lastCheck: Date? { get }
    func start()
    /// Asked by the person: the answer is shown whatever it is.
    func check()
    func download()
    func stopDownload()
    func skip()
    /// Closes the app, puts the new version in its place and opens it.
    func relaunch()
}

/// Updates of the app itself: looked for when the app opens and once a day, said by a quiet icon above the gear, taken only when the person asks.
@MainActor final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()

    enum Phase: Equatable {
        case idle, checking, latest
        case found(AppUpdate)
        case downloading(AppUpdate, done: Int64)
        case preparing(AppUpdate)
        case ready(AppUpdate)
        /// A download or an installation that did not work out, and why.
        case failed(AppUpdate, UpdateProblem)
        /// A check asked for that could not be made.
        case unreachable(String)
    }
    @Published private(set) var phase = Phase.idle
    /// The card beside the rail's icon.
    @Published var showsCard = false
    private var engine: UpdateEngine?
    /// Off in the review copy and development builds, which are replaced by building them.
    var isAvailable: Bool { engine != nil }
    var lastCheck: Date? { engine?.lastCheck }
    var checksAutomatically: Bool {
        get { engine?.checksAutomatically ?? false }
        set { objectWillChange.send(); engine?.checksAutomatically = newValue }
    }

    func start(_ engine: UpdateEngine) { guard self.engine == nil else { return }; self.engine = engine; objectWillChange.send(); engine.start() }

    /// The version the rail's icon stands for; nil when there is none to show.
    var update: AppUpdate? {
        switch phase {
        case .found(let update), .downloading(let update, _), .preparing(let update), .ready(let update), .failed(let update, _): update
        case .idle, .checking, .latest, .unreachable: nil
        }
    }

    /// Whether to look as the app opens: looked for only once a day, a version just released was not heard of until the next. Opened again within the
    /// hour there is nothing to ask.
    nonisolated static func looksWhenOpened(last: Date?, now: Date = Date()) -> Bool { last.map { !(0..<3600).contains(now.timeIntervalSince($0)) } ?? true }

    // MARK: Asked by the person

    func check() { guard update == nil, phase != .checking, let engine else { return }; phase = .checking; engine.check() }
    func download() {
        guard let update, let engine else { return }
        switch phase { case .found, .failed: break; default: return }
        phase = .downloading(update, done: 0); engine.download()
    }
    func stopDownload() { guard let update, case .downloading = phase else { return }; engine?.stopDownload(); phase = .found(update) }
    func skip() { guard case .found = phase else { return }; engine?.skip(); showsCard = false; phase = .idle }
    func relaunch() { guard case .ready = phase else { return }; engine?.relaunch() }

    // MARK: Told by the engine

    func found(_ update: AppUpdate) { phase = .found(update) }
    func nothingNewer() { phase = .latest }
    func received(_ bytes: Int64, of total: Int64?) {
        guard case .downloading(var update, let done) = phase else { return }
        if let total, total > 0 { update.bytes = total }
        phase = .downloading(update, done: done + bytes)
    }
    func preparing() { if let update { phase = .preparing(update) } }
    func ready() { if let update { phase = .ready(update) } }
    func failed(_ problem: UpdateProblem) { if let update { phase = .failed(update, problem) } else { phase = .unreachable(problem.reason) } }
}

/// What to say when something went wrong: a title and, under it, why.
struct UpdateProblem: Equatable {
    let title: String
    let reason: String

    init(title: String = L("更新未完成"), reason: String) { self.title = title; self.reason = reason }
    /// `reading`: while the feed was asked, before there was anything to install.
    init(_ error: NSError, reading: Bool = false, host: String = "GitHub") {
        // Sparkle's own numbers (SUErrors.h) and the network's error often lie within a general one.
        let all = Self.chain(error), codes = Set(all.filter { $0.domain != NSURLErrorDomain }.map(\.code))
        if let network = all.first(where: { $0.domain == NSURLErrorDomain }) {
            self.init(title: L("下载中断"), reason: network.code == NSURLErrorNotConnectedToInternet ? L("未连接网络") : L("无法连接 ") + host)
        } else if !codes.isDisjoint(with: [1003, 1005]) { self.init(reason: L("请先将 Linnet 移到“应用程序”文件夹"))
        } else if codes.contains(4012) { self.init(reason: L("没有写入“应用程序”文件夹的权限"))
        } else if !codes.isDisjoint(with: [3000, 3001, 3002, 4009, 2]) { self.init(reason: reading ? L("更新信息验证未通过，已忽略") : L("安装包验证未通过，未安装"))
        } else if codes.contains(where: { (1000..<2100).contains($0) }) { self.init(title: L("下载中断"), reason: L("无法从 \(host) 读取更新"))
        } else { self.init(reason: L("安装时出错，仍为原来的版本")) }
    }
    private static func chain(_ error: NSError) -> [NSError] {
        let within = (error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] ?? []) + [error.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
        return [error] + within.flatMap(chain)
    }
}
