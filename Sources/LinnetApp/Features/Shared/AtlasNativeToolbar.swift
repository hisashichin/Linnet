import AppKit
import LinnetCore
import SwiftUI

/// The native toolbar owns sizing, trailing alignment and overflow. Each custom
/// control has its own stable item and Auto Layout constraints, never a page-wide HStack.
enum AtlasToolbarSlot: String, CaseIterable {
    case title, search, inspector, pageSort, pageFilter, photoSize
    case profile, viewerTitle, speciesBack, addBack, speciesLeft
    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier("atlas." + rawValue) }
    var width: CGFloat {
        switch self {
        case .title: 100
        case .photoSize: 118
        case .pageSort: AtlasControlMetrics.toolbarSize + Self.afterSearch
        case .pageFilter: AtlasControlMetrics.toolbarSize + Self.betweenButtons
        default: AtlasControlMetrics.toolbarSize
        }
    }
    /// The icon buttons show no plate until hovered, so beside the search field's filled box the first icon read closer
    /// than the icons do to each other: the sort button keeps this much more room on its left (an icon's own margin in
    /// its 38 point button), so the gap from the field to the icon matches the gap from icon to icon.
    static let afterSearch: CGFloat = (AtlasControlMetrics.toolbarSize - 18) / 2
    /// The toolbar sets its items edge to edge: a blue sort button and a filter button under the pointer stood as one plate.
    static let betweenButtons: CGFloat = 6
    var label: String {
        switch self {
        case .title: L("当前页面")
        case .search: L("搜索")
        case .inspector: L("检查器")
        case .photoSize: L("照片大小")
        case .pageSort: L("排序")
        case .pageFilter: L("筛选")
        case .profile: L("切换成员")
        case .viewerTitle: L("当前照片")
        case .speciesBack: L("返回图鉴")
        case .addBack, .speciesLeft: L("返回")
        }
    }
    @MainActor static func items(for model: AppModel) -> [NSToolbarItem.Identifier] {
        // The setup assistant: only the two items that never leave the bar, which draw nothing meanwhile. Without a library too there is
        // nothing to search or to order.
        if model.setup != nil || model.review != nil || model.snapshot == nil { return [Self.title.identifier, .flexibleSpace, Self.profile.identifier] }
        // The photo viewer: back, the day it belongs to and where in it, then only its inspector.
        if model.isViewingPhoto { return [Self.viewerTitle.identifier, .flexibleSpace, Self.inspector.identifier, Self.profile.identifier] }
        // A species page covers the whole panel: its way back takes the page title's place, like the viewer's.
        if model.selection == .species, !model.personalLifeDex.state.path.isEmpty { return [Self.speciesBack.identifier, .flexibleSpace, Self.profile.identifier] }
        var context: [Self] = []
        let page = model.selection ?? .dashboard
        // Nothing on the page yet: nothing to search, order or look at closer either.
        if !model.isPhotoImmersive, !model.isEmpty(page) {
            // Importing belongs to 添加; the wall is always square, so no ratio switch.
            // Sort and filter sit beside the search on the pages that browse (the works wall has only an order).
            if page == .photos { context += [.search, .pageSort] }
            // They act on the list of outings, which the desk covers.
            if page == .outings, !model.outingsModel.showsDesk { context += [.search, .pageSort, .pageFilter] }
            // A species page has nothing to search, sort or filter.
            if page == .species, model.personalLifeDex.state.path.isEmpty { context += [.search, .pageSort, .pageFilter] }
            // The works wall, and the works to identify: the three-way size switch, then the inspector (no zoom buttons, no filters).
            if page == .photos || (page == .inbox && model.inboxTask?.isPhotoTask == true) { context += [.photoSize] }
            if model.supportsInspector { context += [.inspector] }
        }
        // A page of 添加 opened from another covers the whole panel: its way back takes the title's place, as a species' does.
        // 照片 and 出行 opened from a species' page have the way back to it there.
        let first = page == .inbox && model.organizeBackTitle != nil ? Self.addBack : model.speciesBackTitle != nil ? .speciesLeft : .title
        return [first.identifier, .flexibleSpace] + context.map(\.identifier) + [Self.profile.identifier]
    }
    /// The way back in the title's place, as wide as the name in it needs.
    var isBack: Bool { [.viewerTitle, .speciesBack, .addBack, .speciesLeft].contains(self) }
    @MainActor static func hasContext(for model: AppModel) -> Bool { items(for: model).count > 3 }
}

