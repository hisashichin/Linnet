import LinnetCore
import AppKit
import SwiftUI

/// All application controls use the same pinned, vector Lucide assets. System controls keep their native symbols.
struct AtlasIcon: View {
    let symbol: String
    var size: CGFloat = 18
    var accessibilityName: String = ""
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = resolvedImage {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                // Lucide only: an unknown name draws nothing rather than an SF Symbol.
                Color.clear
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }

    private var resolvedImage: NSImage? {
        guard let asset = Self.assets[symbol], let source = NSImage(named: asset) else { return nil }
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        var ink = NSColor.labelColor
        appearance?.performAsCurrentDrawingAppearance { ink = NSColor.labelColor.usingColorSpace(.deviceRGB) ?? .labelColor }
        // Menus extract a native image and discard SwiftUI foreground styles. Resolve
        // their semantic ink explicitly; the PDF is drawn at the requested resolution.
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            source.draw(in: rect)
            ink.withAlphaComponent(0.76).setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = accessibilityName.isEmpty ? nil : accessibilityName
        return image
    }

    private static let assets: [String: String] = [
        "externaldrive": "IconHardDrive", "square.and.arrow.down": "IconDownload",
        "person.crop.circle": "IconUser", "sidebar.right": "IconInspector",
        "line.3.horizontal.decrease.circle": "IconFunnel", "line.3.horizontal.decrease.circle.fill": "IconFunnel",
        "square.grid.2x2": "IconGrid", "list.bullet": "IconList", "magnifyingglass": "IconSearch",
        "xmark": "IconClose", "xmark.circle": "IconClose", "ellipsis.circle": "IconMore",
        "plus.magnifyingglass": "IconZoomIn", "minus.magnifyingglass": "IconZoomOut",
        "arrow.up.left.and.arrow.down.right": "IconMaximize", "arrow.down.right.and.arrow.up.left": "IconMinimize",
        "info.circle": "IconInfo", "heart": "IconHeart", "heart.fill": "IconHeart", "star": "IconStar", "star.fill": "IconStarFill",
        "chevron.left": "IconBack", "chevron.right": "IconForward", "plus": "IconPlus",
        "leaf": "NavBird", "binoculars": "IconBinoculars", "camera": "IconCamera",
        "photo": "IconImage", "photo.on.rectangle": "NavImages", "link": "IconLink",
        "rectangle.expand.vertical": "IconFit", "rectangle.fill": "IconCrop", "globe": "IconGlobe",
        "scope": "IconFocus", "mappin": "IconPin", "mappin.and.ellipse": "IconPin",
        "pencil": "IconPencil", "crop": "IconCrop", "calendar": "IconCalendar", "number": "IconHash",
        "checkmark.circle": "IconCheck", "questionmark.circle": "IconHelp", "exclamationmark.triangle": "IconWarning",
        "photo.badge.exclamationmark": "IconImageOff", "checklist": "IconList",
        "gearshape": "NavSettings", "person.2": "IconUsers", "tablecells": "IconTable",
        "checkmark.shield": "IconShieldCheck", "exclamationmark.shield": "IconShieldAlert",
        "doc.text": "IconDocument", "exclamationmark.arrow.triangle.2.circlepath": "IconRefresh",
        "group.birds": "NavBird", "group.insects": "GroupInsects", "group.mammals": "GroupMammals",
        "group.reptiles": "GroupReptiles", "group.amphibians": "GroupAmphibians", "group.fish": "GroupFish",
        "group.arachnids": "GroupArachnids", "group.plants": "GroupPlants", "group.fungi": "GroupFungi",
        "group.crustaceans": "GroupCrustaceans", "group.molluscs": "GroupMolluscs", "group.unknown": "GroupUnknown",
        "checkmark": "IconCheckmark", "chevron.down": "IconChevronDown", "chevron.up": "IconChevronUp", "minus": "IconMinus",
        "arrow.up": "IconArrowUp", "arrow.down": "IconArrowDown", "arrow.up.arrow.down": "IconSort",
        "arrow.right": "IconArrowRight", "arrow.up.right": "IconArrowUpRight", "arrow.clockwise": "IconRotateCw",
        "arrow.counterclockwise": "IconRotateCcw", "arrow.uturn.backward": "IconUndo", "folder": "IconFolder",
        "folder.badge.plus": "IconFolderPlus", "key": "IconKey",
        "photo.badge.plus": "IconImagePlus", "square.stack": "IconLayers", "wand.and.stars": "IconWand",
        "books.vertical": "IconLibrary", "figure.walk": "IconFootprints", "xmark.circle.fill": "IconCircleX",
        "checkmark.circle.fill": "IconCheck", "stop.fill": "IconStop", "cursorarrow": "IconPointer",
        "photo.size.small": "IconGrid3", "photo.size.medium": "IconGrid2", "photo.size.large": "IconSquare",
        "bird": "NavBird", "house": "NavHouse", "chart.bar": "NavChartColumn", "tray": "NavInbox",
        "externaldrive.badge.exclamationmark": "IconHardDrive", "photo.badge.checkmark": "IconImage",
        "photo.badge.minus": "IconImageMinus", "doc.badge.exclamationmark": "IconFileWarning", "doc.badge.arrow.triangle": "IconFileDiff",
    ]
    /// Every name the app may ask for. Each is a Lucide icon from `Scripts/generate_navigation_icons.py`; there is no
    /// fallback to SF Symbols, so a missing name shows nothing (and the tests list it).
    static var knownSymbols: Set<String> { Set(assets.keys) }
    static func assetName(_ symbol: String) -> String? { assets[symbol] }
}

