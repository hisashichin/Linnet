import SwiftUI
import NatureAtlasCore

enum AtlasShellStyle {
    static let navigationTargetSize: CGFloat = 44
    static let defaultChromeBreadth = navigationTargetSize + AtlasStyle.Spacing.xxs * 2
    static let panelInset: CGFloat = 8
    /// The light line macOS draws just inside a dark window's edge. Centred on the window's outer edge, the rail's plates
    /// and the toolbar's controls looked a point closer to the window's edge than to the content panel (3 against 4 in the
    /// rail, 6 against 7 in the toolbar); they move half of it inward so the gaps that can be seen are equal.
    static let windowEdgeHighlight: CGFloat = 1
    static let panelRadius: CGFloat = 14
    static let inspectorMinimumWidth: CGFloat = 300
    static let inspectorIdealWidth: CGFloat = 320
    static let inspectorMaximumWidth: CGFloat = 400
    static func frameColor(_ scheme: ColorScheme) -> NSColor { NSColor(white: scheme == .dark ? 0.155 : 0.945, alpha: 1) }
    static func contentColor(_ scheme: ColorScheme) -> NSColor { NSColor(white: scheme == .dark ? 0.105 : 0.995, alpha: 1) }
}

private struct AtlasChromeBreadthKey: EnvironmentKey { static let defaultValue = AtlasShellStyle.defaultChromeBreadth }
extension EnvironmentValues {
    var atlasChromeBreadth: CGFloat {
        get { self[AtlasChromeBreadthKey.self] }
        set { self[AtlasChromeBreadthKey.self] = newValue }
    }
}

/// The native titlebar uses the same opaque frame color. Only content changes inside this shell.
struct AtlasAppShell<Content: View>: View {
    var chromeBreadth = AtlasShellStyle.defaultChromeBreadth
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 0) {
            NavigationRail()
            AtlasContentSurface { content }
                .padding([.bottom, .trailing], AtlasShellStyle.panelInset)
        }
        .environment(\.atlasChromeBreadth, chromeBreadth)
        .background(Color(nsColor: AtlasShellStyle.frameColor(scheme)))
        .accessibilityElement(children: .contain).accessibilityIdentifier("workspace.shell")
    }
}

struct AtlasContentSurface<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AtlasShellStyle.panelRadius, style: .continuous)
        content.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .atlasContainedScrollEdges()
            .background(Color(nsColor: AtlasShellStyle.contentColor(scheme)))
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.32 : scheme == .dark ? 0.16 : 0.09), lineWidth: contrast == .increased ? 1 : 0.5).allowsHitTesting(false) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("workspace.contentSurface")
    }
}

