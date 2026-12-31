import AppKit
import LinnetCore
import SwiftUI

/// The box on the desk's photo: where the identifier looked. A corner sizes it, its name moves it; everywhere else, inside
/// it too, dragging moves the photo.
enum DeskBox {
    enum Corner: CaseIterable, Equatable {
        case topLeft, topRight, bottomLeft, bottomRight
        var opposite: Corner { switch self { case .topLeft: .bottomRight; case .topRight: .bottomLeft; case .bottomLeft: .topRight; case .bottomRight: .topLeft } }
        /// Which way the box lies from here.
        var inward: CGVector { switch self { case .topLeft: CGVector(dx: 1, dy: 1); case .topRight: CGVector(dx: -1, dy: 1); case .bottomLeft: CGVector(dx: 1, dy: -1); case .bottomRight: CGVector(dx: -1, dy: -1) } }
        func point(of box: CGRect) -> CGPoint { CGPoint(x: inward.dx > 0 ? box.minX : box.maxX, y: inward.dy > 0 ? box.minY : box.maxY) }
    }
    enum Handle: Equatable { case corner(Corner), name }
    /// Smaller than this in the photo's pixels there is nothing to read; smaller on screen, the mouse only slipped.
    static let leastPixels: CGFloat = 32, leastPoints: CGFloat = 10

    /// Where a corner can be taken hold of: further out than in, so that the photo inside a small box can still be moved.
    static func grip(_ corner: Corner, of box: CGRect) -> CGRect {
        let point = corner.point(of: box), inside = min(14, min(box.width, box.height) / 3), outside: CGFloat = 12, way = corner.inward
        return CGRect(x: way.dx > 0 ? point.x - outside : point.x - inside, y: way.dy > 0 ? point.y - outside : point.y - inside, width: inside + outside, height: inside + outside)
    }
    static func handle(at point: CGPoint, box: CGRect, name: CGRect?) -> Handle? {
        if let corner = Corner.allCases.first(where: { grip($0, of: box).contains(point) }) { return .corner(corner) }
        return name?.contains(point) == true ? .name : nil
    }
    /// Where its name stands, off the bird: above the box, below it (and above the tools) where there is no room, and within
    /// its upper left corner when it fills the view; on screen as long as any of the box is.
    static func name(_ size: CGSize, of box: CGRect, in view: CGSize) -> CGRect? {
        guard size.width > 0, box.intersects(CGRect(origin: .zero, size: view)) else { return nil }
        let gap: CGFloat = 8, tools: CGFloat = 52, above = box.minY - size.height - gap, below = box.maxY + gap, inside = above < gap && below + size.height > view.height - tools
        return CGRect(x: max(gap, min(view.width - size.width - gap, inside ? box.minX + gap : box.minX)), y: inside ? max(gap, box.minY + gap) : above >= gap ? min(above, view.height - size.height - gap) : below,
                      width: size.width, height: size.height)
    }

    /// From here on in the photo's pixels.
    static func between(_ a: CGPoint, _ b: CGPoint, in photo: CGSize) -> CGRect {
        func kept(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(0, p.x), photo.width), y: min(max(0, p.y), photo.height)) }
        let a = kept(a), b = kept(b)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    static func moved(_ box: CGRect, by way: CGVector, in photo: CGSize) -> CGRect {
        CGRect(x: min(max(0, box.minX + way.dx), photo.width - box.width), y: min(max(0, box.minY + way.dy), photo.height - box.height), width: box.width, height: box.height)
    }
}

