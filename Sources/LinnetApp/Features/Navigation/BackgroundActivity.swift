import AppKit
import Combine
import LinnetCore
import SwiftUI

/// One piece of work behind the pages, as the left rail's list shows it.
struct BackgroundActivityItem: Identifiable {
    enum State { case running, paused, finished }
    typealias Action = (title: String, hint: String, role: AtlasTintedButtonStyle.Role, symbol: String?, run: () -> Void)
    let id: String
    let title: String
    var detail: String
    /// The detail with the short name of its place, for where the whole does not fit, and the place in full, said under the pointer then.
    var short: (detail: String, place: String)?
    var done: Int
    /// Nil while the amount is not known yet (reading a folder).
    let total: Int?
    let unit: String
    var state = State.running
    /// The detail begins with what it is doing now ("正在识别 · …"), which is left out once done.
    var stage = false
    var action: Action?
    /// What the button to its page says: most are an outing's.
    var openTitle = L("打开出行")
    var open: (() -> Void)?
    /// As the list shows it once done: the full count, no "正在…" stage, nothing to press but the outing.
    var finishing: BackgroundActivityItem {
        var item = self
        if let total { item.done = total }
        if stage { item.detail = Self.withoutStage(detail); item.short = short.map { (Self.withoutStage($0.detail), $0.place) } }
        item.action = nil
        return item
    }
    private static func withoutStage(_ detail: String) -> String {
        let parts = detail.components(separatedBy: " · ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : detail
    }
}

/// The work that goes on while the person is elsewhere: an outing's identification and suggested stars (or reading its
/// originals), originals being copied or moved into their folder, the Red List's update, a check of the species data, and the names filled
/// in after an import. Thumbnails and names are left out (too brief to matter), as are checklist imports and backups, which keep their own
/// progress on screen, and finished photos added by themselves, whose copy does not say how far it is.
///
/// A paused task stays listed until it is continued or its outing or member changes. A task that finishes (not one
/// that is stopped or cancelled) stays as "已完成"; once nothing runs or waits the ring turns into a blue check, which
/// goes after 6 seconds counted only while the app is in front, the pointer is off it and its list is closed.
@MainActor final class BackgroundActivityTracker: ObservableObject {
    enum Ring: Equatable { case none, running(Double?), paused(Double?), done }
    @Published private(set) var items: [BackgroundActivityItem] = []
    @Published private(set) var ring = Ring.none
    var hovering = false { didSet { if hovering != oldValue { restartFade() } } }
    var listOpen = false { didSet { if listOpen != oldValue { restartFade() } } }

    private weak var model: AppModel?
    private var subscriptions: Set<AnyCancellable> = []
    private var scheduled = false
    private var live: [BackgroundActivityItem] = []
    /// What each task last looked like, with its completion count then: a task that leaves with the count unchanged
    /// was stopped or cancelled, and simply goes.
    private var last: [String: (item: BackgroundActivityItem, token: Int)] = [:]
    /// Finished, held a moment in case the next step follows (identifying hands over to suggested stars).
    private var lingering: [String: BackgroundActivityItem] = [:]
    private var lingerTasks: [String: Task<Void, Never>] = [:]
    private var finished: [BackgroundActivityItem] = []
    private var fade: Task<Void, Never>?
    private var clearing: Task<Void, Never>?
    static let handOver: Duration = .seconds(4)
    static let doneShown: Duration = .seconds(6)

    init(model: AppModel) {
        self.model = model
        let changes: [AnyPublisher<Void, Never>] = [
            model.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            model.outingsModel.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            TaxonomySettingsModel.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            RedListUpdates.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            PhotoCopyStatus.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        // objectWillChange comes before the change: read the new values on the next turn, once for a burst of changes.
        Publishers.MergeMany(changes).sink { [weak self] in self?.schedule() }.store(in: &subscriptions)
        let center = NotificationCenter.default
        center.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.restartFade() }.store(in: &subscriptions)
        center.publisher(for: NSApplication.didResignActiveNotification).sink { [weak self] _ in self?.fade?.cancel() }.store(in: &subscriptions)
        schedule()
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.scheduled = false; self?.update() }
    }