/// A split pane's width limits, given without measuring the pane. Each pane of a split view is its own hosting view,
/// which asks its content for a minimum size on every layout; through `frame(minWidth:…)` that laid the whole page out
/// a second time at the minimum width on every frame of a window resize (the outing page twice over). The pane takes
/// the height it is given.
struct AtlasPaneFrame: Layout {
    var minWidth: CGFloat = 0
    var idealWidth: CGFloat? = nil
    var maxWidth: CGFloat = .infinity
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: min(max(proposal.width ?? idealWidth ?? minWidth, minWidth), maxWidth), height: proposal.height ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

extension View {
    func atlasPane(minWidth: CGFloat = 0, idealWidth: CGFloat? = nil, maxWidth: CGFloat = .infinity) -> some View {
        AtlasPaneFrame(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth) { self }
    }
    /// The inspector's pane: opens at `opening` (the split view opened it at its widest) and keeps that width while the
    /// window changes size, the photos giving and taking the room, until they are at their smallest. Held from the first
    /// layout, a pane keeps the width it has then: right for the inspector, which is given its width here, but the outing
    /// list held this way opened at its narrowest, so the lists are left as they were.
    func atlasSplitSide(opening: CGFloat? = nil) -> some View { background(AtlasSplitSide(opening: opening)) }
}

private struct AtlasSplitSide: NSViewRepresentable {
    let opening: CGFloat?
    func makeNSView(context: Context) -> Anchor { Anchor(opening: opening) }
    func updateNSView(_ view: Anchor, context: Context) {}
    final class Anchor: NSView {
        let opening: CGFloat?
        private weak var held: NSSplitView?
        init(opening: CGFloat?) { self.opening = opening; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Once the split view has placed its panes.
            DispatchQueue.main.async { [weak self] in self?.hold() }
        }
        private func hold() {
            guard held == nil, let split = sequence(first: superview, next: { $0?.superview }).lazy.compactMap({ $0 as? NSSplitView }).first,
                  let index = split.arrangedSubviews.firstIndex(where: { isDescendant(of: $0) }) else { return }
            held = split
            // SwiftUI's split view is run by a split view controller; its items, not the view, take the priorities.
            guard let items = (split.delegate as? NSSplitViewController)?.splitViewItems, items.count == split.arrangedSubviews.count else { return }
            for (other, item) in items.enumerated() { item.holdingPriority = other == index ? .init(260) : .init(250) }
            guard let opening, split.arrangedSubviews.count == 2 else { return }
            // The divider sits before a trailing pane and after a leading one.
            let position = index == 1 ? split.bounds.width - opening - split.dividerThickness : opening
            split.setPosition(position, ofDividerAt: 0)
        }
    }
}

/// A native split inside the panel keeps Inspector out of the window's automatic titlebar underlap.
struct AtlasInspectorSplit<Content: View, Inspector: View>: View {
    let isPresented: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var inspector: Inspector
    var body: some View {
        HSplitView {
            content.atlasPane(minWidth: 360)
            if isPresented {
                inspector.atlasPane(minWidth: AtlasShellStyle.inspectorMinimumWidth, idealWidth: AtlasShellStyle.inspectorIdealWidth,
                                    maxWidth: AtlasShellStyle.inspectorMaximumWidth)
                    .atlasSplitSide(opening: AtlasShellStyle.inspectorIdealWidth)
            }
        }
    }
}

extension View {
    func atlasContainedScrollEdges() -> some View { scrollEdgeEffectHidden(true) }
}

enum AtlasStyle {
    static let accent = Color(nsColor: .systemBlue)
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let small: CGFloat = 12
        static let medium: CGFloat = 16
        static let section: CGFloat = 24
        static let large: CGFloat = 32
        static let extraLarge: CGFloat = 40
    }
    enum Surface {
        static let content = Color(nsColor: .windowBackgroundColor)
        static let secondary = Color(nsColor: .controlBackgroundColor)
        static let separator = Color(nsColor: .separatorColor)
    }
    enum Typography {
        static let page = Font.title2.weight(.semibold)
        static let section = Font.title3.weight(.semibold)
        static let label = Font.headline
        static let body = Font.body
        static let supporting = Font.callout
        static let caption = Font.caption
        static let metric = Font.title.weight(.medium)
    }
    static let pageInset = Spacing.section
    static let mediaInset = Spacing.medium
    static let imageGap = Spacing.xs
    static let readingWidth: CGFloat = 1120
    static let formWidth: CGFloat = 760
    static let contentHeaderHeight: CGFloat = 54
    static let sectionHeaderHeight: CGFloat = 40
}

