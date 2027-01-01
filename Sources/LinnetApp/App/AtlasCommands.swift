import Combine
import LinnetCore
import SwiftUI

/// The system writes its own items as "关于Linnet", with no space before the app's Latin name. Only their
/// titles are corrected, after every change to a menu (the system builds them anew), so the items stay the system's, with
/// everything they do ("退出并保留窗口" under ⌥ too).
@MainActor enum AtlasMenuTitles {
    private static var observers: [NSObjectProtocol] = []
    static func start() {
        guard observers.isEmpty else { return }
        // At once, not a moment later: the titles are written again as the menu opens. Correcting one is itself a change,
        // after which there is nothing left to correct.
        observers = [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                if Thread.isMainThread { MainActor.assumeIsolated { correct() } }
            }
        }
        correct()
    }
    private static func correct() {
        guard let menu = NSApp?.mainMenu?.items.first?.submenu, let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String else { return }
        for item in menu.items { let title = spaced(item.title, app: app); if title != item.title { item.title = title } }
    }
    nonisolated static func spaced(_ title: String, app: String) -> String {
        guard let range = title.range(of: app), range.lowerBound > title.startIndex, title[title.index(before: range.lowerBound)] != " " else { return title }
        return title.replacingCharacters(in: range, with: " " + app)
    }
}

extension NSImage {
    /// The app's icon in the app's own appearance, for the system's alerts and about panel: the icon they would draw follows
    /// the Mac's icon style instead, a dark plate on a light window.
    static var appPlate: NSImage? { NSImage(named: "AppPlate") }
}
extension NSAlert {
    static func atlas() -> NSAlert { let alert = NSAlert(); if let plate = NSImage.appPlate { alert.icon = plate }; return alert }
}

/// What the open desk can do, handed to the menu bar while the desk holds the keyboard. Its items carry the desk's
/// own keys (P, X, 1–5…) only then, and not while the species search has the keyboard, so typing is never taken
/// by the menu; a key the menu does not take still reaches the desk, which does the same thing.
struct DeskMenuActions {
    let picking: Bool
    let typing: Bool
    let mode: (OutingsModel.DeskMode) -> Void
    let candidate: (Int, Bool) -> Void
    let skip: () -> Void
    let reject: () -> Void
    let drawBox: () -> Void
    let search: () -> Void
    let pick: () -> Void
    let exclude: () -> Void
    let unflag: () -> Void
    let rate: (Int) -> Void
    let adopt: (Bool) -> Void
    let toggleView: () -> Void
    let actualSize: () -> Void
    let autoAdjust: () -> Void
    let back: () -> Void
}
extension FocusedValues {
    @Entry var deskMenu: DeskMenuActions?
}

/// What the menu bar asks of 出行. It hears of a change only when an answer is another: watching the outings themselves, every photo read
/// made the menus anew.
@MainActor final class OutingMenus: ObservableObject {
    struct Answers: Equatable {
        /// An outing is on the page, not the desk or the map over it, and the desk has something of it to open on.
        var identifies = false, picks = false
        var hasFilters = false
        @MainActor init(_ outings: OutingsModel) {
            let shows = outings.selected != nil && outings.desk == nil && outings.browsing != .map
            identifies = shows && !outings.openGroups.isEmpty
            picks = shows && !outings.photos.isEmpty
            hasFilters = outings.hasFilters
        }
    }
    @Published private(set) var answers: Answers
    private var following: AnyCancellable?
    init(_ outings: OutingsModel) {
        answers = Answers(outings)
        // `objectWillChange` comes before the change: the new values are read on the next turn.
        following = outings.objectWillChange.throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true).receive(on: DispatchQueue.main)
            .sink { [weak self, weak outings] in
                guard let self, let outings else { return }
                let now = Answers(outings); if now != answers { answers = now }
            }
    }
}

