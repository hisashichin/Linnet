import LinnetCore
import AppKit
import SwiftUI

/// What one page of the rail is for, in a sentence or two.
struct PageIntroduction: Identifiable {
    let page: AtlasDestination
    let text: String
    var id: String { page.rawValue }
    /// 首页 has none: its three steps are the guide there.
    static let all: [PageIntroduction] = [
        .init(page: .outings, text: L("每份 eBird 清单对应一次出行，当天的原片自动归入。打开出行即可鉴定和选片。")),
        .init(page: .species, text: L("记录过的鸟种，按首次记录的顺序编号。打开可查看每次观察、成片和分类。")),
        .init(page: .photos, text: L("全部成片，可按鸟名、地点和日期搜索。打开可查看大图和拍摄参数。")),
        .init(page: .statistics, text: L("种数随时间的增长，以及各地区、各科的种数。")),
        .init(page: .inbox, text: L("拖入照片或 eBird 清单，按拍摄日期归入出行。需要确认的事也列在这里。")),
    ]
}

extension AppModel {
    var canShowTour: Bool { tourStep == nil && setup == nil && review == nil && snapshot?.people.isEmpty == false && !isPhotoImmersive && allowsNavigation }
    /// 界面介绍: after the setup assistant, and from 帮助 whenever it is asked for.
    func beginTour() { if canShowTour { tourStep = 0 } }
    func advanceTour() {
        guard let step = tourStep else { return }
        tourStep = step + 1 < PageIntroduction.all.count ? step + 1 : nil
    }
    func stepBackInTour() { if let step = tourStep, step > 0 { tourStep = step - 1 } }
    func endTour() { tourStep = nil }
}

/// Where the rail's icons are in the window, from its top left corner.
@MainActor final class RailAnchors: ObservableObject {
    static let shared = RailAnchors()
    @Published var frames: [AtlasDestination: CGRect] = [:]
}

/// Puts the introduction over the whole window while it runs. The toolbar is the system's and lies above the content, so a
/// SwiftUI overlay could not cover it: the layer goes on top of the window's own frame view, clipped to its corners.
struct PageTourLayer: NSViewRepresentable {
    let model: AppModel
    let step: Int?
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.show(step != nil ? model : nil) }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.show(nil) }

    final class Anchor: NSView {
        private var layerView: PageTourWindowLayer?
        private weak var model: AppModel?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        // Closed in the middle of it, the next window goes on with the same page: it asks before this view is in a window.
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil, let model { show(model) } }
        func show(_ model: AppModel?) {
            self.model = model
            guard let model else { layerView?.remove(); layerView = nil; return }
            guard layerView == nil, let window, let frame = window.contentView?.superview else { return }
            let layer = PageTourWindowLayer(model: model)
            layer.frame = frame.bounds; layer.autoresizingMask = [.width, .height]
            frame.addSubview(layer, positioned: .above, relativeTo: nil)
            layerView = layer
            // The page keeps the keyboard, which the layer holds back meanwhile, so the desk's keys work at once when the
            // introduction ends; only a text field gives it up, for its blinking cursor.
            if window.firstResponder is NSText { window.makeFirstResponder(nil) }
        }
    }
}