    private func token(_ id: String) -> Int {
        guard let model else { return 0 }
        switch id {
        case "outing": return model.outingsModel.completedRuns
        case "red-list": return RedListUpdates.shared.completed
        case "taxonomy-check": return TaxonomySettingsModel.shared.completedChecks
        case "photo-copy": return PhotoCopyStatus.shared.completed
        default: return model.taxonomyEnrichRuns
        }
    }

    private func update() {
        guard let model else { return }
        let now = Self.current(model: model, outings: model.outingsModel)
        let ids = Set(now.map(\.id))
        for item in now {
            // Back, or its next step began: not finished after all.
            lingerTasks[item.id]?.cancel(); lingerTasks[item.id] = nil; lingering[item.id] = nil
            finished.removeAll { $0.id == item.id }
        }
        for (id, seen) in last where !ids.contains(id) {
            guard seen.item.state == .running, token(id) != seen.token else { continue }
            let done = seen.item.finishing
            lingering[id] = done
            lingerTasks[id] = Task { [weak self] in
                try? await Task.sleep(for: Self.handOver)
                guard !Task.isCancelled, let self, var item = self.lingering.removeValue(forKey: id) else { return }
                self.lingerTasks[id] = nil
                item.state = .finished
                self.finished.removeAll { $0.id == id }; self.finished.append(item)
                self.publish()
            }
        }
        last = Dictionary(now.map { ($0.id, ($0, token($0.id))) }, uniquingKeysWith: { a, _ in a })
        live = now
        publish()
    }

