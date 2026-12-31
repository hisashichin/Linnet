import AppKit
import SwiftUI

enum AtlasTooltipEdge {
    case right, below
    /// Under what it names, from the same left edge: the whole of a name cut off right above it.
    case belowLeading
    /// Over it, from the same left edge: what is under it belongs to it and is not to be covered.
    case aboveLeading
}

enum AtlasTooltipLayout {
    static let shadowInset = AtlasPopoverStyle.shadowInset
    static let gap: CGFloat = 8

    static func frame(anchor: CGRect, size: CGSize, visibleFrame: CGRect, edge: AtlasTooltipEdge) -> CGRect {
        let safe = visibleFrame.insetBy(dx: 8, dy: 8)
        // Align the visible bubble, not its transparent shadow margin. The shadow may
        // extend beyond the document without pushing a bottom/right-edge label inward.
        let width = min(max(1, size.width - shadowInset * 2), safe.width)
        let height = min(max(1, size.height - shadowInset * 2), safe.height)
        var x: CGFloat, y: CGFloat
        switch edge {
        case .right:
            x = anchor.maxX + gap
            y = anchor.midY - height / 2
            if x + width > safe.maxX { x = anchor.minX - gap - width }
        case .below:
            x = anchor.midX - width / 2
            if x < safe.minX || x + width > safe.maxX {
                x = min(anchor.maxX, safe.maxX) - width
            }
            y = anchor.minY - gap - height
            if y < safe.minY { y = anchor.maxY + gap }
        case .belowLeading:
            x = anchor.minX
            if x + width > safe.maxX { x = min(anchor.maxX, safe.maxX) - width }
            y = anchor.minY - gap - height
            if y < safe.minY { y = anchor.maxY + gap }
        case .aboveLeading:
            x = anchor.minX
            if x + width > safe.maxX { x = min(anchor.maxX, safe.maxX) - width }
            y = anchor.maxY + gap
            if y + height > safe.maxY { y = anchor.minY - gap - height }
        }
        return CGRect(x: min(max(x, safe.minX), safe.maxX - width),
                      y: min(max(y, safe.minY), safe.maxY - height), width: width, height: height)
            .insetBy(dx: -shadowInset, dy: -shadowInset)
    }
}

private struct AtlasTooltipTextKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var atlasTooltipText: String? {
        get { self[AtlasTooltipTextKey.self] }
        set { self[AtlasTooltipTextKey.self] = newValue }
    }
}

extension View {
    func atlasTooltip(_ text: String, edge: AtlasTooltipEdge = .below) -> some View {
        modifier(AtlasTooltipModifier(text: text, edge: edge))
    }

    /// Override the shared AtlasButton's label without creating a second hover anchor.
    func atlasTooltipText(_ text: String) -> some View { environment(\.atlasTooltipText, text) }
}

private struct AtlasTooltipModifier: ViewModifier {
    let text: String
    let edge: AtlasTooltipEdge
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .help("")
            .accessibilityHint(text)
            .background {
                AtlasTooltipAnchor(text: text, edge: edge, hovered: hovered,
                                   scheme: scheme, contrast: contrast, reduceMotion: reduceMotion)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .onHover { hovered = $0 }
            .onDisappear { hovered = false }
    }
}

private struct AtlasTooltipAnchor: NSViewRepresentable {
    let text: String
    let edge: AtlasTooltipEdge
    let hovered: Bool
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let reduceMotion: Bool

    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) {
        view.text = text; view.edge = edge; view.scheme = scheme
        view.contrast = contrast; view.reduceMotion = reduceMotion
        AtlasTooltipPresenter.shared.update(view, hovered: hovered)
    }
    static func dismantleNSView(_ view: AnchorView, coordinator: ()) {
        AtlasTooltipPresenter.shared.dismiss(owner: view)
    }

    final class AnchorView: NSView {
        var text = ""
        var edge = AtlasTooltipEdge.below
        var scheme = ColorScheme.light
        var contrast = ColorSchemeContrast.standard
        var reduceMotion = false
        /// Asked of the pointer itself: a button taken away under it is never told that it left.
        var isPointedAt: Bool {
            guard let window, !isHiddenOrHasHiddenAncestor else { return false }
            return bounds.insetBy(dx: -12, dy: -12).contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { AtlasTooltipPresenter.shared.dismiss(owner: self) }
        }
    }
}

private struct AtlasTooltipBubble: View {
    let text: String
    let textWidth: CGFloat
    let contrast: ColorSchemeContrast

    var body: some View {
        Text(text).font(.system(size: AtlasPopoverStyle.labelSize, weight: .regular))
            .foregroundStyle(.primary).lineLimit(3).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true).frame(width: textWidth, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .modifier(AtlasFloatingSurface(radius: AtlasPopoverStyle.tooltipRadius, contrast: contrast))
            .padding(AtlasTooltipLayout.shadowInset)
            .accessibilityHidden(true)
    }
}