final class PageTourWindowLayer: NSView {
    private let model: AppModel
    private var barHeight: CGFloat = 0
    private var keys: Any?
    static func covers(_ window: NSWindow) -> Bool {
        window.contentView?.superview?.subviews.contains { ($0 as? PageTourWindowLayer)?.keys != nil } == true
    }
    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        // AppKit moves the title bar back on top of its siblings when it lays the window out; drawn order is fixed here.
        wantsLayer = true; layer?.zPosition = 1000
        let host = NSHostingView(rootView: PageTourView().environmentObject(model).atlasInterfaceTypesetting())
        host.autoresizingMask = [.width, .height]; host.sizingOptions = []
        addSubview(host)
        // Return, space and → go on, ← goes back, Esc ends; nothing else typed reaches the page underneath. Keys with ⌘ stay the menus'.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let window = event.windowNumber, code = event.keyCode, repeated = event.isARepeat, command = event.modifierFlags.contains(.command)
            return MainActor.assumeIsolated { self?.take(code, repeated: repeated, command: command, window: window) ?? false } ? nil : event
        }
    }
    private func take(_ code: UInt16, repeated: Bool, command: Bool, window number: Int) -> Bool {
        guard number == window?.windowNumber, !command else { return false }
        switch code {
        case 36, 76, 49, 124: if !repeated { model.advanceTour() }
        case 123: model.stepBackInTour()
        case 53: model.endTour()
        default: break
        }
        return true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func remove() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduce ? 0 : AtlasStyle.Motion.change
            animator().alphaValue = 0
        } completionHandler: { [self] in MainActor.assumeIsolated { removeFromSuperview() } }
    }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        subviews.first?.frame = bounds
        if let window { barHeight = window.frame.height - window.contentLayoutRect.maxY }
    }
    /// The window's three buttons work as ever; the rest of its top drags it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let window, keys != nil else { return nil }
        let place = convert(point, from: superview), inWindow = convert(place, to: nil)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window.standardWindowButton(kind), button.convert(button.bounds, to: nil).insetBy(dx: -4, dy: -4).contains(inWindow) { return nil }
        }
        return place.y < barHeight ? self : super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// The window darkened but for one icon of the rail, with a card beside it saying what the page is for.
private struct PageTourView: View {
    @ObservedObject private var anchors = RailAnchors.shared
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var cardHeight: CGFloat = 136
    /// Kept while the layer fades out.
    @State private var step = 0
    private static let width: CGFloat = 272

    var body: some View {
        let introduction = PageIntroduction.all[step]
        let hole = anchors.frames[introduction.page] ?? .zero
        GeometryReader { space in
            shade.contentShape(.rect).accessibilityHidden(true)
            card(introduction)
                // The words change at once while the card moves: faded, the old and the new lay over each other on the way.
                .transaction { $0.animation = nil }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                .geometryGroup()
                .offset(x: hole.maxX + 9, y: max(8, min(hole.minY, space.size.height - cardHeight - 12)))
        }
        .opacity(shown ? 1 : 0)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: step)
        .onAppear { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion)) { shown = true } }
        .onChange(of: model.tourStep, initial: true) { _, value in if let value { step = value } }
        .ignoresSafeArea()
    }

    /// Dark but for the icon spoken of. The light does not slide from one to the next, which cut through the icons on its
    /// way: one darkens as the other lights up.
    private var shade: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.42)
            ForEach(Array(PageIntroduction.all.enumerated()), id: \.element.id) { index, introduction in
                if let frame = anchors.frames[introduction.page] {
                    RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous)
                        .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                        .opacity(index == step ? 1 : 0).blendMode(.destinationOut)
                }
            }
        }
        .compositingGroup()
    }

    private func card(_ introduction: PageIntroduction) -> some View {
        let last = step + 1 == PageIntroduction.all.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(introduction.page.iconAsset).renderingMode(.template).resizable().scaledToFit().frame(width: 18, height: 18)
                    .foregroundStyle(AtlasStyle.Palette.blue).accessibilityHidden(true)
                Text(introduction.page.title).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
            }
            Text(introduction.text).font(AtlasStyle.Scale.body).lineSpacing(3).foregroundStyle(AtlasStyle.Palette.soft)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            HStack(spacing: 8) {
                Text("\(step + 1) / \(PageIntroduction.all.count)").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                Spacer()
                if !last { Button(L("跳过")) { model.endTour() }.accessibilityIdentifier("tour.skip") }
                Button(last ? L("完成") : L("下一个")) { model.advanceTour() }.buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("tour.next")
            }
            .buttonStyle(SettingsButtonStyle()).padding(.top, 14)
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14).frame(width: Self.width, alignment: .leading)
        .modifier(AtlasFloatingSurface(radius: AtlasPopoverStyle.menuRadius))
        .accessibilityElement(children: .contain).accessibilityLabel(L("界面介绍")).accessibilityAddTraits(.isModal)
    }
}
