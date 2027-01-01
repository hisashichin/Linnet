import LinnetCore
import AppKit
import SwiftUI

/// Trigger and panel share one hover lifetime. No global pointer monitor is used.
@MainActor final class AtlasHoverMenuState: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var takesKeyboardFocus = false
    private var triggerInside = false
    private var panelInside = false
    private var pinned = false
    private var pending: Task<Void, Never>?
    let openDelay: Duration
    let closeDelay: Duration
    init(openDelay: Duration = .milliseconds(300), closeDelay: Duration = .milliseconds(450)) {
        self.openDelay = openDelay; self.closeDelay = closeDelay
    }
    func triggerHover(_ inside: Bool) {
        triggerInside = inside; pending?.cancel()
        if inside && !isPresented {
            pending = Task { @MainActor in
                try? await Task.sleep(for: openDelay)
                guard !Task.isCancelled, triggerInside else { return }
                takesKeyboardFocus = false; pinned = false; isPresented = true
            }
        } else if !inside { closeIfOutside() }
    }
    func panelHover(_ inside: Bool) {
        panelInside = inside; pending?.cancel()
        if !inside { closeIfOutside() }
    }
    func activate(pinOnClick: Bool = true) {
        if isPresented && takesKeyboardFocus { dismiss() }
        else { openForKeyboard(); pinned = pinOnClick }
    }
    func openForKeyboard() {
        pending?.cancel(); takesKeyboardFocus = true; pinned = true; isPresented = true
    }
    func dismiss() {
        pending?.cancel(); pending = nil; pinned = false; panelInside = false
        isPresented = false; takesKeyboardFocus = false
    }
    private func closeIfOutside() {
        guard isPresented, !pinned, !triggerInside, !panelInside else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(for: closeDelay)
            guard !Task.isCancelled, !triggerInside, !panelInside, !pinned else { return }
            dismiss()
        }
    }
}


struct AtlasHoverMenuTrigger<Label: View, MenuContent: View>: View {
    let title: String
    let hint: String
    let identifier: String
    let panelWidth: CGFloat
    var buttonWidth: CGFloat = AtlasControlMetrics.toolbarSize
    var horizontalInset: CGFloat? = nil
    var available = true
    var resetID = ""
    var pinOnClick = true
    /// Off for menus that should open only when clicked (the account switcher), never just because the pointer passed.
    var opensOnHover = true
    @ViewBuilder let label: () -> Label
    @ViewBuilder let menuContent: (@escaping () -> Void) -> MenuContent
    @Environment(\.isEnabled) private var environmentEnabled
    @StateObject private var menu = AtlasHoverMenuState()
    private var enabled: Bool { available && environmentEnabled }

    var body: some View {
        Button { menu.activate(pinOnClick: pinOnClick) } label: {
            label().frame(height: AtlasControlMetrics.toolbarSize)
        }
        .labelStyle(.iconOnly).buttonStyle(AtlasButtonStyle(kind: .toolbar, horizontalInset: horizontalInset))
        .frame(width: buttonWidth, height: AtlasControlMetrics.toolbarSize)
        .disabled(!available)
        .onHover { if enabled && opensOnHover { menu.triggerHover($0) } }
        .onKeyPress(.downArrow) { guard enabled else { return .ignored }; menu.openForKeyboard(); return .handled }
        .atlasFloatingMenu(isPresented: Binding(get: { menu.isPresented }, set: { if !$0 { menu.dismiss() } }), width: panelWidth,
                           takesKeyboardFocus: menu.takesKeyboardFocus, onHover: menu.panelHover) {
            menuContent(menu.dismiss)
        }
        .onChange(of: resetID) { _, _ in menu.dismiss() }
        .onChange(of: enabled) { _, enabled in if !enabled { menu.dismiss() } }
        .onDisappear { menu.dismiss() }
        .accessibilityLabel(title).accessibilityHint(hint)
        .accessibilityValue(menu.isPresented ? L("已展开") : L("已收起"))
        .accessibilityIdentifier(identifier)
    }
}