extension Label where Title == Text, Icon == AtlasIcon {
    init(_ title: String, atlasIcon: String) {
        self.init { Text(title) } icon: { AtlasIcon(symbol: atlasIcon, accessibilityName: title) }
    }
}

struct AtlasButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @Environment(\.atlasTooltipText) private var tooltipText
    init(_ title: String, atlasIcon: String, action: @escaping () -> Void) {
        self.title = title; self.icon = atlasIcon; self.action = action
    }
    var body: some View {
        Button(action: action) { Label(title, atlasIcon: icon) }
            .accessibilityLabel(title).id(title)
            .accessibilityRepresentation { Button(title, action: action).accessibilityHint(tooltipText ?? title) }
            .atlasTooltip(tooltipText ?? title)
    }
}

enum AtlasButtonKind { case toolbar, primary, secondary, tertiary, row, contentRow }
enum AtlasActionSize { case compact, regular }

enum AtlasControlMetrics {
    /// A little larger than the toolbar's 18-point icons, so the account reads at a glance without outweighing them.
    static let avatarSize: CGFloat = 26
    static let profileButtonWidth: CGFloat = 38
    static let profileGroupSpacing: CGFloat = 10
    /// The hairline before the account has the same room on both sides, so it does not cling to the control before it.
    static let profileWidth: CGFloat = profileGroupSpacing + 1 + profileGroupSpacing + profileButtonWidth + profileTrailingInset
    /// AppKit ends the toolbar about 4 points from the window's edge (measured on a 2× capture); the account's plate is held
    /// back by the rest of the content panel's 8-point inset, so the two right edges line up instead of the plate nearly
    /// touching the window's edge.
    static let profileTrailingInset: CGFloat = AtlasShellStyle.panelInset - 4
    static let searchMinimumWidth: CGFloat = 180
    static let searchPreferredWidth: CGFloat = 260
    static let toolbarSize: CGFloat = 38
    /// As tall as the toolbar buttons and the photo size switch beside it.
    static let searchHeight: CGFloat = toolbarSize
    static let toolbarSpacing: CGFloat = 4
    static let cornerRadius: CGFloat = 8
    /// A segmented track (the pages' switch, photo size, filter segments): its plates sit `segmentInset` in, so their
    /// radius is the track's minus that inset and the two curves stay concentric.
    static let segmentRadius: CGFloat = cornerRadius + 1
    static let segmentInset: CGFloat = 3
    static let segmentPlateRadius: CGFloat = segmentRadius - segmentInset
    static let contentRowHorizontalInset: CGFloat = 14
    static let contentRowVerticalInset: CGFloat = 8
    static let contentRowMinimumHeight: CGFloat = 48
}