    private func publish() {
        let held = lingering.values.sorted { $0.id < $1.id }
        let running = live.filter { $0.state == .running } + held
        let paused = live.filter { $0.state == .paused }
        let next: Ring
        if !running.isEmpty { next = .running(Self.fraction(running)) }
        else if !paused.isEmpty { next = .paused(Self.fraction(paused)) }
        else if !finished.isEmpty { next = .done }
        else { next = .none }
        // Something running or paused that simply went (stopped, or a step handing over to the next, as after
        // "继续处理"): the ring waits 2 seconds before going, so a gap neither flickers nor closes the open list.
        if next == .none, ring != .none, ring != .done {
            guard clearing == nil else { return }
            clearing = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.clearing = nil; self.ring = .none; self.items = []
            }
            return
        }
        clearing?.cancel(); clearing = nil
        // A new task after the check: the finished ones are history.
        if case .done = ring, case .running = next { finished = [] }
        let shown = next == .none ? [] : live + held + finished.filter { done in !live.contains { $0.id == done.id } }
        if next != ring { ring = next }
        items = shown
        restartFade()
    }

    private static func fraction(_ items: [BackgroundActivityItem]) -> Double? {
        let counted = items.filter { ($0.total ?? 0) > 0 }
        let total = counted.reduce(0) { $0 + ($1.total ?? 0) }, done = counted.reduce(0) { $0 + min($1.done, $1.total ?? 0) }
        return total > 0 ? Double(done) / Double(total) : nil
    }

    private func restartFade() {
        fade?.cancel(); fade = nil
        guard ring == .done, !hovering, !listOpen, NSApp.isActive else { return }
        fade = Task { [weak self] in
            try? await Task.sleep(for: Self.doneShown)
            guard !Task.isCancelled, let self else { return }
            self.finished = []
            withAnimation(.easeOut(duration: 0.3)) { self.publish() }
        }
    }

    /// What runs or waits now.
    static func current(model: AppModel, outings: OutingsModel) -> [BackgroundActivityItem] {
        var items: [BackgroundActivityItem] = []
        if let outing = outings.selected, outings.work != nil || outings.pausedWithWork {
            let day = OutingText.day(outing.date) + " · ", name = locationNameParts(outing.placeName).primary, place = day + name, short = (detail: day + shortPlaceName(outing.placeName), place: name)
            let onOuting = model.selection?.page == .outings && outings.browsing != .map
            let open: (() -> Void)? = onOuting ? nil : { [weak model] in
                model?.outingRequest = .outing(outing.id); model?.navigate(to: .outings)
            }
            // Of all the outing's photos, going on, paused and done alike, as its steps count them.
            let through = outings.processedCount
            if outings.isProcessing {
                let stage = (outings.identifying ? L("正在识别") : L("正在自动评星")) + " · "
                items.append(BackgroundActivityItem(
                    id: "outing", title: L("识别与自动评星"), detail: stage + place, short: (stage + short.detail, name),
                    done: through.done, total: through.of, unit: L("张"), stage: true,
                    action: (L("暂停处理"), L("暂停本次出行的处理；可在此继续"), .plain, nil, { outings.pauseProcessing() }), open: open))
            } else if let work = outings.work {
                let title = L("读取原片")
                // The whole folder is read, whichever outing asked for it; only folders chosen for one are that outing's.
                let owner = model.perspectivePeople.first { $0.id == outing.id.personID }?.displayName
                let whose = outings.originalsRoot == nil ? place : owner.map { L("\($0) 的原片文件夹") } ?? L("原片文件夹")
                items.append(BackgroundActivityItem(
                    id: "outing", title: title, detail: whose, short: outings.originalsRoot == nil ? short : nil, done: work.done, total: work.total, unit: L("张"),
                    action: (L("停止"), L("停止读取；可在出行页继续"), .plain, "stop.fill", { outings.stop() }), open: open))
            } else {
                items.append(BackgroundActivityItem(
                    id: "outing", title: L("识别与自动评星"), detail: place, short: short, done: through.done, total: through.of, unit: L("张"), state: .paused,
                    action: (L("继续处理"), L("继续识别与自动评星"), .pending, nil, { outings.resumeProcessing() }), open: open))
            }
        }
        // Photos being copied into the photo folders (整理's page shows the same; the copy goes on wherever one is).
        if let run = PhotoCopyStatus.shared.run, !run.finished, let progress = run.progress {
            let kind = PhotoCopyStatus.shared.pending?.kind, onPage = model.selection?.page == .inbox && kind.map { model.organizeSection == .photos($0) } ?? false
            items.append(BackgroundActivityItem(
                id: "photo-copy", title: run.moving ? L("移动原片") : L("复制原片"), detail: WorksFolderText.bytes(progress.bytesDone) + " / " + WorksFolderText.bytes(progress.bytesTotal),
                done: progress.done, total: progress.total, unit: L("张"),
                action: (L("停止"), run.moving ? L("已移动的照片保留在目标文件夹，其余不再移动") : L("已复制完整的照片保留，其余不再复制"), .plain, "stop.fill", { model.stopPhotoCopy() }),
                openTitle: L("查看"), open: onPage ? nil : { [weak model] in if let kind = PhotoCopyStatus.shared.pending?.kind { model?.openOrganize(.photos(kind)) } }))
        }
        // The Red List's update, asked for in 设置, goes on with 设置 closed.
        let redList = RedListUpdates.shared
        if redList.isUpdating {
            let mega: (Int64) -> Int = { Int(($0 + 500_000) / 1_000_000) }
            var done = 0, total: Int?
            if case .downloading(let bytes, let all) = redList.step { done = mega(bytes); total = all.map(mega) }
            items.append(BackgroundActivityItem(
                id: "red-list", title: L("更新 IUCN 红色名录"), detail: redList.step == .reading ? L("正在整理…") : L("从 GBIF 下载"), done: done, total: total, unit: "MB",
                action: (L("停止"), L("停止下载，保留现有的资料"), .plain, "stop.fill", { redList.stop() })))
        }
        // So does its check; the preview waits in 物种资料.
        let check = TaxonomySettingsModel.shared
        if check.checking {
            items.append(BackgroundActivityItem(
                id: "taxonomy-check", title: L("检查物种资料"), detail: (check.progress?.message ?? L("eBird 分类表和物种名称")) + L(" · 结果见“设置 › 物种资料”"),
                done: check.progress?.completed ?? 0, total: check.progress.map(\.total), unit: L("种")))
        }
        if model.isEnrichingAfterImport {
            items.append(BackgroundActivityItem(id: "taxonomy", title: L("取得物种名称"), detail: L("导入完成后自动进行"), done: 0, total: nil, unit: ""))
        }
        return items
    }
}