/// Measured inside the workspace, after the navigation rail and optional Inspector.
enum AtlasPageMetrics {
    static let maximumWidth: CGFloat = 1600
    static func width(for available: CGFloat, immersive: Bool = false) -> CGFloat { immersive ? available : min(available, maximumWidth) }
    /// Whole points: the inset reaches every page through the environment, so a fractional one redrew them all on every
    /// frame of a window resize; rounded, it changes once every 75 points of width.
    static func inset(for width: CGFloat) -> CGFloat { min(32, max(20, 20 + (width - 600) / 75)).rounded() }
    /// The width content lays out in, given the page's width and the content limit.
    static func contentWidth(_ available: CGFloat, limit: CGFloat?) -> CGFloat { limit.map { min(available, $0) } ?? available }
    static func columns(width: CGFloat, minimum: CGFloat, spacing: CGFloat, inset: CGFloat) -> Int {
        max(1, Int((max(0, width - inset * 2) + spacing) / (minimum + spacing)))
    }
}
private struct AtlasPageInsetKey: EnvironmentKey { static let defaultValue: CGFloat = AtlasStyle.pageInset }
private struct AtlasContentMaxWidthKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var atlasPageInset: CGFloat {
        get { self[AtlasPageInsetKey.self] }
        set { self[AtlasPageInsetKey.self] = newValue }
    }
    /// The widest a page's content may be (nil: no limit). The page itself still fills the window, so its scroll
    /// view, blank clicks and scroll wheel reach the margins either side.
    var atlasContentMaxWidth: CGFloat? {
        get { self[AtlasContentMaxWidthKey.self] }
        set { self[AtlasContentMaxWidthKey.self] = newValue }
    }
}
/// The page fills the workspace; content that reads in lines (atlasPagePadding) is held to the maximum width and centred
/// inside it, so the margins on a wide window still belong to the page.
/// The inset is kept as state and changes only when its whole-point value does: a GeometryReader here handed the page
/// to SwiftUI again on every frame of a window resize, which rebuilt every page's body (an outing's cards and the
/// outing list's rows) each frame.
struct AtlasPageScope<Content: View>: View {
    var immersive = false
    @ViewBuilder var content: Content
    @State private var inset = AtlasStyle.pageInset
    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.atlasPageInset, inset)
            .environment(\.atlasContentMaxWidth, immersive ? nil : AtlasPageMetrics.maximumWidth)
            .onGeometryChange(for: CGFloat.self) { [immersive] in AtlasPageMetrics.inset(for: AtlasPageMetrics.width(for: $0.size.width, immersive: immersive)) } action: { inset = $0 }
    }
}
private struct AtlasPagePadding: ViewModifier {
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var maxWidth
    var contentOutset: CGFloat = 0
    func body(content: Content) -> some View {
        content.padding(.horizontal, max(0, inset - contentOutset)).padding(.vertical, AtlasStyle.Spacing.section)
            .frame(maxWidth: maxWidth ?? .infinity, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}
/// A page-level rule consumes the same responsive inset as its header and content.
/// Dividers already inside an inset content stack remain native Divider instances.
struct AtlasPageDivider: View {
    @Environment(\.atlasPageInset) private var inset
    var body: some View {
        Divider().padding(.horizontal, inset).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct AtlasContentHeader: ViewModifier {
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var maxWidth
    var separator = false
    @ViewBuilder func body(content: Content) -> some View {
        if separator {
            VStack(spacing: 0) {
                header(content)
                AtlasPageDivider()
            }
        } else { header(content) }
    }
    private func header(_ content: Content) -> some View {
        content.padding(.horizontal, inset).padding(.vertical, AtlasStyle.Spacing.xs)
            .frame(minHeight: AtlasStyle.contentHeaderHeight)
            // Held to the same width as the page's content, so a header lines up with what is under it on a wide window.
            .frame(maxWidth: maxWidth ?? .infinity)
            .frame(maxWidth: .infinity)
    }
}
private struct AtlasListSurface: ViewModifier {
    @Environment(\.atlasPageInset) private var inset
    // Account for the native plain List row inset so its text shares the page baseline.
    func body(content: Content) -> some View { content.listStyle(.plain).padding(.horizontal, max(0, inset - 10)) }
}

extension View {
    func atlasContentHeader(separator: Bool = false) -> some View {
        modifier(AtlasContentHeader(separator: separator))
    }
    func atlasPagePadding(contentOutset: CGFloat = 0) -> some View { modifier(AtlasPagePadding(contentOutset: contentOutset)) }
    func atlasListSurface() -> some View { modifier(AtlasListSurface()) }
}

extension View {
    func atlasPhotoExtension() -> some View { backgroundExtensionEffect() }
}

/// Section titles and navigation actions share a baseline and a stable interaction height.
struct AtlasSectionHeader<Actions: View>: View {
    let title: String
    @ViewBuilder var actions: Actions
    init(_ title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title; self.actions = actions()
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.xs) {
            Text(title).font(AtlasStyle.Typography.section)
            Spacer(minLength: AtlasStyle.Spacing.xs)
            actions
        }.frame(minHeight: AtlasStyle.sectionHeaderHeight, alignment: .center)
    }
}

extension AtlasSectionHeader where Actions == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

// MARK: - 2026-11 design system (Docs/UI_DESIGN_SYSTEM.md)
// Pages adopt these one at a time; the older Surface/Typography tokens stay until every page has moved.

extension AtlasStyle {
    /// Adaptive colors: one value per appearance, resolved by AppKit so every view and NSView agrees.
    enum Palette {
        static let content = adaptive(dark: 0x1A1A1A, light: 0xFFFFFF)
        static let card = adaptive(dark: 0x232323, light: 0xF5F5F5)
        static let raised = adaptive(dark: 0x2C2C2C, light: 0xEDEDED)
        static let ink = adaptive(dark: 0xEDEDED, light: 0x1B1B1B)
        static let soft = adaptive(dark: 0xEDEDED, light: 0x1B1B1B, darkAlpha: 0.60, lightAlpha: 0.58)
        static let faint = adaptive(dark: 0xEDEDED, light: 0x1B1B1B, darkAlpha: 0.38, lightAlpha: 0.38)
        /// A species' permanent number: quiet, but looked for. On white, `faint` was too pale to find one by.
        static let number = adaptive(dark: 0xEDEDED, light: 0x1B1B1B, darkAlpha: 0.38, lightAlpha: 0.58)
        static let blue = adaptive(dark: 0x4C8DF6, light: 0x1F6FEB)
        /// The one "chosen" plate behind a selected control (toolbar buttons, the rail, the photo size switch): the app's
        /// blue, never the system accent, at one strength per appearance, so every selected thing is the same colour.
        static let selectedFill = adaptive(dark: 0x4C8DF6, light: 0x1F6FEB, darkAlpha: 0.20, lightAlpha: 0.12)
        /// Bars, dots, rating stars and the tint behind a pill. Words and small icons take `amberText`.
        static let amber = adaptive(dark: 0xE3A93B, light: 0xE0920F)
        /// Amber as thin strokes: on the light appearance as dark as the blue, or the words are too pale to read.
        static let amberText = adaptive(dark: 0xE3A93B, light: 0xAC6203)
        /// The colour the words take on a control of this tint.
        static func text(on tint: Color) -> Color { tint == amber ? amberText : tint }
        static let red = adaptive(dark: 0xFF6B5E, light: 0xD93025)
        /// The viewing area (desk, full-size photo) stays neutral dark in both appearances.
        static let viewer = Color(nsColor: rgb(0x202020))

        static func rgb(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
        }
        static func adaptive(dark: UInt32, light: UInt32, darkAlpha: CGFloat = 1, lightAlpha: CGFloat = 1) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(dark, alpha: darkAlpha) : rgb(light, alpha: lightAlpha)
            })
        }
    }

