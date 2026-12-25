import AppKit
import NatureAtlasCore
import SwiftUI

/// What the desk shows of a photo. Zooming by hand holds for the whole burst; the next burst starts at the bird again.
@MainActor final class DeskCanvas: ObservableObject {
    enum Mode { case bird, full, manual }
    @Published private(set) var viewport = PhotoViewport()
    @Published private(set) var mode = Mode.bird
    private var region: CGRect?
    private var shownPhoto: String?
    /// A click on the photo: the desk takes the keyboard back from the search field.
    var pressed: (() -> Void)?
    /// A view belongs to the photo that is on screen, not to one still loading.
    func isShowing(_ photo: String) -> Bool { shownPhoto == photo }
    var hasRegion: Bool { region != nil }

    func reset() { mode = .bird; region = nil }
    func show(imageSize: CGSize, region next: CGRect?, photo: String? = nil) {
        shownPhoto = photo
        // Looking at the found bird: follow it. Looking elsewhere means the place found was wrong: stay there.
        let following = region.map { viewport.visible.intersects($0) } ?? false
        region = next; viewport.adopt(imageSize)
        if mode == .manual, following, let next { viewport.move(to: CGPoint(x: next.midX, y: next.midY)) } else { apply() }
    }
    /// The same photo was looked at again. A view chosen by hand stays as it is.
    func found(_ next: CGRect?) { region = next; apply() }
    /// What is on screen now was chosen on purpose; a new reading must not move it.
    func hold() { if !viewport.isFitted { mode = .manual } }
    func resize(_ size: CGSize) { viewport.resize(size); apply() }
    func toggle() { mode = mode == .bird ? .full : .bird; apply() }
    func fit() { mode = .full; apply() }
    func zoom(by factor: CGFloat, at point: CGPoint? = nil) {
        viewport.zoom(by: factor, at: point ?? CGPoint(x: viewport.viewSize.width / 2, y: viewport.viewSize.height / 2))
        mode = viewport.isFitted ? .full : .manual
    }
    func actualSize(_ backing: CGFloat, at point: CGPoint? = nil) {
        guard viewport.scale > 0 else { return }
        zoom(by: 1 / backing / viewport.scale, at: point)
    }
    func pan(by delta: CGSize) { guard !viewport.isFitted else { return }; viewport.pan(by: delta); mode = .manual }
    func move(to point: CGPoint) { guard !viewport.isFitted else { return }; viewport.move(to: point); mode = .manual }
    /// A tight find still shows some water or sky around the bird.
    nonisolated static func surroundings(_ region: CGRect, minimum: CGFloat = 400) -> CGRect {
        region.insetBy(dx: -max(0, minimum - region.width) / 2, dy: -max(0, minimum - region.height) / 2)
    }
    private func apply() {
        switch mode {
        case .bird: if let region { viewport.show(Self.surroundings(region)) } else { viewport.fit() }
        case .full: viewport.fit()
        case .manual: break
        }
    }
}