@MainActor enum AtlasChoiceMenuMetrics {
    static let fontSize: CGFloat = 13
    static let rowHeight = AtlasPopoverStyle.avatarRowHeight
    static let contentInset: CGFloat = AtlasPopoverStyle.inset
    static let rowInset: CGFloat = 8
    static let rowSpacing: CGFloat = 2
    static let columnSpacing: CGFloat = 8
    static let checkmarkWidth: CGFloat = 14
    static let avatarSize: CGFloat = 28
    static let compactRowInset: CGFloat = 6
    static let compactColumnSpacing: CGFloat = 5
    static let compactCheckmarkWidth: CGFloat = 12
    static let minimumProfileWidth: CGFloat = 180
    static let maximumProfileWidth: CGFloat = 320

    static var profileChromeWidth: CGFloat {
        contentInset * 2 + rowInset * 2 + checkmarkWidth + avatarSize + columnSpacing * 2
    }
    static func textWidth(_ name: String) -> CGFloat {
        (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)]).width
    }
    static func profileWidth(names: [String]) -> CGFloat {
        // Match SwiftUI's system font; measure glyphs rather than character counts.
        let longest = names.map(textWidth).max() ?? 0
        return min(maximumProfileWidth, max(minimumProfileWidth, ceil(longest + profileChromeWidth)))
    }
    static func nameIsTruncated(_ name: String, panelWidth: CGFloat) -> Bool {
        textWidth(name) > panelWidth - profileChromeWidth
    }
    static func profileHeight(memberCount: Int) -> CGFloat {
        let rows = CGFloat(max(memberCount, 1))
        return min(400, contentInset * 2 + rows * rowHeight + max(0, rows - 1) * rowSpacing)
    }
}

/// The one row of every menu: a checkmark column marks the current choice, then an optional leading mark (avatar,
/// icon), the title in body type, and optional trailing detail (a count, the sort direction). The pointer's plate is
/// concentric with the menu (`AtlasPopoverStyle.rowRadius`). No tinted background for the current choice: the check says it.
struct AtlasMenuRow<Leading: View, Trailing: View>: View {
    let title: String
    var selected = false
    var keyboardFocused = false
    var height: CGFloat = AtlasPopoverStyle.rowHeight
    /// Extra lead for a child row (a province under its country, a family under its order).
    var indent: CGFloat = 0
    var secondary = false
    var fullNameHint = false
    var compact = false
    let action: () -> Void
    let leading: Leading
    let trailing: Trailing
    init(title: String, selected: Bool = false, keyboardFocused: Bool = false, height: CGFloat = AtlasPopoverStyle.rowHeight,
         indent: CGFloat = 0, secondary: Bool = false, fullNameHint: Bool = false, compact: Bool = false, action: @escaping () -> Void,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.selected = selected; self.keyboardFocused = keyboardFocused; self.height = height
        self.indent = indent; self.secondary = secondary; self.fullNameHint = fullNameHint; self.compact = compact
        self.action = action; self.leading = leading(); self.trailing = trailing()
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? AtlasChoiceMenuMetrics.compactColumnSpacing : AtlasChoiceMenuMetrics.columnSpacing) {
                AtlasIcon(symbol: "checkmark", size: 12)
                    .frame(width: compact ? AtlasChoiceMenuMetrics.compactCheckmarkWidth : AtlasChoiceMenuMetrics.checkmarkWidth).opacity(selected ? 1 : 0)
                leading
                Text(title).font(.system(size: AtlasChoiceMenuMetrics.fontSize)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(secondary ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.leading, (compact ? AtlasChoiceMenuMetrics.compactRowInset : AtlasChoiceMenuMetrics.rowInset) + indent)
            .padding(.trailing, compact ? AtlasChoiceMenuMetrics.compactRowInset : AtlasChoiceMenuMetrics.rowInset)
            .frame(height: height).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius))
        .overlay(RoundedRectangle(cornerRadius: AtlasPopoverStyle.rowRadius, style: .continuous)
            .strokeBorder(keyboardFocused ? AtlasStyle.Palette.blue.opacity(0.6) : .clear, lineWidth: 1))
        .atlasTooltip(fullNameHint ? title : "")
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
extension AtlasMenuRow where Leading == EmptyView {
    init(title: String, selected: Bool = false, indent: CGFloat = 0, secondary: Bool = false, action: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, selected: selected, indent: indent, secondary: secondary, action: action, leading: { EmptyView() }, trailing: trailing)
    }
}
extension AtlasMenuRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, selected: selected, action: action, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// A choice with a leading mark: the member switcher (avatar, a taller row) and the browse-mode menu (icon, compact).
struct AtlasChoiceMenuRow<Leading: View>: View {
    let title: String
    let selected: Bool
    let keyboardFocused: Bool
    var fullNameHint = false
    var compact = false
    let action: () -> Void
    @ViewBuilder let leading: () -> Leading
    var body: some View {
        AtlasMenuRow(title: title, selected: selected, keyboardFocused: keyboardFocused,
                     height: compact ? AtlasPopoverStyle.rowHeight : AtlasPopoverStyle.avatarRowHeight,
                     fullNameHint: fullNameHint, compact: compact, action: action, leading: leading, trailing: { EmptyView() })
    }
}

private enum AtlasFloatingMaximumHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 600 }
private struct AtlasFloatingRoomBelowKey: EnvironmentKey { static let defaultValue: CGFloat = 600 }
extension EnvironmentValues {
    /// Under its button, for a panel that grows while it is used: past that it would go over to the other side, from under the pointer.
    var atlasFloatingRoomBelow: CGFloat {
        get { self[AtlasFloatingRoomBelowKey.self] } set { self[AtlasFloatingRoomBelowKey.self] = newValue }
    }
    var atlasFloatingMaximumHeight: CGFloat {
        get { self[AtlasFloatingMaximumHeightKey.self] }
        set { self[AtlasFloatingMaximumHeightKey.self] = newValue }
    }
}

/// Where a floating panel opens: under (or over) its trigger, or beside it, to the right, for the left rail's buttons.
enum AtlasFloatingEdge { case vertical, trailing }

enum AtlasFloatingMenuLayout {
    static func frame(anchor: CGRect, size: CGSize, visibleFrame: CGRect, edge: AtlasFloatingEdge = .vertical) -> CGRect {
        let safe = visibleFrame.insetBy(dx: 8, dy: 8)
        let inset = AtlasPopoverStyle.shadowInset
        let width = min(max(1, size.width - inset * 2), safe.width)
        let height = min(max(1, size.height - inset * 2), safe.height)
        if edge == .trailing {
            // Beside the trigger, bottoms level, so a panel from the rail's foot grows upwards along the rail.
            let x = min(max(anchor.maxX + 8, safe.minX), safe.maxX - width)
            let y = min(max(anchor.minY, safe.minY), safe.maxY - height)
            return CGRect(x: x - inset, y: y - inset, width: width + inset * 2, height: height + inset * 2)
        }
        // Centred under its trigger; only when that would cross the window's edge does it line up with the trigger's edge
        // on that side (the toolbar's avatar, the last pill of a row), so it never hangs past the trigger into the edge.
        let centred = anchor.midX - width / 2
        let preferred = centred + width > safe.maxX ? anchor.maxX - width : centred < safe.minX ? anchor.minX : centred
        let x = min(max(preferred, safe.minX), safe.maxX - width)
        var y = anchor.minY - 6 - height
        if y < safe.minY { y = anchor.maxY + 6 }
        y = min(max(y, safe.minY), safe.maxY - height)
        // Clamp the visible surface. Clamping transparent shadow padding shifted
        // right-edge menus left even when their visible content still fitted.
        return CGRect(x: x - inset, y: y - inset, width: width + inset * 2, height: height + inset * 2)
    }
}

extension View {
    /// Every menu and floating panel in the app goes through here (no system popovers). Its button toggles `isPresented`;
    /// a click on the button while the panel is open closes it, however soon it comes. `width: nil` sizes the panel to
    /// its content; `onPhoto` is for a panel opened from a control that lies on a photo.
    func atlasFloatingMenu<MenuContent: View>(isPresented: Binding<Bool>, width: CGFloat? = 300,
                                              edge: AtlasFloatingEdge = .vertical, onPhoto: Bool = false,
                                              takesKeyboardFocus: Bool = true,
                                              onHover: ((Bool) -> Void)? = nil,
                                              @ViewBuilder content: () -> MenuContent) -> some View {
        modifier(AtlasFloatingMenuModifier(isPresented: isPresented, width: width, edge: edge, onPhoto: onPhoto, takesKeyboardFocus: takesKeyboardFocus, onHover: onHover, menu: content()))
    }
}