/// Where a photo's bird is: the part of the photo the desk zooms to, and the box around the bird.
struct DeskPlace: Equatable, Sendable { let view: CGRect, box: CGRect }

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
    func show(imageSize: CGSize, place: DeskPlace?, photo: String? = nil) { show(imageSize: imageSize, region: place?.view, photo: photo); box = place?.box }
    func found(_ place: DeskPlace?) { found(place?.view); box = place?.box }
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

    // MARK: the box

    /// The box around the bird on screen, in the photo's pixels.
    @Published private(set) var box: CGRect?
    /// The box while it is drawn, moved or sized, and until the identifier has read it; in the photo's pixels.
    @Published private(set) var draft: CGRect?
    /// The next drag draws a box.
    @Published private(set) var isDrawing = false
    /// The handle the mouse has hold of, and the one it is over.
    @Published private(set) var held: DeskBox.Handle?
    @Published private(set) var pointed: DeskBox.Handle?
    /// The pointer is over the photo.
    @Published private(set) var isHovered = false
    /// The size of the box's name on screen, and the width of the tools at the foot of the photo.
    var nameSize = CGSize.zero, toolsWidth: CGFloat = 0
    /// A box was let go of: it is read.
    var boxed: ((CGRect) -> Void)?
    private var grip: (handle: DeskBox.Handle?, from: CGPoint, box: CGRect)?
    var isDragging: Bool { grip != nil }

    func nameFrame(of box: CGRect) -> CGRect? { DeskBox.name(nameSize, of: viewport.view(box), in: viewport.viewSize) }
    func handle(at point: CGPoint, box: CGRect?) -> DeskBox.Handle? {
        guard !isDrawing, let box else { return nil }
        return DeskBox.handle(at: point, box: viewport.view(box), name: nameFrame(of: box))
    }
    func hover(_ inside: Bool, handle: DeskBox.Handle? = nil) {
        if isHovered != inside { isHovered = inside }
        if pointed != handle { pointed = handle }
    }
    func toggleDrawing() { if isDrawing { leaveBox() } else if viewport.isReady { leaveBox(); isDrawing = true } }
    /// Whether the press is the box's; if not, it moves the photo.
    func press(at point: CGPoint, box: CGRect?) -> Bool {
        guard viewport.isReady else { return false }
        if isDrawing { grip = (nil, viewport.pixel(point), .null); return true }
        guard let box, let handle = handle(at: point, box: box) else { return false }
        grip = (handle, viewport.pixel(point), box); held = handle; return true
    }
    func drag(to point: CGPoint) {
        guard let grip else { return }
        let to = viewport.pixel(point), way = CGVector(dx: to.x - grip.from.x, dy: to.y - grip.from.y), photo = viewport.imageSize
        switch grip.handle {
        case nil: draft = DeskBox.between(grip.from, to, in: photo)
        case .name: draft = DeskBox.moved(grip.box, by: way, in: photo)
        case .corner(let corner):
            let start = corner.point(of: grip.box)
            draft = DeskBox.between(corner.opposite.point(of: grip.box), CGPoint(x: start.x + way.dx, y: start.y + way.dy), in: photo)
        }
    }
    func release() {
        guard let grip else { return }
        self.grip = nil; held = nil
        guard let box = draft.map({ $0.integral.intersection(CGRect(origin: .zero, size: viewport.imageSize)) }), box != grip.box,
              min(box.width, box.height) >= DeskBox.leastPixels, min(box.width, box.height) * viewport.scale >= DeskBox.leastPoints else { draft = nil; return }
        draft = box; isDrawing = false; boxed?(box)
    }
    /// Esc, or another photo: whatever was begun is dropped.
    func leaveBox() { grip = nil; held = nil; if draft != nil { draft = nil }; if isDrawing { isDrawing = false } }
    /// The box was read, and stays; or could not be, and the one before is back.
    func settle(_ isRead: Bool = false) { guard grip == nil else { return }; if isRead, let draft { box = draft }; draft = nil }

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
    /// The box that can be moved and sized, in the photo's pixels.
    var box: CGRect? = nil
    var isDrawing = false
    func makeNSView(context: Context) -> CanvasView { CanvasView(canvas: canvas) }
    func updateNSView(_ view: CanvasView, context: Context) { view.update(image: image, viewport: viewport, box: box, isDrawing: isDrawing) }

    final class CanvasView: NSView {
        private let canvas: DeskCanvas
        private let photo = CALayer()
        private var dragged = false
        private var box: CGRect?
        /// The press took hold of the box, and keeps it until the button is let go of.
        private var isBoxed = false
        private var cursors: [(area: CGRect, cursor: NSCursor)] = []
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
        func update(image: CGImage?, viewport: PhotoViewport, box: CGRect?, isDrawing: Bool) {
            self.box = box
            point(viewport, isDrawing)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if (photo.contents as AnyObject?) !== image { photo.contents = image }
            let frame = viewport.frame
            photo.frame = CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
            CATransaction.commit()
        }
        /// What the pointer looks like where: a cross while a box is to be drawn, except over the tools and the small photo.
        private func point(_ viewport: PhotoViewport, _ isDrawing: Bool) {
            var next: [(area: CGRect, cursor: NSCursor)] = []
            if isDrawing {
                let tools = CGRect(x: (bounds.width - canvas.toolsWidth) / 2, y: bounds.height - 44, width: canvas.toolsWidth, height: 30)
                next = [(CGRect(x: 0, y: 0, width: bounds.width, height: tools.minY), .crosshair), (CGRect(x: 0, y: tools.minY, width: tools.minX, height: bounds.height - tools.minY), .crosshair),
                        (CGRect(x: tools.maxX, y: tools.minY, width: bounds.width - tools.maxX, height: bounds.height - tools.minY), .crosshair)]
            } else if let box {
                let shown = viewport.view(box)
                next = DeskBox.Corner.allCases.map { (DeskBox.grip($0, of: shown), Self.cursor(.corner($0))) }
                if let name = canvas.nameFrame(of: box) { next.append((name, .openHand)) }
            }
            guard next.map(\.area) != cursors.map(\.area) else { return }
            cursors = next; window?.invalidateCursorRects(for: self)
        }
        private static func cursor(_ handle: DeskBox.Handle?) -> NSCursor {
            switch handle {
            case .corner(let corner):
                let place: NSCursor.FrameResizePosition = switch corner { case .topLeft: .topLeft; case .topRight: .topRight; case .bottomLeft: .bottomLeft; case .bottomRight: .bottomRight }
                return .frameResize(position: place, directions: .all)
            case .name: return .closedHand
            case nil: return .crosshair
            }
        }
        override func resetCursorRects() {
            for item in cursors { let area = CGRect(x: item.area.minX, y: bounds.height - item.area.maxY, width: item.area.width, height: item.area.height).intersection(bounds); if !area.isEmpty { addCursorRect(area, cursor: item.cursor) } }
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { canvas.hover(true, handle: canvas.handle(at: point(event), box: box)) }
        override func mouseMoved(with event: NSEvent) { canvas.hover(true, handle: canvas.handle(at: point(event), box: box)) }
        override func mouseExited(with event: NSEvent) { canvas.hover(false) }
        private func point(_ event: NSEvent) -> CGPoint { let p = convert(event.locationInWindow, from: nil); return CGPoint(x: p.x, y: bounds.height - p.y) }
        override func magnify(with event: NSEvent) { canvas.zoom(by: 1 + event.magnification, at: point(event)) }
        override func smartMagnify(with event: NSEvent) { jump(event) }
        override func scrollWheel(with event: NSEvent) {
            // A trackpad moves the photo; a mouse wheel has nothing else to do but zoom.
            if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) { canvas.pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)) }
            else if event.scrollingDeltaY != 0 { canvas.zoom(by: exp(max(-4, min(4, event.scrollingDeltaY)) * (event.hasPreciseScrollingDeltas ? 0.02 : 0.12)), at: point(event)) }
        }
        override func mouseDown(with event: NSEvent) {
            canvas.pressed?()
            canvas.hover(true, handle: canvas.handle(at: point(event), box: box))
            isBoxed = canvas.press(at: point(event), box: box)
            if isBoxed { Self.cursor(canvas.held).push() } else if event.clickCount == 2 { jump(event) }
        }
        override func mouseDragged(with event: NSEvent) {
            if isBoxed { canvas.drag(to: point(event)); return }
            if !dragged { dragged = true; NSCursor.closedHand.push() }
            canvas.pan(by: CGSize(width: event.deltaX, height: event.deltaY))
        }
        override func mouseUp(with event: NSEvent) {
            if isBoxed { isBoxed = false; NSCursor.pop(); canvas.release(); canvas.hover(true, handle: canvas.handle(at: point(event), box: box)) }
            if dragged { dragged = false; NSCursor.pop() }
        }
        private func jump(_ event: NSEvent) {
            let backing = window?.backingScaleFactor ?? 2
            // From the whole photo: to actual pixels at that spot. From anywhere closer: back out.
            if canvas.viewport.isFitted { canvas.actualSize(backing, at: point(event)) } else { canvas.fit() }
        }
    }
}