/// The left rail's ring above the gear: there only while something runs, waits or has just finished; a click opens the
/// list beside it.
struct BackgroundActivityButton: View {
    @ObservedObject var activity: BackgroundActivityTracker
    @State private var presented = false

    var body: some View {
        if activity.ring != .none {
            let items = activity.items
            Button { presented.toggle() } label: {
                BackgroundActivityRing(ring: activity.ring)
                    .frame(width: 20, height: 20)
                    .frame(width: AtlasShellStyle.navigationTargetSize, height: AtlasShellStyle.navigationTargetSize).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(selected: presented, rail: true))
            .onHover { activity.hovering = $0 }
            .atlasTooltip(Self.summary(items, prefix: L("后台任务 · ")), edge: .right)
            .accessibilityLabel(Self.summary(items, prefix: L("后台任务，")))
            .accessibilityIdentifier("nav.activity")
            .atlasFloatingMenu(isPresented: $presented, width: 320, edge: .trailing, takesKeyboardFocus: false) {
                BackgroundActivityPanel(items: items, close: { presented = false })
            }
            .onChange(of: presented) { _, open in activity.listOpen = open }
            .onDisappear { activity.hovering = false; activity.listOpen = false }
            .transition(.opacity)
        }
    }
    static func summary(_ items: [BackgroundActivityItem], prefix: String = "") -> String {
        let running = items.filter { $0.state == .running }.count, paused = items.filter { $0.state == .paused }.count
        if running == 0 && paused == 0 { return prefix + L("全部完成") }
        return prefix + [running > 0 ? L("\(running) 项进行中") : nil, paused > 0 ? L("\(paused) 项已暂停") : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A ring of r 8 in the 24 grid, stroke 2 as every Lucide icon: a continuous circle reads larger than an icon with gaps, so r 10 (Lucide circle) and r 9 (loader-circle) both looked bigger than the gear beside it. Running: an amber arc for the progress (unfinished progress is amber across
/// the app), a turning quarter without a count. Paused: the arc grey and still. Done: the arc runs full (0.25 s, as a
/// progress bar), turns blue and Lucide circle-check's tick is drawn in (0.25 s); no scaling, no bounce.
struct BackgroundActivityRing: View {
    let ring: BackgroundActivityTracker.Ring
    @State private var turning = false
    @State private var check: CGFloat = 0
    @State private var blue = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var fraction: Double {
        switch ring { case .running(let f), .paused(let f): return f.map { max(0.03, $0) } ?? 0.25; case .done: return 1; case .none: return 0 }
    }
    private var indeterminate: Bool { if case .running(nil) = ring { return true }; return false }
    private var paused: Bool { if case .paused = ring { return true }; return false }
    private var done: Bool { ring == .done }

    var body: some View {
        let line: CGFloat = 2 * 20 / 24, diameter: CGFloat = 16 * 20 / 24
        let arc: Color = blue ? AtlasStyle.Palette.blue : paused ? Color.primary.opacity(0.6) : AtlasStyle.Palette.amber
        ZStack {
            // The track in the rail icons' own grey (they are drawn at 72 %), lighter: at 14 % the same line read thinner.
            Circle().stroke(Color.primary.opacity(0.32), lineWidth: line)
            Circle().trim(from: 0, to: fraction)
                .stroke(arc, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90 + (indeterminate && turning ? 360 : 0)))
                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: fraction)
            CheckTick().trim(from: 0, to: check)
                .stroke(AtlasStyle.Palette.blue, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                // Scaled with the ring (8 of circle-check's 10), the line kept.
                .frame(width: 16, height: 16)
        }
        .frame(width: diameter, height: diameter)
        .onAppear { if indeterminate { spin() }; if done { finish(animated: false) } }
        .onChange(of: indeterminate) { _, now in if now { spin() } else { turning = false } }
        .onChange(of: done) { _, now in if now { finish(animated: true) } else { check = 0; blue = false } }
    }
    private func spin() {
        guard !reduceMotion else { return }
        turning = false
        withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { turning = true }
    }
    private func finish(animated: Bool) {
        guard animated, !reduceMotion else { blue = true; check = 1; return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard done else { return }
            withAnimation(.easeOut(duration: 0.15)) { blue = true }
            withAnimation(.easeOut(duration: 0.25)) { check = 1 }
        }
    }
}

/// Lucide circle-check's tick (m16 9-5.5 5.5L8 12), drawn from its left end.
private struct CheckTick: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 8 * s, y: 12 * s))
        path.addLine(to: CGPoint(x: 10.5 * s, y: 14.5 * s))
        path.addLine(to: CGPoint(x: 16 * s, y: 9 * s))
        return path
    }
}

