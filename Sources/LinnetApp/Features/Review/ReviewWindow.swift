import AppKit
import LinnetCore
import SwiftUI

extension AppModel {
    /// Out of its cover, on the home page or the statistics page, and over the whole window.
    func openReview(_ cover: ReviewCover, words: AnyView) {
        guard review == nil, tourStep == nil, setup == nil, cover.frame.width > 0 else { return }
        reviewWords = words
        let stage = ReviewStage(cover) { [weak self] in self?.review = nil; self?.reviewWords = nil }
        review = stage
    }
}

/// The review is about one member, in one language, of one library: when any of them changes it is put away.
struct ReviewCloses: ViewModifier {
    @ObservedObject var model: AppModel
    func body(content: Content) -> some View {
        content.onChange(of: "\(model.selectedPersonID?.uuidString ?? "")|\(model.snapshot?.manifest.libraryID.uuidString ?? "")|\(model.language)") { _, _ in if model.review != nil { model.review = nil; model.reviewWords = nil } }
    }
}

/// Puts the review over the page and the rail, under the title bar: the window's own buttons and the way back stay where they are and work
/// as ever. A SwiftUI overlay would end below the bar.
struct ReviewLayer: NSViewRepresentable {
    let model: AppModel
    let stage: ReviewStage?
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.show(stage, model) }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.show(nil, nil) }

    final class Anchor: NSView {
        private var layerView: ReviewWindowLayer?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func show(_ stage: ReviewStage?, _ model: AppModel?) {
            guard let stage, let model else { layerView?.remove(); layerView = nil; return }
            guard layerView?.stage !== stage, let window, let content = window.contentView, let frame = content.superview else { return }
            layerView?.remove()
            let layer = ReviewWindowLayer(stage: stage, model: model)
            layer.frame = frame.bounds; layer.autoresizingMask = [.width, .height]
            frame.addSubview(layer, positioned: .above, relativeTo: content)
            layerView = layer
            if window.firstResponder is NSText { window.makeFirstResponder(nil) }
            // Once it stands exactly over the cover it begins to open.
            layer.layoutSubtreeIfNeeded(); DispatchQueue.main.async { stage.open() }
        }
    }
}
final class ReviewWindowLayer: NSView {
    let stage: ReviewStage
    private var keys: Any?, wheel: Any?, closing: Any?, rolled: CGFloat = 0
    /// The one on screen, for the window its panels belong to.
    static weak var current: ReviewWindowLayer?
    init(stage: ReviewStage, model: AppModel) {
        self.stage = stage
        super.init(frame: .zero)
        Self.current = self
        let host = NSHostingView(rootView: ReviewView(stage: stage, cover: stage.cover, words: model.reviewWords ?? AnyView(EmptyView())).environmentObject(model).atlasInterfaceTypesetting())
        host.autoresizingMask = [.width, .height]; host.sizingOptions = []; host.safeAreaRegions = []
        addSubview(host)
        // The arrows and Esc are the review's; anything with ⌘ stays with the menus.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let window = event.windowNumber, code = event.keyCode, held = !event.modifierFlags.isDisjoint(with: [.command, .option, .control])
            return MainActor.assumeIsolated { self?.take(code, held: held, window: window) ?? false } ? nil : event
        }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let window = event.windowNumber, by = event.scrollingDeltaY, precise = event.hasPreciseScrollingDeltas, glides = event.momentumPhase != []
            return MainActor.assumeIsolated { self?.roll(precise ? by : by * 12, glides: glides, window: window) ?? false } ? nil : event
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// Closed over the review, the window takes it along: the App goes on without one, and the next window came up as if the review still
    /// lay over it, with nothing to be clicked but the way back. Said once the window is gone: a change while it is taken down has SwiftUI
    /// bring a toolbar up to date whose window is going, and that ended the App.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let closing { NotificationCenter.default.removeObserver(closing) }; closing = nil
        guard let window else { return }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let stage = self?.stage { DispatchQueue.main.async { stage.closed() } } }
        }
    }
    private func mine(_ number: Int) -> Bool { number == window?.windowNumber && window?.attachedSheet == nil }
    private func take(_ code: UInt16, held: Bool, window number: Int) -> Bool {
        guard mine(number), !held else { return false }
        switch code {
        case 124: stage.turn(1)
        case 123: stage.turn(-1)
        case 125: stage.step(1)
        case 126: stage.step(-1)
        case 53: stage.back()
        default: return false
        }
        return true
    }
    /// The wheel turns the ring of the best day; the page underneath does not scroll meanwhile.
    private func roll(_ by: CGFloat, glides: Bool, window number: Int) -> Bool {
        guard mine(number) else { return false }
        guard !glides else { return true }
        rolled += by; if abs(rolled) > 34 { stage.roll(rolled < 0 ? 1 : -1); rolled = 0 }
        return true
    }
    func remove() {
        [keys, wheel].compactMap { $0 }.forEach(NSEvent.removeMonitor); keys = nil; wheel = nil
        NSCursor.arrow.set()
        // After it has closed it looks just like the cover under it; put away by another page being chosen, it fades.
        guard stage.isOpen, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { removeFromSuperview(); stage.end(); return }
        NSAnimationContext.runAnimationGroup { context in context.duration = AtlasStyle.Motion.change; animator().alphaValue = 0 } completionHandler: { [self] in MainActor.assumeIsolated { removeFromSuperview(); stage.end() } }
    }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); subviews.first?.frame = bounds }
    override func hitTest(_ point: NSPoint) -> NSView? { keys == nil ? nil : super.hitTest(point) }
}

/// "‹ 首页", or "‹ 统计" from there, beside the window's buttons, on a dark plate as over every picture. It goes while one looks at a photo alone.
struct ReviewBackButton: View {
    @ObservedObject var stage: ReviewStage
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let on = stage.isOpen && !stage.isBare
        Button { stage.close() } label: {
            HStack(spacing: 5) { AtlasIcon(symbol: "chevron.left", size: 12); Text(stage.cover.page.title).lineLimit(1) }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28)
                .background(Color(review: hovered ? 0x3A3A3A : 0x1C1C1C, 0.72), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(ReviewPlainStyle()).fixedSize().onHover { hovered = $0 }
        .opacity(on ? 1 : 0).allowsHitTesting(on).animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(on && stage.page == .opening ? 0.45 : 0), value: on)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(stage.cover.page == .dashboard ? L("返回首页") : L("返回统计")).accessibilityIdentifier("review.back")
    }
}