    /// Nine sizes; nothing else. System font (SF + PingFang), tabular digits where numbers line up.
    enum Scale {
        static let banner = Font.system(size: 28, weight: .bold)
        static let pageTitle = Font.system(size: 26, weight: .semibold)
        static let metric = Font.system(size: 24, weight: .semibold).monospacedDigit()
        static let date = Font.system(size: 20, weight: .semibold).monospacedDigit()
        static let section = Font.system(size: 17, weight: .semibold)
        static let cardTitle = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let supporting = Font.system(size: 11.5)
        static let label = Font.system(size: 10.5, weight: .semibold)
        /// Outside the nine levels, each for one kind of small fixed control (UI design system, 字体与字号).
        static let speciesTitle = Font.system(size: 34, weight: .semibold)
        static let keycap = Font.system(size: 10.5, weight: .semibold, design: .monospaced)
        static let badge = Font.system(size: 9.5, weight: .bold)
    }

    enum Radius {
        static let panel: CGFloat = AtlasShellStyle.panelRadius
        static let card: CGFloat = 10
        /// Buttons, search fields, input wells, menu-row hover, calendar days.
        static let control: CGFloat = 8
        static let thumbnail: CGFloat = 6
        /// Small labels and the dark hint strips laid on photos.
        static let tag: CGFloat = 5
        /// Photo-wall squares and work tiles.
        static let photo: CGFloat = 4
        /// Legend swatches and format corner marks.
        static let mark: CGFloat = 2
    }