/// The list: each task's name and count, where it is, a thin bar, and what can be done about it.
struct BackgroundActivityPanel: View {
    let items: [BackgroundActivityItem]
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("后台任务")).font(AtlasStyle.Scale.cardTitle)
                Spacer(minLength: 8)
                Text(BackgroundActivityButton.summary(items)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
            }
            .padding(.bottom, 14)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.vertical, 14) }
                row(item)
            }
        }
        .padding(16)
        .accessibilityElement(children: .contain).accessibilityLabel(L("后台任务"))
    }

    private func row(_ item: BackgroundActivityItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1).layoutPriority(1)
                if item.state == .paused {
                    Text(L("已暂停")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(AtlasStyle.Palette.ink.opacity(0.1), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
                }
                Spacer(minLength: 8)
                // Where the name needs the room, what is counted goes and the numbers stay.
                ViewThatFits(in: .horizontal) { Text(count(item)); if let total = item.total, total > 0 { Text(verbatim: "\(item.done.grouped) / \(total.grouped)") } }
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
            }
            Group {
                if let short = item.short {
                    // As on the home page, the park without its city reads better than both with their middles gone.
                    ViewThatFits(in: .horizontal) { Text(item.detail); Text(short.detail).atlasTooltip(short.place) }
                } else { Text(item.detail).truncationMode(.middle) }
            }
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().lineLimit(1)
            if let total = item.total, total > 0 {
                let fraction = item.state == .finished ? 1 : min(1, Double(item.done) / Double(total))
                let fill: Color = item.state == .finished ? AtlasStyle.Palette.blue : item.state == .paused ? AtlasStyle.Palette.ink.opacity(0.35) : AtlasStyle.Palette.amber
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in Capsule().fill(fill).frame(width: proxy.size.width * fraction) }
                    }
                    .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: fraction)
                    .padding(.top, 4)
            }
            if item.state == .finished || item.action != nil || item.open != nil {
                HStack(spacing: 8) {
                    if item.state == .finished {
                        HStack(spacing: 5) {
                            AtlasIcon(symbol: "checkmark.circle", size: 12)
                            Text(L("已完成"))
                        }
                        .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                        Spacer(minLength: 8)
                    }
                    if let action = item.action {
                        Button(action.title) { action.run() }.buttonStyle(AtlasTintedButtonStyle(role: action.role, symbol: action.symbol))
                            .atlasTooltip(action.hint).accessibilityIdentifier("activity." + item.id + ".action")
                    }
                    if let open = item.open {
                        Button(item.openTitle) { close(); open() }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
                            .accessibilityIdentifier("activity." + item.id + ".open")
                    }
                }
                .frame(minHeight: 22)
                .padding(.top, 6)
            }
        }
    }

    private func count(_ item: BackgroundActivityItem) -> String {
        if let total = item.total, total > 0 { return "\(item.done.grouped) / \(total.grouped) \(item.unit)" }
        if item.state == .finished { return "" }
        return item.done > 0 ? "\(item.done.grouped) \(item.unit)" : L("进行中")
    }
}