/// Full-size previews for the desk: the one on screen and the few that are likely next.
actor DeskPhotos {
    struct Photo: Sendable { let full: CGImage; let small: CGImage }
    private final class Box { let photo: Photo; init(_ photo: Photo) { self.photo = photo } }
    static let shared = DeskPhotos()
    private let cache = NSCache<NSString, Box>()
    private var loading: [String: Task<Photo?, Never>] = [:]
    init() { cache.totalCostLimit = 400 << 20 }
    func clear() { cache.removeAllObjects() }
    func photo(_ url: URL) async -> Photo? {
        let key = url.path
        if let hit = cache.object(forKey: key as NSString) { return hit.photo }
        if let task = loading[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { autoreleasepool { BirdIdentifier.preview(url, smallSide: 400).map { Photo(full: $0.full, small: $0.small) } } }
        loading[key] = task
        let value = await task.value
        loading[key] = nil
        if let value { cache.setObject(Box(value), forKey: key as NSString, cost: value.full.bytesPerRow * value.full.height) }
        return value
    }
}

/// Pinch, scroll, drag and double-click, without taking the keyboard away from the desk.
struct DeskCanvasView: NSViewRepresentable {
    let canvas: DeskCanvas
    let viewport: PhotoViewport
    let image: CGImage?
    func makeNSView(context: Context) -> CanvasView { CanvasView(canvas: canvas) }
    func updateNSView(_ view: CanvasView, context: Context) { view.update(image: image, viewport: viewport) }

    final class CanvasView: NSView {
        private let canvas: DeskCanvas
        private let photo = CALayer()
        private var dragged = false
        init(canvas: DeskCanvas) {
            self.canvas = canvas
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            photo.minificationFilter = .trilinear
            photo.magnificationFilter = .linear
            layer?.addSublayer(photo)
            setAccessibilityElement(true); setAccessibilityRole(.image)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            guard size.width > 0, size.height > 0 else { return }
            DispatchQueue.main.async { [weak self] in guard let self else { return }; canvas.resize(bounds.size) }
        }
        func update(image: CGImage?, viewport: PhotoViewport) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if (photo.contents as AnyObject?) !== image { photo.contents = image }
            let frame = viewport.frame
            photo.frame = CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
            CATransaction.commit()
        }
        private func point(_ event: NSEvent) -> CGPoint { let p = convert(event.locationInWindow, from: nil); return CGPoint(x: p.x, y: bounds.height - p.y) }
        override func magnify(with event: NSEvent) { canvas.zoom(by: 1 + event.magnification, at: point(event)) }
        override func smartMagnify(with event: NSEvent) { jump(event) }
        override func scrollWheel(with event: NSEvent) {
            // A trackpad moves the photo; a mouse wheel has nothing else to do but zoom.
            if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) { canvas.pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)) }
            else if event.scrollingDeltaY != 0 { canvas.zoom(by: exp(max(-4, min(4, event.scrollingDeltaY)) * (event.hasPreciseScrollingDeltas ? 0.02 : 0.12)), at: point(event)) }
        }
        override func mouseDown(with event: NSEvent) { canvas.pressed?(); if event.clickCount == 2 { jump(event) } }
        override func mouseDragged(with event: NSEvent) {
            if !dragged { dragged = true; NSCursor.closedHand.push() }
            canvas.pan(by: CGSize(width: event.deltaX, height: event.deltaY))
        }
        override func mouseUp(with event: NSEvent) { if dragged { dragged = false; NSCursor.pop() } }
        private func jump(_ event: NSEvent) {
            let backing = window?.backingScaleFactor ?? 2
            // From the whole photo: to actual pixels at that spot. From anywhere closer: back out.
            if canvas.viewport.isFitted { canvas.actualSize(backing, at: point(event)) } else { canvas.fit() }
        }
    }
}

/// The whole photo in a corner, with a frame around what the viewer shows. Click or drag to look elsewhere.
struct DeskNavigator: View {
    @ObservedObject var canvas: DeskCanvas
    let small: CGImage
    private var size: CGSize {
        let image = canvas.viewport.imageSize, scale = min(110 / max(1, image.width), 80 / max(1, image.height))
        return CGSize(width: image.width * scale, height: image.height * scale)
    }
    var body: some View {
        let image = canvas.viewport.imageSize, scale = size.width / max(1, image.width), visible = canvas.viewport.visible
        Image(decorative: small, scale: 1).resizable().frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                Rectangle().strokeBorder(.white, lineWidth: 1.5).background(.white.opacity(0.12))
                    .frame(width: max(6, visible.width * scale), height: max(6, visible.height * scale))
                    .offset(x: visible.minX * scale, y: visible.minY * scale)
            }
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(.white.opacity(0.25), lineWidth: 0.5) }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { canvas.move(to: CGPoint(x: $0.location.x / scale, y: $0.location.y / scale)) })
            .accessibilityHidden(true)
    }
}