struct AtlasButtonStyle: ButtonStyle {
    var selected = false
    var rail = false
    var kind: AtlasButtonKind = .secondary
    var actionSize: AtlasActionSize = .compact
    var hoverTint: Color? = nil
    var horizontalInset: CGFloat? = nil
    /// A row inside a floating surface passes the surface's concentric radius.
    var radius: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, horizontalInset ?? (rail || kind == .row ? 0 : kind == .contentRow ? AtlasControlMetrics.contentRowHorizontalInset : actionSize == .regular ? 12 : 10))
            .padding(.vertical, rail || kind == .row || kind == .toolbar ? 0 : kind == .contentRow ? AtlasControlMetrics.contentRowVerticalInset : actionSize == .regular ? 8 : 6)
            .frame(minWidth: rail ? AtlasShellStyle.navigationTargetSize : kind == .toolbar ? AtlasControlMetrics.toolbarSize : 0,
                   minHeight: rail ? AtlasShellStyle.navigationTargetSize : kind == .toolbar ? AtlasControlMetrics.toolbarSize : kind == .contentRow ? AtlasControlMetrics.contentRowMinimumHeight : actionSize == .regular ? 40 : 32)
            .contentShape(.rect)
            .modifier(AtlasInteractionSurface(selected: selected, pressed: configuration.isPressed,
                                               radius: rail ? 10 : radius ?? AtlasControlMetrics.cornerRadius,
                                               kind: rail ? .toolbar : kind, hoverTint: hoverTint))
    }
}

private struct AtlasInteractionSurface: ViewModifier {
    var selected = false
    var pressed = false
    var radius: CGFloat = AtlasControlMetrics.cornerRadius
    var kind: AtlasButtonKind = .toolbar
    var hoverTint: Color? = nil
    @State private var hovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(foreground)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(background)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(selected && contrast == .increased ? Color.primary.opacity(0.5) :
                                    kind == .secondary ? Color.primary.opacity(contrast == .increased ? 0.4 : 0.12) : .clear, lineWidth: 1)
            }
            .brightness(pressed && selected ? (colorScheme == .dark ? 0.08 : -0.05) : 0)
            .opacity(enabled ? 1 : 0.45)
            .atlasToolbarHover { hovered = $0 }  // onHover never fires in the toolbar, where most of these buttons live
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }

    private var foreground: Color {
        if kind == .primary { return .white }
        if selected || kind == .tertiary { return AtlasStyle.Palette.blue }
        return .primary.opacity(kind == .toolbar && !hovered ? 0.72 : 0.92)
    }

    private var background: Color {
        if kind == .primary { return AtlasStyle.Palette.blue.opacity(pressed ? 0.78 : hovered && enabled ? 0.88 : 1) }
        if selected { return AtlasStyle.Palette.selectedFill }
        if let hoverTint, enabled && (hovered || pressed) { return hoverTint.opacity(pressed ? 0.08 : contrast == .increased ? 0.10 : 0.05) }
        return .primary.opacity(pressed && enabled ? AtlasStyle.Fill.press : hovered && enabled ? AtlasStyle.Fill.plate : kind == .secondary ? 0.035 : 0)
    }
}

extension View {
    /// Outset the interaction surface while keeping its padded text on the page's content baseline.
    func atlasContentRows() -> some View {
        padding(.horizontal, -AtlasControlMetrics.contentRowHorizontalInset)
    }

    func atlasMenuLabel() -> some View {
        contentShape(.rect)
    }
    func atlasMenuControl(_ title: String, selected: Bool = false) -> some View {
        menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(AtlasButtonStyle(selected: selected, kind: .toolbar))
            // The custom icon-only menu trigger loses its native AX element on macOS.
            // Keep the original menu and actions as its semantic representation.
            .accessibilityRepresentation {
                self.menuStyle(.borderlessButton).buttonStyle(.borderless)
                    .pickerStyle(.menu).labelStyle(.titleOnly).accessibilityLabel(title)
            }
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .atlasTooltip(title)
    }
    func atlasSelected(_ selected: Bool) -> some View {
        buttonStyle(AtlasButtonStyle(selected: selected, kind: .toolbar)).accessibilityAddTraits(selected ? .isSelected : [])
    }
    func atlasTextAction() -> some View {
        font(AtlasStyle.Typography.body).buttonStyle(AtlasButtonStyle(kind: .tertiary, actionSize: .regular))
    }
    func atlasOperationAction() -> some View {
        font(AtlasStyle.Typography.body).buttonStyle(AtlasButtonStyle(kind: .secondary, actionSize: .regular))
    }
    func atlasWindowToolbar() -> some View {
        toolbarBackground(Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
    }
}

/// A bird's name on a card: one line, so cards side by side stay level line for line. One too long for its card ends in "…"
/// and is said whole under the pointer.
struct CardName: View {
    let name: Text
    let full: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            name.lineLimit(1).fixedSize()
            name.lineLimit(1).help(full)
        }
    }
}