struct AtlasCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject private var outings: OutingMenus
    @FocusedObject private var presentation: AtlasToolbarPresentation?
    @FocusedValue(\.deskMenu) private var desk
    @AppStorage(PhotoWallSize.key) private var wallSize = 1
    init(model: AppModel) { self.model = model; outings = model.outingMenus }

    var body: some Commands {
        // The app's own page names its sources; the system's panel stands in where 设置 cannot open (during the first setup).
        CommandGroup(replacing: .appInfo) {
            Button(L("关于 Linnet")) {
                if presentation?.showAbout(for: model) != true {
                    NSApp.orderFrontStandardAboutPanel(options: NSImage.appPlate.map { [.applicationIcon: $0] } ?? [:])
                }
            }
            // Answered on the same page; a version already found shows there.
            Button(L("检查更新…")) { if presentation?.showAbout(for: model) == true { AppUpdates.shared.check() } }
                .disabled(presentation == nil || !model.allowsWorkspaceCommands || !AppUpdates.shared.isAvailable)
        }
        CommandGroup(replacing: .appSettings) {
            Button(L("设置…")) { presentation?.showSettings(for: model) }
                .keyboardShortcut(",")
                .disabled(presentation == nil || !model.allowsWorkspaceCommands)
        }
        // There is no help book; the system's item only opened "未找到帮助".
        CommandGroup(replacing: .help) {
            Button(L("界面介绍")) { model.beginTour() }.disabled(!model.canShowTour)
            // Always: what went wrong may be that no library opens.
            Button(L("反馈问题")) { FeedbackForm.open() }
        }
        CommandGroup(after: .newItem) {
            Button(L10n.text("library.create")) { run { await $0.chooseNewLibrary() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!model.allowsWorkspaceCommands || !model.canChooseLibrary)
            Button(L10n.text("library.open")) { run { await $0.chooseExistingLibrary() } }
                .keyboardShortcut("o")
                .disabled(!model.allowsWorkspaceCommands || !model.canChooseLibrary)
        }
        CommandGroup(after: .importExport) {
            Menu(L10n.text("experience.import")) {
                Button(L10n.text("experience.importPhotos")) { run { await $0.choosePhotosToAdd() } }
                    .keyboardShortcut("i", modifiers: [.command])
                Button(L10n.text("experience.importCSV")) { run { await $0.chooseObservationCSV() } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }.disabled(!canUseLibrary)
            Button(L10n.text("experience.backup")) {
                guard model.allowsWorkspaceCommands else { return }
                model.isMaintenancePresented = true
            // With no library open too: one that is damaged is put back from here.
            }.disabled(!model.allowsWorkspaceCommands)
        }
        CommandGroup(after: .textEditing) {
            Button(L10n.text("experience.find")) { model.requestPageSearch() }
                .keyboardShortcut("f")
                .disabled(model.canSearchCurrentPage != true)
        }
        CommandGroup(after: .toolbar) {
            Toggle(L("显示检查器"), isOn: Binding(get: { model.showsInspector }, set: { model.setInspectorVisible($0) }))
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!model.canToggleInspector)
            Menu(L("照片大小")) {
                ForEach(PhotoWallSize.titles.indices, id: \.self) { size in
                    Toggle(PhotoWallSize.titles[size], isOn: Binding(get: { wallSize == size }, set: { if $0 { wallSize = size } }))
                }
            }
            .disabled(!model.supportsInspector || !model.offersInspector)
            // Without keys of its own, as in the viewer. The title changes, as the system's own item for the window does.
            Button(model.isPhotoImmersive ? L("退出全屏") : L("全屏看照片")) { model.togglePhotoFullScreen() }
                .disabled(!model.canTogglePhotoFullScreen)
            Divider()
            Button(L("继续鉴定")) { Task { await model.outingsModel.continueIdentifying() } }
                .disabled(!showsOutings || !outings.answers.identifies)
            Button(L("继续选片")) { model.outingsModel.startPicking() }
                .disabled(!showsOutings || !outings.answers.picks)
            Divider()
            Button(L10n.text("action.refresh")) { run { await $0.refresh() } }
                .keyboardShortcut("r")
                .disabled(!canUseLibrary)
            Button(L10n.text("experience.resetFilters")) { model.resetCurrentPageFilters() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!canUseLibrary || model.hasCurrentPageFilters != true)
        }
        CommandMenu(L10n.text("experience.go")) {
            ForEach(Array(AtlasDestination.pages.enumerated()), id: \.element.id) { index, destination in
                Button(destination.title) {
                    model.openPage(destination)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                .disabled(model.snapshot == nil || !model.allowsNavigation)
            }
            Divider()
            Button(L("年度回顾")) { model.showReview() }
                .disabled(model.reviewCover == nil || model.review != nil || !model.allowsNavigation)
        }
        CommandMenu(L("鉴定")) { deskItems }
    }

    /// 出行 is on screen, with no photo open large over it.
    private var showsOutings: Bool { model.selection == .outings && !model.isViewingPhoto && model.allowsWorkspaceCommands }

    /// The desk's keys as menu items, in the order of its own key list (the “?” in its toolbar).
    @ViewBuilder private var deskItems: some View {
        let picking = desk?.picking == true
        Toggle(L("鉴定"), isOn: Binding(get: { desk != nil && !picking }, set: { if $0 { desk?.mode(.identify) } })).disabled(desk == nil)
        Toggle(L("选片"), isOn: Binding(get: { picking }, set: { if $0 { desk?.mode(.pick) } })).disabled(desk == nil)
        Divider()
        if picking {
            deskItem(L("留用"), "p") { $0.pick() }
            deskItem(L("排除"), "x") { $0.exclude() }
            deskItem(L("取消旗标", as: "menu"), "u") { $0.unflag() }
            Menu(L("评星")) {
                ForEach(1...5, id: \.self) { stars in
                    deskItem(String(repeating: "★", count: stars), KeyEquivalent(Character("\(stars)"))) { $0.rate(stars) }
                }
            }
            .disabled(desk == nil)
            deskItem(L("清除星级", as: "menu"), "0") { $0.rate(0) }
            deskItem(L("采纳自动星级"), .return) { $0.adopt(false) }
            deskItem(L("整组采纳"), .return, modifiers: .shift) { $0.adopt(true) }
        } else {
            Menu(L("确认为候选")) {
                ForEach(1...5, id: \.self) { number in
                    deskItem(L("候选 \(number)"), KeyEquivalent(Character("\(number)"))) { $0.candidate(number, false) }
                }
            }
            .disabled(desk == nil)
            Menu(L("添加物种")) {
                ForEach(1...5, id: \.self) { number in
                    deskItem(L("候选 \(number)"), KeyEquivalent(Character("\(number)")), modifiers: .shift) { $0.candidate(number, true) }
                }
            }
            .disabled(desk == nil)
            deskItem(L("非鸟类", as: "menu"), "0") { $0.candidate(0, false) }
            deskItem(L("跳过本组", as: "menu"), .space) { $0.skip() }
            deskItem(L("移出本组", as: "menu"), "x") { $0.reject() }
            deskItem(L("画框识别", as: "menu"), "r") { $0.drawBox() }
            deskItem(L("搜索物种", as: "menu"), "/") { $0.search() }
        }
        Divider()
        deskItem(L("查看全图 / 放大鸟体", as: "menu"), "f") { $0.toggleView() }
        deskItem(L("按实际像素显示", as: "menu"), "z") { $0.actualSize() }
        deskItem(L("自动调亮 / 还原", as: "menu"), "a") { $0.autoAdjust() }
        Divider()
        deskItem(L("返回出行"), .escape) { $0.back() }
    }

    private func deskItem(_ title: String, _ key: KeyEquivalent, modifiers: EventModifiers = [], _ action: @escaping (DeskMenuActions) -> Void) -> some View {
        Button(title) { if let desk { action(desk) } }
            .keyboardShortcut(desk.map { !$0.typing } == true ? KeyboardShortcut(key, modifiers: modifiers) : nil)
            .disabled(desk == nil)
    }

    private var canUseLibrary: Bool { model.snapshot != nil && model.allowsWorkspaceCommands == true }

    private func run(_ action: @escaping @MainActor (AppModel) async -> Void) {
        guard model.allowsWorkspaceCommands else { return }
        Task { await action(model) }
    }
}