/// The box over the photo. Faint corners while nobody is at it, clear ones and its name under the pointer; the photo around
/// it is darkened while a new one is drawn.
struct DeskBoxMarks: View {
    @ObservedObject var canvas: DeskCanvas
    /// In the photo's pixels, as the reading says.
    let box: CGRect?
    /// Being read just now.
    let isRead: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let ink = Color.white
    /// A new box, from the first movement to letting go.
    private var isNew: Bool { canvas.isDrawing && canvas.draft != nil }
    private var isClear: Bool { (canvas.isHovered && !canvas.isDrawing) || canvas.draft != nil }
    private var title: String { isNew ? L("松开后识别") : isRead && canvas.draft != nil ? L("正在识别…") : L("识别的位置") }
    var body: some View {
        let shown = canvas.draft ?? box
        ZStack(alignment: .topLeading) {
            if let shown, canvas.viewport.isReady {
                let rect = canvas.viewport.view(shown)
                if isNew {
                    Path { $0.addRect(CGRect(origin: .zero, size: canvas.viewport.viewSize)); $0.addRect(rect) }.fill(.black.opacity(0.38), style: FillStyle(eoFill: true))
                    Path(rect).stroke(AtlasStyle.Palette.blue, lineWidth: 2)
                } else {
                    if case .corner = canvas.held, canvas.draft != nil { Path(rect).stroke(Self.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
                    ForEach(DeskBox.Corner.allCases, id: \.self) { corner in
                        let mark = Self.mark(corner, of: rect), isActive = (canvas.held ?? canvas.pointed) == .corner(corner)
                        mark.stroke(.black.opacity(0.4), style: StrokeStyle(lineWidth: isActive ? 5 : 4, lineCap: .round, lineJoin: .round))
                        mark.stroke(isActive ? AtlasStyle.Palette.blue : Self.ink, style: StrokeStyle(lineWidth: isActive ? 3 : 2, lineCap: .round, lineJoin: .round))
                    }
                    .opacity(isClear ? 1 : 0.4)
                }
                let place = DeskBox.name(canvas.nameSize, of: rect, in: canvas.viewport.viewSize)
                name(isActive: isNew || (canvas.held ?? canvas.pointed) == .name)
                    .offset(x: place?.minX ?? 0, y: place?.minY ?? 0).opacity(isClear && place != nil ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: isClear)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func name(isActive: Bool) -> some View {
        Text(title).font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(.white).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(isActive ? AtlasStyle.Palette.blue : .clear, in: .rect(cornerRadius: AtlasStyle.Radius.tag))
            .atlasPhotoGlass(.rect(cornerRadius: AtlasStyle.Radius.tag))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { canvas.nameSize = $0 }
    }
    private static func mark(_ corner: DeskBox.Corner, of box: CGRect) -> Path {
        let point = corner.point(of: box), long = min(24, min(box.width, box.height) / 3), way = corner.inward
        return Path { $0.move(to: CGPoint(x: point.x + way.dx * long, y: point.y)); $0.addLine(to: point); $0.addLine(to: CGPoint(x: point.x, y: point.y + way.dy * long)) }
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