extension ToolbarContent {
    func atlasFlatBackground() -> some ToolbarContent { sharedBackgroundVisibility(.hidden) }
}

struct AtlasSearchField: View {
    var focusOnAppear = false
    @EnvironmentObject private var model: AppModel
    /// Redraw the field when 出行's search or 图鉴's is set from elsewhere (a species page sends its name there, 清除 on the page empties it): neither
    /// belongs to the app model, which is all the field watches.
    @State private var outingsSearch = ""
    @State private var atlasSearch = ""
    @State private var focused = false
    @State private var hovered = false
    @State private var clickRequest = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        // Read here so a change made elsewhere (全部, a species page's link) redraws the field with the new text.
        let _ = (outingsSearch, atlasSearch)
        HStack(spacing: 6) {
            AtlasIcon(symbol: "magnifyingglass", size: 15).foregroundStyle(AtlasStyle.Palette.soft)
            // Says what this page's search finds.
            NativeAtlasSearch(text: Binding(get: { model.pageSearch }, set: { model.pageSearch = $0 }),
                              placeholder: model.selection == .photos || model.selection == .outings ? L("鸟名、地点或日期") : model.selection == .species ? L("搜索鸟名") : L("搜索"),
                              focused: $focused, focusRequest: model.searchFocusRequest, clickRequest: clickRequest, focusOnAppear: focusOnAppear)
            if !model.pageSearch.isEmpty {
                AtlasCloseButton(title: L("清除搜索"), size: 18) { model.pageSearch = ""; model.requestPageSearch() }.atlasTooltip(L("清除搜索")).padding(.trailing, -4)
            }
        }
        .padding(.horizontal, 10)
        .onReceive(model.outingsModel.$search) { outingsSearch = $0 }
        .onReceive(model.personalLifeDex.searches) { atlasSearch = $0 }
        .frame(minWidth: AtlasControlMetrics.searchMinimumWidth, idealWidth: AtlasControlMetrics.searchPreferredWidth,
               maxWidth: AtlasControlMetrics.searchPreferredWidth, minHeight: AtlasControlMetrics.searchHeight, maxHeight: AtlasControlMetrics.searchHeight)
        // The whole box starts typing, not just the line of text in its middle. An AppKit view catches the click:
        // SwiftUI's tap gesture, like its hover, never fires inside the window's toolbar.
        .background(AtlasClickArea { clickRequest = UUID() })
        // Lighter under the pointer, like every control that can be clicked; the text cursor appears only once it is clicked.
        .background(Color.primary.opacity(hovered && !focused ? 0.09 : 0.045), in: RoundedRectangle(cornerRadius: AtlasControlMetrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: AtlasControlMetrics.cornerRadius).strokeBorder(focused ? AtlasStyle.Palette.blue.opacity(0.65) : .clear, lineWidth: 1))
        .atlasToolbarHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

/// Hover for controls in the window's toolbar. SwiftUI's onHover never fires inside an NSToolbarItem's hosting view, so an
/// AppKit tracking area (active whatever window is key) reports the pointer instead; it works in the content area too.
struct AtlasHoverArea: NSViewRepresentable {
    let action: (Bool) -> Void
    func makeNSView(context: Context) -> TrackingView { let view = TrackingView(); view.action = action; return view }
    func updateNSView(_ view: TrackingView, context: Context) { view.action = action }
    final class TrackingView: NSView {
        var action: ((Bool) -> Void)?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { action?(true) }
        override func mouseExited(with event: NSEvent) { action?(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
/// Catches a click on the blank of a control (under its other parts) where SwiftUI's own gestures do not reach, such
/// as the window's toolbar.
struct AtlasClickArea: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> ClickView { let view = ClickView(); view.action = action; return view }
    func updateNSView(_ view: ClickView, context: Context) { view.action = action }
    final class ClickView: NSView {
        var action: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { action?() }
    }
}
/// The one back button: a grey capsule, "‹ where it goes back to" (short: a page, a place, a map level). It sits at the
/// top-left of what it replaced: the toolbar for what covers the whole panel (the viewer, a species page), the pane's own
/// corner for what replaces a pane (the outing's desk), the map's corner for a map level. Over a map it sits on the white
/// floating card, so it reads on any ground. Esc does the same wherever it is.
struct AtlasBackButton: View {
    let title: String
    var floating = false
    /// Cuts a long name short where there is no room for it, on the toolbar.
    var shortens = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                AtlasIcon(symbol: "chevron.left", size: 12)
                Text(title).lineLimit(1).typeset(title)
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(AtlasStyle.Palette.ink)
            .padding(.horizontal, 11).frame(height: 28)
            .background {
                if floating { Capsule().fill(AtlasStyle.Palette.ink.opacity(hovered ? AtlasStyle.Fill.plate : 0)) }
                else { Capsule().fill(AtlasStyle.Palette.ink.opacity(hovered ? AtlasStyle.Fill.hover : AtlasStyle.Fill.rest)) }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain).fixedSize(horizontal: !shortens, vertical: true)
        // Over a map: the white floating card the map's own controls use (a frosted grey looked dull on the map).
        .modifier(OptionalFloatingSurface(enabled: floating))
        .atlasToolbarHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

private struct OptionalFloatingSurface: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.modifier(AtlasFloatingSurface(radius: 14)) } else { content }
    }
}

/// True inside the window's toolbar items, where SwiftUI's hover never fires.
private struct AtlasInToolbarKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var atlasInToolbar: Bool {
        get { self[AtlasInToolbarKey.self] }
        set { self[AtlasInToolbarKey.self] = newValue }
    }
}
/// True inside a floating menu's own small window, which never takes the keyboard: SwiftUI's hover there answers a
/// scroll but not the pointer moving, so rows that scrolled under the pointer lit up and stayed lit, several at once.
private struct AtlasInFloatingMenuKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var atlasInFloatingMenu: Bool {
        get { self[AtlasInFloatingMenuKey.self] }
        set { self[AtlasInFloatingMenuKey.self] = newValue }
    }
}
/// Hover for controls that live in the toolbar, the page and the floating menus. In the toolbar an AppKit tracking area
/// (SwiftUI's hover never fires there); in a floating menu a tracking area that looks again after each scroll (see
/// `atlasInFloatingMenu`); in the page SwiftUI's own hover, which follows a list scrolling under a still pointer. A plain
/// tracking area does not: rows slid away without hearing the pointer leave and stayed lit.
private struct AtlasAdaptiveHover: ViewModifier {
    @Environment(\.atlasInToolbar) private var inToolbar
    @Environment(\.atlasInFloatingMenu) private var inMenu
    let action: (Bool) -> Void
    func body(content: Content) -> some View {
        if inMenu { content.background(AtlasScrollAwareHoverArea(action: action)) }
        else if inToolbar { content.background(AtlasHoverArea(action: action)) } else { content.onHover(perform: action) }
    }
}
/// A tracking area that works in a window that is not key, and after its list scrolls asks where the pointer really is.
struct AtlasScrollAwareHoverArea: NSViewRepresentable {
    let action: (Bool) -> Void
    func makeNSView(context: Context) -> TrackingView { let view = TrackingView(); view.action = action; return view }
    func updateNSView(_ view: TrackingView, context: Context) { view.action = action }
    static func dismantleNSView(_ view: TrackingView, coordinator: ()) { view.stopObserving() }
    final class TrackingView: NSView {
        var action: ((Bool) -> Void)?
        private var inside = false
        private var observer: NSObjectProtocol?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { set(true) }
        override func mouseExited(with event: NSEvent) { set(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.recheck() }
            }
        }
        func stopObserving() { if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil }
        private func recheck() {
            guard let window else { return }
            set(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }
        private func set(_ value: Bool) {
            guard value != inside else { return }
            inside = value; action?(value)
        }
    }
}
extension View {
    func atlasToolbarHover(_ action: @escaping (Bool) -> Void) -> some View { modifier(AtlasAdaptiveHover(action: action)) }
    /// Always the AppKit tracking area, for a still surface whose own children would otherwise steal SwiftUI's hover
    /// (the viewer's stage and its arrows).
    func atlasTrackingHover(_ action: @escaping (Bool) -> Void) -> some View { background(AtlasHoverArea(action: action)) }
}