private struct AtlasFloatingMenuModifier<MenuContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let width: CGFloat?
    let edge: AtlasFloatingEdge
    let onPhoto: Bool
    let takesKeyboardFocus: Bool
    let onHover: ((Bool) -> Void)?
    let menu: MenuContent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            AtlasFloatingMenuAnchor(isPresented: $isPresented, width: width, edge: edge, onPhoto: onPhoto, menu: AnyView(menu),
                                    scheme: scheme, contrast: contrast, takesKeyboardFocus: takesKeyboardFocus, onHover: onHover)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onDisappear { isPresented = false }
    }
}

private struct AtlasFloatingMenuAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let width: CGFloat?
    let edge: AtlasFloatingEdge
    let onPhoto: Bool
    let menu: AnyView
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let takesKeyboardFocus: Bool
    let onHover: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) {
        context.coordinator.onDismiss = { isPresented = false }
        let coordinator = context.coordinator
        let show = { [weak view] in
            guard let view else { return }
            coordinator.present(from: view, menu: menu, width: width, edge: edge, onPhoto: onPhoto, scheme: scheme,
                                contrast: contrast, takesKeyboardFocus: takesKeyboardFocus, onHover: onHover)
        }
        // A button that changes what it is drawn with is made anew, and this with it: in no window yet, the panel it had open stayed away, while
        // the button went on as though it were there and took two clicks to bring it back.
        view.arrived = isPresented && view.window == nil ? show : nil
        if isPresented { show() } else { coordinator.dismiss(notify: false) }
    }
    static func dismantleNSView(_ view: AnchorView, coordinator: Coordinator) { coordinator.dismiss(notify: false) }

    final class AnchorView: NSView {
        /// Once, when it is in a window.
        var arrived: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let arrived else { return }
            self.arrived = nil
            // After the one before it has been taken down.
            DispatchQueue.main.async { arrived() }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator {
        var onDismiss: (() -> Void)?
        private weak var anchorView: NSView?
        private weak var previousResponder: NSResponder?
        private var panel: MenuPanel?
        private var hosting: NSHostingView<AnyView>?
        private var monitor: Any?
        private var observers: [NSObjectProtocol] = []

        private var edge = AtlasFloatingEdge.vertical
        /// Opened by the pointer resting on its trigger: a click there keeps it open instead of closing it.
        private var clickKeepsOpen = false
        func present(from anchor: NSView, menu: AnyView, width: CGFloat?, edge: AtlasFloatingEdge, onPhoto: Bool, scheme: ColorScheme,
                     contrast: ColorSchemeContrast, takesKeyboardFocus: Bool, onHover: ((Bool) -> Void)?) {
            guard let window = anchor.window, let screen = window.screen else { return }
            let document = window.styleMask.contains(.titled) ? window : window.parent ?? NSApp.mainWindow ?? window
            let available = document.frame.intersection(screen.visibleFrame)
            guard !available.isNull, available.width > 80, available.height > 80 else { return }
            let isNew = panel == nil
            if isNew {
                let popup = MenuPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
                popup.backgroundColor = .clear; popup.isOpaque = false; popup.hasShadow = false
                popup.hidesOnDeactivate = true; popup.isExcludedFromWindowsMenu = true
                popup.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
                popup.animationBehavior = .none
                popup.becomesKeyOnlyIfNeeded = true
                panel = popup
                hosting = NSHostingView(rootView: AnyView(EmptyView()))
                popup.contentView = hosting
                anchorView = anchor; previousResponder = window.firstResponder
            }
            guard let panel, let hosting else { return }
            self.edge = edge; clickKeepsOpen = onHover != nil && !takesKeyboardFocus
            let inset = AtlasPopoverStyle.shadowInset
            let anchorRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let maximumHeight = max(100, max(anchorRect.minY - available.minY, available.maxY - anchorRect.maxY) - 14)
            let panelID = ObjectIdentifier(panel)
            hosting.rootView = AnyView(menu
                .frame(width: width.map { min($0, available.width - 16) })
                .environment(\.atlasFloatingMaximumHeight, maximumHeight)
                .environment(\.atlasFloatingRoomBelow, max(0, anchorRect.minY - available.minY - 14))
                .environment(\.atlasInFloatingMenu, true)
                .atlasInterfaceTypesetting()
                .fixedSize(horizontal: width == nil, vertical: true)
                .modifier(AtlasFloatingPanelSurface(onPhoto: onPhoto, contrast: contrast))
                .onHover { onHover?($0) }
                .padding(inset)
                .environment(\.colorScheme, scheme)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                    Task { @MainActor [weak self] in self?.resizeToContent(size, panelID: panelID) }
                })
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            panel.setFrame(AtlasFloatingMenuLayout.frame(anchor: rect, size: hosting.fittingSize, visibleFrame: available, edge: edge), display: true)
            if isNew {
                observeDismissal(window)
                window.addChildWindow(panel, ordered: .above)
                if takesKeyboardFocus { panel.makeKeyAndOrderFront(nil) }
                else { panel.orderFront(nil) }
            }
            if takesKeyboardFocus && !panel.isKeyWindow { panel.makeKey() }
        }

        private func resizeToContent(_ size: CGSize, panelID: ObjectIdentifier) {
            guard size.width > 0, size.height > 0, let panel, ObjectIdentifier(panel) == panelID, let anchor = anchorView, let window = anchor.window, let screen = window.screen else { return }
            let document = window.styleMask.contains(.titled) ? window : window.parent ?? NSApp.mainWindow ?? window
            let available = document.frame.intersection(screen.visibleFrame)
            let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let frame = AtlasFloatingMenuLayout.frame(anchor: rect, size: size, visibleFrame: available, edge: edge)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        }

        func dismiss(notify: Bool = true) {
            guard let popup = panel else { return }
            panel = nil
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
            let restoreFocus = popup.isKeyWindow && NSApp.isActive
            let parent = popup.parent
            parent?.removeChildWindow(popup); popup.orderOut(nil)
            hosting = nil; anchorView = nil
            if restoreFocus, let parent, parent.isVisible {
                parent.makeKey()
                if let previousResponder { parent.makeFirstResponder(previousResponder) }
            }
            previousResponder = nil
            if notify { onDismiss?() }
        }

        private func belongsToPanel(_ window: NSWindow?) -> Bool {
            var candidate = window
            while let current = candidate {
                if current === panel { return true }
                candidate = current.parent
            }
            return false
        }

        /// Where the event says it happened, not where the pointer is by now: a quick second click may come late.
        private func isOnTrigger(_ event: NSEvent) -> Bool {
            guard let anchor = anchorView, let source = anchor.window else { return false }
            let place = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
            return source.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(place)
        }

        private func observeDismissal(_ window: NSWindow) {
            // Local events preserve outside clicks; no global mouse tracking is needed.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self, let panel = self.panel else { return false }
                    if event.type == .keyDown {
                        if event.keyCode == 53 { self.dismiss(); return true }
                    } else if !self.belongsToPanel(event.window) {
                        let onTrigger = self.isOnTrigger(event)
                        if onTrigger, self.clickKeepsOpen { return false }
                        self.dismiss()
                        // The click that closes the panel on its own button ends here. Passed on, it made the window key, the
                        // panel closed itself for that, and the button, finding it closed, opened it again.
                        return onTrigger && event.type == .leftMouseDown
                    } else if let content = panel.contentView,
                              !content.bounds.insetBy(dx: AtlasPopoverStyle.shadowInset, dy: AtlasPopoverStyle.shadowInset).contains(event.locationInWindow) {
                        self.dismiss()
                    }
                    return false
                }
                return consumed ? nil : event
            }
            let center = NotificationCenter.default
            for name in [NSWindow.willMoveNotification, NSWindow.didResizeNotification,
                         NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.dismiss() }
                })
            }
            observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.belongsToPanel(NSApp.keyWindow) else { return }
                    self.dismiss()
                }
            })
            observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        }
    }

    private final class MenuPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
}