@MainActor private final class AtlasTooltipPresenter {
    static let shared = AtlasTooltipPresenter()
    private weak var owner: AtlasTooltipAnchor.AnchorView?
    /// Clicked while its label was due or shown: quiet until the pointer has left it. Drawn again before that, it had its label come back, over a page
    /// that was not there any more.
    private weak var clicked: AtlasTooltipAnchor.AnchorView?
    private var pending: Task<Void, Never>?
    private var eventMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var generation = 0
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private let panel = TooltipPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

    private init() {
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = true
        panel.isExcludedFromWindowsMenu = true; panel.animationBehavior = .none
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = hosting
    }

    func update(_ source: AtlasTooltipAnchor.AnchorView, hovered: Bool) {
        guard hovered, !source.text.isEmpty else { if clicked === source { clicked = nil }; dismiss(owner: source); return }
        guard clicked !== source else { return }
        if owner === source {
            if panel.isVisible { render(source) }
            return
        }
        dismiss()
        owner = source
        observeDismissal(for: source)
        pending = Task { [weak self, weak source] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, let source, self.owner === source, !Task.isCancelled,
                  let window = source.window, window.isVisible, NSApp.isActive, source.isPointedAt else { return }
            self.render(source)
            guard self.owner === source, !Task.isCancelled else { return }
            self.generation += 1
            self.panel.alphaValue = source.reduceMotion ? 1 : 0
            window.addChildWindow(self.panel, ordered: .above)
            self.panel.orderFront(nil)
            if !source.reduceMotion {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.10; self.panel.animator().alphaValue = 1
                }, completionHandler: nil)
            }
            while !Task.isCancelled, self.owner === source, source.isPointedAt { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { self.dismiss() }
        }
    }

    func dismiss(owner source: AtlasTooltipAnchor.AnchorView? = nil) {
        if let source, owner !== source { return }
        let animate = owner?.reduceMotion == false && panel.isVisible
        pending?.cancel(); pending = nil; owner = nil; generation += 1
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        let token = generation
        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.generation == token, self.owner == nil else { return }
            self.panel.parent?.removeChildWindow(self.panel); self.panel.orderOut(nil)
        }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.10; panel.animator().alphaValue = 0
            } completionHandler: { Task { @MainActor in finish() } }
        } else { finish() }
    }

    private func render(_ source: AtlasTooltipAnchor.AnchorView) {
        guard let window = source.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(source.convert(source.bounds, to: nil))
        // Full-screen toolbar views can live in an auxiliary window; use the containing document's bounds.
        let documentWindow = window.styleMask.contains(.titled) || window.isSheet ? window : window.parent ?? NSApp.mainWindow ?? window
        let availableFrame = documentWindow.frame.intersection(screen.visibleFrame)
        guard !availableFrame.isNull, !availableFrame.isEmpty else { return }
        // Measured with the glyphs it is drawn with (Simplified Chinese first, as `atlasInterfaceTypesetting` sets).
        let system = NSFont.systemFont(ofSize: AtlasPopoverStyle.labelSize, weight: .regular)
        let font = NSFont(descriptor: system.fontDescriptor.addingAttributes([.cascadeList: [NSFontDescriptor(fontAttributes: [.name: "PingFangSC-Regular"])]]), size: system.pointSize) ?? system
        let naturalWidth = (source.text as NSString).size(withAttributes: [.font: font]).width
        let textWidth = max(1, ceil(min(naturalWidth, min(280, availableFrame.width - 60))))
        hosting.rootView = AnyView(AtlasTooltipBubble(text: source.text, textWidth: textWidth, contrast: source.contrast)
            .environment(\.colorScheme, source.scheme).atlasInterfaceTypesetting())
        panel.appearance = NSAppearance(named: source.scheme == .dark ? .darkAqua : .aqua)
        let size = hosting.fittingSize
        panel.setFrame(AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: availableFrame, edge: source.edge), display: true)
#if DEBUG
        if let directory = ProcessInfo.processInfo.environment["LINNET_TOOLTIP_DIAGNOSTICS_PATH"] {
            func rect(_ value: NSRect) -> [CGFloat] { [value.minX, value.minY, value.width, value.height] }
            let evidence: [String: Any] = ["text": source.text, "edge": "\(source.edge)",
                                         "anchor": rect(anchor), "panel": rect(panel.frame), "screen": rect(screen.visibleFrame), "availableFrame": rect(availableFrame),
                                         "appearance": source.scheme == .dark ? "dark" : "light", "canBecomeKey": panel.canBecomeKey,
                                         "ignoresMouseEvents": panel.ignoresMouseEvents]
            if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("tooltip-\(UUID().uuidString).json"), options: .atomic)
            }
        }
#endif
    }

    private func observeDismissal(for source: AtlasTooltipAnchor.AnchorView) {
        // Local input only dismisses a pending/visible label; it never tracks global mouse movement or consumes an event.
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked = self?.owner; self?.dismiss() }
            return event
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.willMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification] {
            // Its window is asked for when something happens: a button that comes up under the pointer is not in one yet. Listening to none in particular
            // was listening to all, the label's own among them: it was put away as it came up, and then stood there for good.
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak source] note in
                let changed = note.object as? NSWindow
                MainActor.assumeIsolated { if let changed, changed === source?.window { self?.dismiss() } }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        })
    }

    private final class TooltipPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
}