/// A search field that shows the ordinary pointer until it is clicked; the text cursor belongs to typing, not to hovering.
final class ArrowUntilEditingField: NSTextField {
    /// Clicked into or given the keyboard: AppKit tells its delegate only once a character is typed.
    var onFocus: (() -> Void)?
    /// Left by a click elsewhere.
    var onBlur: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
    override func resetCursorRects() {
        if currentEditor() == nil { addCursorRect(bounds, cursor: .arrow) } else { super.resetCursorRects() }
    }
}

private struct NativeAtlasSearch: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Binding var focused: Bool
    let focusRequest: UUID
    /// A click anywhere in the box: start typing at the end of what is there.
    let clickRequest: UUID
    let focusOnAppear: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = ArrowUntilEditingField(string: text)
        field.font = Self.font; field.placeholderAttributedString = Self.placeholder(placeholder)
        field.isBezeled = false; field.isBordered = false; field.drawsBackground = false
        field.focusRingType = .none; field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(L("搜索当前页面")); field.setAccessibilityIdentifier("workspace.search")
        field.delegate = context.coordinator
        let coordinator = context.coordinator
        field.onFocus = { [weak coordinator] in coordinator?.parent.focused = true }
        field.onBlur = { [weak coordinator] in coordinator?.parent.focused = false }
        coordinator.watchClicks(outside: field)
        if focusOnAppear {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator; coordinator.parent = self
        if field.placeholderAttributedString?.string != placeholder { field.placeholderAttributedString = Self.placeholder(placeholder) }
        // Never write over a word still being composed (Chinese or Japanese input): replacing the text ends the
        // composition, so each keystroke of pinyin or kana broke off what was being typed.
        if !Self.isComposing(field), field.stringValue != text { field.stringValue = text }
        if coordinator.lastClickRequest != clickRequest {
            coordinator.lastClickRequest = clickRequest
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, field.currentEditor() == nil else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
            }
        }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            // Toolbar content lives in a separate hosting view; use its native field editor for Command-F.
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
            }
        }
    }
    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) { coordinator.stopWatchingClicks() }
    static func isComposing(_ field: NSTextField) -> Bool { (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false }
    /// The system font with Simplified Chinese glyphs first. Left to itself the system falls back character by character:
    /// with Japanese among the Mac's languages 搜、索、名 came from a Japanese font and 鸟 (which Japanese does not write)
    /// from a Chinese one, a size apart, and the editor, once clicked, fell back differently again.
    static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let chinese = NSFontDescriptor(fontAttributes: [.name: "PingFangSC-Regular"])
        return NSFont(descriptor: base.fontDescriptor.addingAttributes([.cascadeList: [chinese]]), size: base.pointSize) ?? base
    }()
    static func placeholder(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeAtlasSearch
        var lastFocusRequest: UUID
        var lastClickRequest: UUID
        init(_ parent: NativeAtlasSearch) { self.parent = parent; self.lastFocusRequest = parent.focusRequest; self.lastClickRequest = parent.clickRequest }
        func controlTextDidChange(_ notification: Notification) {
            // Search once a word is committed, not on every pinyin or kana keystroke still being composed.
            guard let field = notification.object as? NSTextField, !NativeAtlasSearch.isComposing(field) else { return }
            parent.text = field.stringValue
        }
        /// Watches clicks for as long as the field exists; a click counts only while the field has the keyboard.
        private var clickMonitor: Any?
        func controlTextDidBeginEditing(_ notification: Notification) {
            parent.focused = true
            (notification.object as? NSView).map { $0.window?.invalidateCursorRects(for: $0) }
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            parent.focused = false
            (notification.object as? NSView).map { $0.window?.invalidateCursorRects(for: $0) }
        }
        /// A click on the page (a photo, a list, the blank) leaves the field, as it does in Finder or Mail: most of the
        /// page cannot take the keyboard itself, so the cursor kept blinking in the search box. The box around the text
        /// (the magnifier, the padding, the clear button) still counts as the field.
        func watchClicks(outside field: NSTextField) {
            stopWatchingClicks()
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak field] event in
                guard let field, let window = field.window, event.window === window, let editor = field.currentEditor() else { return event }
                let point = field.convert(event.locationInWindow, from: nil)
                if !field.bounds.insetBy(dx: -40, dy: -10).contains(point) {
                    // After the click is handled, so whatever was clicked can take the keyboard first.
                    // The outline goes too: leaving without having typed may not tell the delegate.
                    DispatchQueue.main.async { if window.firstResponder === editor { window.makeFirstResponder(nil); (field as? ArrowUntilEditingField)?.onBlur?() } }
                }
                return event
            }
        }
        func stopWatchingClicks() { if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }; clickMonitor = nil }
        deinit { stopWatchingClicks() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            if parent.text.isEmpty { control.window?.makeFirstResponder(nil) }
            else { parent.text = ""; control.stringValue = "" }
            return true
        }
    }
}