struct AtlasNativeToolbar: NSViewRepresentable {
    @ObservedObject var model: AppModel
    @ObservedObject var browser: LifeDexBrowserModel
    @ObservedObject var presentation: AtlasToolbarPresentation
    /// Not read here (`AtlasToolbarSlot.items` asks the model): its change is what brings the bar up to date.
    var showsDesk = false
    var showsMap = false
    var onChromeHeightChange: ((CGFloat) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    func makeCoordinator() -> Coordinator { Coordinator(model: model, presentation: presentation) }
    func makeNSView(context: Context) -> WindowAnchor {
        let view = WindowAnchor()
        view.attached = { [weak coordinator = context.coordinator] window in coordinator?.attach(to: window) }
        view.geometryChanged = { [weak coordinator = context.coordinator] in coordinator?.reportChromeHeight() }
        return view
    }
    func updateNSView(_ view: WindowAnchor, context: Context) {
        context.coordinator.onChromeHeightChange = onChromeHeightChange
        context.coordinator.update(scheme: scheme)
        // Not to a window that is closing: nothing may hold on to one being taken down (`viewDidMoveToWindow` attaches a new one).
        if let window = view.window, window.isVisible { context.coordinator.attach(to: window) }
    }
    static func dismantleNSView(_ view: WindowAnchor, coordinator: Coordinator) { coordinator.detach() }
    final class WindowAnchor: NSView {
        var attached: ((NSWindow) -> Void)?
        var geometryChanged: (() -> Void)?
        override func layout() { super.layout(); geometryChanged?() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attached?(window) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator: NSObject, NSToolbarDelegate, NSMenuItemValidation {
        let model: AppModel
        let presentation: AtlasToolbarPresentation
        let toolbar = NSToolbar(identifier: "Linnet.Workspace.Native.v1")
        private(set) var cachedItems: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
        private var hosts: [AtlasToolbarSlot: NSHostingView<AnyView>] = [:]
        private weak var window: NSWindow?
        private var frameMemory: WindowFrameMemory?
        private var scheme = ColorScheme.light
        private var language = InterfaceLanguage.current
        private var lastFocusRequest: UUID
        private var auditObserver: NSObjectProtocol?
        private var lastAudit: Data?
        private var auditSequence = 0
        private var reconciling = false
        var onChromeHeightChange: ((CGFloat) -> Void)?
        private var reportedChromeHeight: CGFloat?
        init(model: AppModel, presentation: AtlasToolbarPresentation) {
            self.model = model
            self.presentation = presentation
            lastFocusRequest = model.searchFocusRequest
            super.init()
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            toolbar.allowsExtensionItems = false
            toolbar.centeredItemIdentifiers = []
            toolbar.allowsDisplayModeCustomization = false
        }
        func attach(to window: NSWindow) {
            guard self.window !== window else { return }
            detach()
            self.window = window
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            // The shell owns the content below the native toolbar; no page draws behind it.
            window.styleMask.remove(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = AtlasShellStyle.frameColor(scheme)
            reconcileItems()
            reportChromeHeight()
            frameMemory = WindowFrameMemory(window, held: model.opening.hold(window))
            #if DEBUG
                auditObserver = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) {
                    [weak self] _ in
                    MainActor.assumeIsolated { self?.recordGeometry() }
                }
            #endif
        }
        func detach() {
            if let auditObserver {
                NotificationCenter.default.removeObserver(auditObserver)
                self.auditObserver = nil
            }
            if window?.toolbar === toolbar { window?.toolbar = nil }
            window = nil
            frameMemory = nil
            reportedChromeHeight = nil
        }
        func update(scheme: ColorScheme) {
            let languageChanged = language != model.language, appearanceChanged = self.scheme != scheme || languageChanged
            self.scheme = scheme; language = model.language
            window?.backgroundColor = AtlasShellStyle.frameColor(scheme)
            reportChromeHeight()
            if window != nil { reconcileItems() }
            if appearanceChanged {
                for (slot, host) in hosts {
                    host.rootView = hosted(slot)
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                }
            }
            if lastFocusRequest != model.searchFocusRequest {
                lastFocusRequest = model.searchFocusRequest
                if model.canSearchCurrentPage, let search = cachedItems[AtlasToolbarSlot.search.identifier],
                    !(toolbar.visibleItems ?? []).contains(where: { $0 === search }) {
                    presentation.sheet = .pageSearch
                }
            }
            for (id, item) in cachedItems {
                if let slot = AtlasToolbarSlot.allCases.first(where: { $0.identifier == id }) {
                    if languageChanged { item.label = slot.label; item.paletteLabel = slot.label }
                    item.menuFormRepresentation = overflowMenu(for: slot)
                }
            }
        }
        func reportChromeHeight() {
            guard onChromeHeightChange != nil, let window else { return }
            let height = window.frame.height - window.contentLayoutRect.maxY
            guard height >= AtlasShellStyle.navigationTargetSize else { return }
            let breadth = max(AtlasShellStyle.defaultChromeBreadth, height)
            guard reportedChromeHeight != breadth else { return }
            reportedChromeHeight = breadth
            // Observe AppKit's safe layout; never resize or reposition native titlebar content.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.onChromeHeightChange?(breadth)
            }
        }
        var profileWidth: CGFloat { AtlasControlMetrics.profileWidth }
        private func hosted(_ slot: AtlasToolbarSlot) -> AnyView {
            AnyView(
                AtlasToolbarItemContent(slot: slot, presentation: presentation)
                    // Half the window's edge highlight lower, so the gap above (inside the highlight) and the gap below
                    // (to the content panel) read the same.
                    .offset(y: AtlasShellStyle.windowEdgeHighlight / 2)
                    .openingChrome(model.opening)
                    .environmentObject(model).environmentObject(model.personalLifeDex)
                    .environment(\.colorScheme, scheme).environment(\.atlasInToolbar, true).tint(AtlasStyle.accent)
                    .labelStyle(.iconOnly).buttonStyle(AtlasButtonStyle(kind: .toolbar)).atlasInterfaceTypesetting().id(language))
        }
        private func reconcileItems() {
            guard !reconciling else { return }
            reconciling = true
            defer { reconciling = false }
            let desired = AtlasToolbarSlot.items(for: model)
            for index in toolbar.items.indices.reversed() where !desired.contains(toolbar.items[index].itemIdentifier) {
                let id = toolbar.items[index].itemIdentifier
                toolbar.removeItem(at: index)
                // Removed context items can still have native ownership during this
                // event. Recreate those items on insertion; global items never leave.
                cachedItems[id] = nil
                if let slot = AtlasToolbarSlot.allCases.first(where: { $0.identifier == id }) { hosts[slot] = nil }
            }
            for (index, id) in desired.enumerated() {
                if toolbar.items.indices.contains(index), toolbar.items[index].itemIdentifier == id { continue }
                if let old = toolbar.items.firstIndex(where: { $0.itemIdentifier == id }) { toolbar.removeItem(at: old) }
                toolbar.insertItem(withItemIdentifier: id, at: index)
            }
        }
        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            AtlasToolbarSlot.allCases.map(\.identifier) + [.flexibleSpace]
        }
        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [AtlasToolbarSlot.title.identifier, .flexibleSpace, AtlasToolbarSlot.profile.identifier]
        }
        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem?
        {
            if let item = cachedItems[id] { return item }
            guard let slot = AtlasToolbarSlot.allCases.first(where: { $0.identifier == id }) else { return nil }
            let item = NSToolbarItem(itemIdentifier: id)
            let host = NSHostingView(rootView: hosted(slot))
            // An item is placed by the toolbar alone: with a layer over the window (PageTour) AppKit handed it the title
            // bar's safe area, which pushed its content half the bar's height down.
            host.safeAreaRegions = []
            host.translatesAutoresizingMaskIntoConstraints = false
            host.identifier = NSUserInterfaceItemIdentifier("workspace.native." + slot.rawValue)
            if slot == .search || slot.isBack {
                let (minimum, preferredWidth) = slot == .search ? (AtlasControlMetrics.searchMinimumWidth, AtlasControlMetrics.searchPreferredWidth) : (CGFloat(120), CGFloat(320))
                let preferred = host.widthAnchor.constraint(equalToConstant: preferredWidth)
                preferred.priority = .defaultHigh
                NSLayoutConstraint.activate([
                    host.widthAnchor.constraint(greaterThanOrEqualToConstant: minimum),
                    host.widthAnchor.constraint(lessThanOrEqualToConstant: preferredWidth), preferred,
                ])
            } else {
                host.widthAnchor.constraint(equalToConstant: slot == .profile ? profileWidth : slot.width).isActive = true
            }
            host.heightAnchor.constraint(equalToConstant: AtlasControlMetrics.toolbarSize).isActive = true
            host.setContentCompressionResistancePriority(slot == .search || slot.isBack ? .defaultLow : .required, for: .horizontal)
            item.view = host
            hosts[slot] = host
            item.label = slot.label
            item.paletteLabel = slot.label
            item.isBordered = false
            item.autovalidates = false
            item.visibilityPriority =
                slot == .profile || slot == .title || slot.isBack ? .high : .standard
            item.menuFormRepresentation = overflowMenu(for: slot)
            cachedItems[id] = item
            return item
        }
        private func menu(_ title: String, enabled: @escaping () -> Bool = { true }, state: (() -> NSControl.StateValue)? = nil, action: @escaping () -> Void) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(performOverflow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = OverflowAction(enabled: enabled, state: state, action: action)
            return item
        }
        @objc private func performOverflow(_ sender: NSMenuItem) { (sender.representedObject as? OverflowAction)?.action() }
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            guard let action = menuItem.representedObject as? OverflowAction else { return true }
            if let state = action.state { menuItem.state = state() }
            return action.enabled()
        }
        private func overflowMenu(for slot: AtlasToolbarSlot) -> NSMenuItem? {
            switch slot {
            // Sort and filter open their own menus beside the button; there is nothing to put in the overflow instead.
            case .title, .profile, .viewerTitle, .speciesBack, .addBack, .speciesLeft, .pageSort, .pageFilter: return nil
            case .search: return menu(L("搜索当前页面…")) { [weak self] in self?.presentation.sheet = .pageSearch }
            case .inspector: return menu(L("显示或隐藏检查器")) { [weak self] in guard let self else { return }; self.model.toggleInspector() }
            case .photoSize:
                let parent = NSMenuItem(title: L("照片大小"), action: nil, keyEquivalent: "")
                let choices = NSMenu()
                for (size, title) in PhotoWallSize.titles.enumerated() {
                    choices.addItem(menu(title, state: { PhotoWallSize.current == size ? .on : .off }) { PhotoWallSize.current = size })
                }
                parent.submenu = choices
                return parent
            }
        }
        #if DEBUG
            /// Opt-in, read-only layout evidence. Never requests a layout or changes a window.
            private func recordGeometry() {
                guard let directory = ProcessInfo.processInfo.environment["LINNET_TOOLBAR_AUDIT_PATH"], let window else { return }
                func rect(_ r: CGRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height] }
                let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
                let items: [[String: Any]] = toolbar.items.map { item in
                    var data: [String: Any] = ["id": item.itemIdentifier.rawValue, "visible": visible.contains(item.itemIdentifier)]
                    if let view = item.view {
                        data["frame"] = rect(view.convert(view.bounds, to: nil))
                        data["bounds"] = rect(view.bounds)
                        data["visibleRect"] = rect(view.visibleRect)
                        data["instance"] = String(describing: ObjectIdentifier(view))
                    }
                    return data
                }
                let controls = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { type -> [CGFloat] in
                    guard let button = window.standardWindowButton(type) else { return [] }
                    return rect(button.convert(button.bounds, to: nil))
                }
                let settings = NSApp.windows.filter { $0.isVisible && $0.title == L("设置") && $0.styleMask.contains(.titled) }
                    .map { ["number": $0.windowNumber, "frame": rect($0.frame)] as [String: Any] }
                var titlebarViews: [[String: Any]] = []
                var splitFrames: [[CGFloat]] = []
                if ProcessInfo.processInfo.environment["LINNET_TITLEBAR_DIAGNOSTICS"] == "1", let frameView = window.contentView?.superview {
                    let strip = CGRect(x: 0, y: window.contentLayoutRect.maxY, width: window.frame.width,
                                       height: window.frame.height - window.contentLayoutRect.maxY)
                    func inspect(_ view: NSView, depth: Int) {
                        guard depth < 35, titlebarViews.count < 250 else { return }
                        let bounds = view.convert(view.bounds, to: nil)
                        if view is NSSplitView { splitFrames.append(rect(bounds)) }
                        if bounds.intersects(strip) {
                            var entry: [String: Any] = ["class": NSStringFromClass(type(of: view)), "frame": rect(bounds),
                                "depth": depth, "trackingAreas": view.trackingAreas.count, "hidden": view.isHidden,
                                "draggable": view.mouseDownCanMoveWindow]
                            if let button = view as? NSButton { entry["button"] = true; entry["highlighted"] = button.cell?.isHighlighted ?? false }
                            titlebarViews.append(entry)
                        }
                        view.subviews.forEach { inspect($0, depth: depth + 1) }
                    }
                    inspect(frameView, depth: 0)
                }
                let data: [String: Any] = [
                    "page": model.selection?.rawValue ?? "dashboard", "window": rect(window.frame),
                    "toolbar": String(describing: ObjectIdentifier(toolbar)), "fullScreen": window.styleMask.contains(.fullScreen),
                    "scheme": scheme == .dark ? "dark" : "light", "profile": model.perspectiveName,
                    "inspector": model.showsInspector, "items": items,
                    "windowControls": controls, "settingsWindows": settings,
                    "titlebarViews": titlebarViews,
                    "nativeChromeHeight": window.frame.height - window.contentLayoutRect.maxY,
                    "shellChromeBreadth": reportedChromeHeight ?? AtlasShellStyle.defaultChromeBreadth,
                    "splitFrames": splitFrames,
                ]
                guard let json = try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]), json != lastAudit else {
                    return
                }
                lastAudit = json
                auditSequence += 1
                let file = URL(fileURLWithPath: directory).appendingPathComponent(String(format: "%05d", auditSequence) + ".json")
                try? json.write(to: file, options: .atomic)
            }
        #endif
    }
}

@MainActor private final class OverflowAction: NSObject {
    let enabled: () -> Bool
    let state: (() -> NSControl.StateValue)?
    let action: () -> Void
    init(enabled: @escaping () -> Bool, state: (() -> NSControl.StateValue)? = nil, action: @escaping () -> Void) { self.enabled = enabled; self.state = state; self.action = action }
}