    /// Ease-out, no bounce. Callers pass the environment's reduce-motion flag and get nil when it is on.
    enum Motion {
        static let highlight = 0.12
        static let change = 0.15
        static let progress = 0.25
        static let zoom = 0.25
        /// A page of the setup assistant giving way to the next, and the window going from light to dark.
        static let turn = 0.2
        static func curve(_ duration: Double, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .easeOut(duration: duration)
        }
    }

    static let cardGap = Spacing.small
    /// Controls that sit side by side in a bar (segmented switch, pill, round button) share one height.
    static let controlHeight: CGFloat = 28
}

/// What a status means; the color follows from it and nothing else picks status colors.
enum AtlasStatusTone {
    case done, attention, neutral, error

    var color: Color {
        switch self {
        case .done: AtlasStyle.Palette.blue
        case .attention: AtlasStyle.Palette.amber
        case .neutral: AtlasStyle.Palette.soft
        case .error: AtlasStyle.Palette.red
        }
    }
}

/// The status capsule: tinted background, same-hue text; neutral is gray on gray.
struct AtlasStatusChip: View {
    let text: String
    let tone: AtlasStatusTone
    init(_ text: String, tone: AtlasStatusTone) { self.text = text; self.tone = tone }

    var body: some View {
        Text(text).font(AtlasStyle.Scale.label).lineLimit(1)
            .foregroundStyle(AtlasStyle.Palette.text(on: tone.color))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tone == .neutral ? AtlasStyle.Palette.ink.opacity(0.07) : tone.color.opacity(0.14), in: .capsule)
    }
}

/// A small action that has to read as clickable inside a card: tinted capsule, same-hue text, a trailing arrow,
/// a little brighter on hover and darker while pressed.
struct AtlasTintedButtonStyle: ButtonStyle {
    var tint: Color = AtlasStyle.Palette.blue
    var symbol = "arrow.right"
    /// Set when the pill stands in a bar next to other controls, so they all share one height.
    var height: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View { TintedLabel(configuration: configuration, tint: tint, symbol: symbol, height: height) }
    private struct TintedLabel: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        let symbol: String
        let height: CGFloat?
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            HStack(spacing: 4) {
                configuration.label
                AtlasIcon(symbol: symbol, size: 10.5)
            }
            .font(AtlasStyle.Scale.supporting.weight(.semibold)).lineLimit(1)
            .foregroundStyle(AtlasStyle.Palette.text(on: tint))
            .padding(.horizontal, height == nil ? 10 : 12).padding(.vertical, height == nil ? 4 : 0).frame(height: height)
            .background(tint.opacity(configuration.isPressed ? 0.28 : hovered ? 0.22 : 0.14), in: .capsule)
            .contentShape(.capsule)
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        }
    }
}