/// Up and down in a side list (出行's outings, 整理's column), as in Finder's or Mail's: the row above or below the open
/// one opens. The list takes the keys once one of its rows is clicked (never on its own, so typing in the search field
/// is not interrupted); at its ends the open row stays. With none of its rows open, the first one opens.
enum AtlasListKeys {
    static func step<Item: Equatable>(_ items: [Item], from current: Item?, by offset: Int) -> Item? {
        guard !items.isEmpty else { return nil }
        guard let current, let index = items.firstIndex(of: current) else { return items.first }
        return items[min(max(index + offset, 0), items.count - 1)]
    }
}
extension View {
    /// The list's keys: ↑ and ↓ move to the row above or below and bring it into view; the focus ring is not drawn.
    func atlasListKeys(focused: FocusState<Bool>.Binding, move: @escaping (Int) -> Bool) -> some View {
        focusable().focused(focused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.subtracting([.numericPad, .function, .capsLock]).isEmpty else { return .ignored }
                return move(press.key == .upArrow ? -1 : 1) ? .handled : .ignored
            }
    }
}

/// Where a side list's rows sit in its visible area, written as they move (a class, so writing redraws nothing), so ↑ ↓
/// can bring a row into view below the month title pinned at the list's top: `scrollTo` alone counts a row under that
/// title as already in view.
final class AtlasListPlaces {
    var frames: [AnyHashable: CGRect] = [:]
    var height: CGFloat = 0
    /// Moves only as far as needed: a row under the pinned title (`top`) comes to just below it, one past the foot to the foot.
    func reveal(_ id: some Hashable, with proxy: ScrollViewProxy, top: CGFloat = 48) {
        guard let frame = frames[AnyHashable(id)], height > frame.height else { proxy.scrollTo(id); return }
        if frame.minY < top { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: min(1, top / (height - frame.height)))) }
        else if frame.maxY > height { proxy.scrollTo(id, anchor: .bottom) }
    }
}
extension View {
    /// A row's place for `AtlasListPlaces`, in the list's own coordinate space.
    func atlasListPlace(_ id: some Hashable, in places: AtlasListPlaces, space: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { places.frames[AnyHashable(id)] = $0 }
            .onDisappear { places.frames[AnyHashable(id)] = nil }
    }
    /// The list's visible height and the coordinate space its rows are placed in.
    func atlasListPlaces(_ places: AtlasListPlaces, space: String) -> some View {
        coordinateSpace(name: space).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { places.height = $0 }
    }
}

/// A sheet that does not hold up quitting. AppKit refuses to quit while a modal window keeps the default
/// `preventsApplicationTerminationWhenModal`, so 退出 did nothing with 设置 open; a settings panel, like a Settings
/// window anywhere on the Mac, closes with the app. (Sheets with unsaved work elsewhere keep the default.)
struct AtlasLetsAppQuit: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.window?.preventsApplicationTerminationWhenModal = false }
}

extension View {
    func atlasLetsAppQuit() -> some View { background(AtlasLetsAppQuit().frame(width: 0, height: 0).accessibilityHidden(true)) }
}