/// The segmented switch used across pages (出行 列表 / 月历 / 地图, 地图 / 卫星, 鉴定 / 选片, 待对照 / 已确认). The selected
/// background slides to the new choice in a fifth of a second instead of jumping; with reduced motion it simply moves.
struct AtlasSegmentedControl<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var fill = false
    var identifier: (Value) -> String = { "\($0)" }
    /// The plate's own copy of the choice, moved only inside the click's animation. A choice kept in the settings
    /// (地图 / 卫星) comes back through UserDefaults without the click's animation, so the plate jumped; synced quietly
    /// when the choice changes elsewhere.
    @State private var shown: Value?
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = shown ?? selection
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == current
                Button {
                    withAnimation(AtlasStyle.Motion.curve(0.2, reduceMotion: reduceMotion)) { shown = item.value }
                    selection = item.value
                } label: {
                    Text(item.title).font(AtlasStyle.Scale.supporting.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                        // The label changes at once: an animated weight change is drawn as two texts crossfading, and
                        // halfway through both are faint, so the words flashed while the plate slid.
                        .transaction { $0.animation = nil }
                        .frame(maxWidth: fill ? .infinity : nil).padding(.horizontal, fill ? 0 : 16).frame(height: AtlasStyle.controlHeight - 6)
                        // Where the plate goes when this one is chosen.
                        .background { Color.clear.matchedGeometryEffect(id: item.value, in: namespace) }
                        .atlasHover(radius: AtlasControlMetrics.segmentPlateRadius, enabled: !on)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(identifier(item.value))
            }
        }
        // One plate for the whole switch, following the chosen item: it slides as one piece. (A plate drawn under each item
        // and matched between them faded out at the old place and in at the new, so halfway it was faint or gone.)
        .background {
            RoundedRectangle(cornerRadius: AtlasControlMetrics.segmentPlateRadius).fill(AtlasStyle.Palette.card)
                .matchedGeometryEffect(id: current, in: namespace, isSource: false)
        }
        .padding(AtlasControlMetrics.segmentInset).background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasControlMetrics.segmentRadius))
        // The copy starts as the choice: until it does, the first click changes both and the slide is dropped.
        .onAppear { if shown != selection { shown = selection } }
        .onChange(of: selection) { _, value in if shown != value { shown = value } }
    }
}

/// Hover feedback for anything clickable that is not a pill or a row button: a faint tint laid over it, 0.12 s in and out.
/// It sits on top, not behind, so it also shows on controls that already have a solid fill (month cells, filter capsules).
private struct AtlasHoverBackground: ViewModifier {
    var radius: CGFloat
    var enabled: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: radius).fill(AtlasStyle.Palette.ink.opacity(enabled && hovered ? 0.09 : 0)).allowsHitTesting(false) }
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

/// Hover feedback for a photo: slightly brighter with a thin light edge, inside its own corners.
private struct AtlasPhotoHover: ViewModifier {
    var radius: CGFloat
    /// A grey square standing in for a photo: brightened it turned white on the light page and seemed to vanish, so it
    /// darkens a little instead, with a grey edge where a photo has a white one.
    var empty = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .brightness(hovered && !empty ? 0.05 : 0)
            .overlay { if empty { RoundedRectangle(cornerRadius: radius).fill(AtlasStyle.Palette.ink.opacity(hovered ? 0.05 : 0)).allowsHitTesting(false) } }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(empty ? AtlasStyle.Palette.ink.opacity(hovered ? 0.14 : 0) : Color.white.opacity(hovered ? 0.35 : 0), lineWidth: empty ? 1 : 1.5).allowsHitTesting(false) }
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

/// A photo as a button, one rule everywhere. A photo chosen where it is (a square on the wall, a frame in a strip, the
/// desk's thumbnails, the inbox grid) shows no press at all: its blue ring answers. A photo that opens something else (a
/// species card, a cover, an outing's group, the viewer's arrows) darkens a little while pressed, as a photo does under a
/// finger, never fading to the page behind it (the plain style's fade flashed dark photos white).
struct AtlasPhotoButtonStyle: ButtonStyle {
    enum Kind { case choose, open }
    let kind: Kind
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(kind == .open && configuration.isPressed ? AtlasPhotoPress.dim : 0)
    }
}
/// The same press for a photo opened by a tap rather than a button (the home cover, the inspector's map).
struct AtlasPhotoPress: ViewModifier {
    static let dim = -0.1
    @GestureState private var pressed = false
    func body(content: Content) -> some View {
        content.brightness(pressed ? Self.dim : 0)
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
    }
}

extension View {
    func atlasPhotoPress() -> some View { modifier(AtlasPhotoPress()) }
    func atlasHover(radius: CGFloat = 7, enabled: Bool = true) -> some View { modifier(AtlasHoverBackground(radius: radius, enabled: enabled)) }
    func atlasPhotoHover(radius: CGFloat = AtlasStyle.Radius.thumbnail, empty: Bool = false) -> some View { modifier(AtlasPhotoHover(radius: radius, empty: empty)) }
}
