import AppKit
import LinnetCore
import SwiftUI

/// AppKit owns scrolling and reuse. Geometry changes never replace the photo data source.
struct NativePhotoGrid: NSViewRepresentable {
    let photos: [Photo]
    @Binding var zoomPosition: Double
    let selectedIDs: Set<UUID>
    let focusedID: UUID?
    var mode: PhotoWallMode = .original
    var horizontalInset: CGFloat = AtlasStyle.pageInset
    var focusRequest: UUID?
    let isActive: () -> Bool
    @Binding var anchorID: UUID?
    let content: (Photo, CGSize) -> AnyView
    let keyAction: (KeyEquivalent, String, EventModifiers, Int) -> Bool
    let selectionAction: (Set<UUID>, UUID?) -> Void
    @Environment(\.atlasRoomChange) private var roomChange

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ScrollView(); scroll.contentView = ClipView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        context.coordinator.roomChange = roomChange?.id
        let collection = CollectionView()
        collection.frame = NSRect(x: 0, y: 0, width: 800, height: 600); collection.autoresizingMask = [.width]
        collection.collectionViewLayout = PhotoWallLayout(); collection.backgroundColors = [.clear]
        collection.isSelectable = false
        collection.register(Item.self, forItemWithIdentifier: NSUserInterfaceItemIdentifier("photo"))
        collection.dataSource = context.coordinator
        collection.keyAction = keyAction
        collection.blankAction = { [weak coordinator = context.coordinator] in coordinator?.parent.selectionAction([], nil) }
        collection.zoomPosition = zoomPosition; collection.mode = mode; collection.horizontalInset = horizontalInset
        collection.layoutAction = { [weak coordinator = context.coordinator] in coordinator?.didLayout() }
        scroll.layoutAction = { [weak coordinator = context.coordinator] size in coordinator?.prepareViewport(size) }
        scroll.documentView = collection
        context.coordinator.collection = collection; context.coordinator.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak coordinator = context.coordinator] _ in
            MainActor.assumeIsolated { coordinator?.publishAnchor() }
        }
        scroll.setAccessibilityLabel(L("成片照片墙，可滚动、选择照片及使用空格预览"))
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator; c.parent = self
        guard let collection = c.collection else { return }
        if let roomChange, c.roomChange != roomChange.id { c.roomChange = roomChange.id; c.beginSlide(to: roomChange) }
        // Everything else about it waits until it stands still; the photos chosen do not.
        if c.slide != nil { collection.keyAction = keyAction; c.refreshVisibleCells(); return }
        collection.keyAction = keyAction
        collection.focusedID = focusedID
        let keys = photos.map { PhotoKey(id: $0.id, revision: $0.metadata.revision) }
        let dataChanged = c.keys != keys
        if dataChanged {
            if !c.hasLaidOut { c.pendingAnchor = anchorID }
            else { c.captureZoomAnchor() }
            c.keys = keys; c.photos = photos
            c.indexByID = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($0.element.id, $0.offset) })
            collection.indexByID = c.indexByID
            collection.itemCount = photos.count
            c.restoring = true
        }
        let scaleChanged = collection.zoomPosition != zoomPosition
        collection.mode = mode
        if collection.horizontalInset != horizontalInset || (scaleChanged && !collection.isMagnifying) {
            c.captureZoomAnchor(); collection.horizontalInset = horizontalInset
            collection.zoomPosition = zoomPosition
        }
        c.prepareViewport(scroll.contentSize)
        let resizingAnchor = c.zoomAnchor
        collection.updateMetrics(width: scroll.contentSize.width, animated: scaleChanged) { [weak c] _ in
            c?.zoomAnchor = resizingAnchor; c?.restoreAnchorIfNeeded()
        }
        if dataChanged { collection.reloadData(); collection.needsLayout = true }
        c.refreshVisibleCells()
        if c.focusRequest != focusRequest {
            c.focusRequest = focusRequest
            if isActive(), collection.window?.attachedSheet == nil { collection.window?.makeFirstResponder(collection) }
        }
        if c.focusedID != focusedID {
            let restoring = c.pendingAnchor != nil
            c.focusedID = focusedID
            if !restoring, let id = focusedID, let index = c.indexByID[id] {
                collection.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestVerticalEdge)
                c.publishAfterLayout = true
            }
        }
        c.scheduleLayoutCompletion()
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.active = false; coordinator.zoomWork?.cancel(); coordinator.collection?.cancelSettlement()
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
        (scroll as? ScrollView)?.layoutAction = nil
        coordinator.collection?.dataSource = nil; coordinator.collection?.layoutAction = nil
        coordinator.collection?.keyAction = nil; coordinator.collection?.blankAction = nil
    }
    struct PhotoKey: Equatable { let id: UUID; let revision: Int64 }
    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource {
        var parent: NativePhotoGrid
        weak var collection: CollectionView?
        weak var scroll: NSScrollView?
        var observer: NSObjectProtocol?
        var photos: [Photo] = []
        var keys: [PhotoKey] = []
        var indexByID: [UUID:Int] = [:]
        var focusedID: UUID?
        var focusRequest: UUID?
        var pendingAnchor: UUID?
        var zoomAnchor: PhotoGridZoomAnchor?
        var gestureAnchor: PhotoGridZoomAnchor?
        var zoomWork: DispatchWorkItem?
        var requestedPosition: Double?
        var gestureColumns = 5
        var hasLaidOut = false
        var active = true
        var restoring = true
        var viewportSize: CGSize?
        var layoutScheduled = false
        var publishAfterLayout = false
        var programmaticScroll = false
        var roomChange: UUID?
        var slide: PhotoGridSlide?
        private var slideCheck: DispatchWorkItem?
        init(_ parent: NativePhotoGrid) { self.parent = parent }
        /// The inspector comes or goes: the photos are laid out once, for the width there will be, and shown larger or smaller until it is.
        func beginSlide(to change: AtlasRoomChange) {
            endSlide()
            guard hasLaidOut, active, let collection, let scroll, let wall = collection.wall, !collection.isMagnifying, pendingAnchor == nil, zoomAnchor == nil else { return }
            let width = scroll.contentSize.width, target = width + change.by, before = wall.geometry
            guard width > 200, target > 200, let was = before.frames.first else { return }
            let visible = scroll.documentVisibleRect, row = before.frames.firstIndex { $0.maxY > visible.minY }
            let anchor = visible.minY < 1 ? nil : row.map { ($0, (visible.minY - before.frames[$0].minY) / max(1, was.height)) }
            collection.cancelSettlement()
            collection.horizontalInset = change.inset; collection.updateMetrics(width: target, fits: target)
            guard let first = wall.geometry.frames.first else { return }
            slide = PhotoGridSlide(from: .init(width: width, side: was.width, inset: was.minX), to: .init(width: target, side: first.width, inset: first.minX), margin: first.minY, anchor: anchor)
            (scroll.contentView as? ClipView)?.isFree = true
            scroll.allowsMagnification = true; scroll.minMagnification = 0.2; scroll.maxMagnification = 5
            followSlide()
        }
        private func top(_ index: Int) -> CGFloat {
            guard let frames = collection?.wall?.geometry.frames, frames.indices.contains(index) else { return 0 }
            return frames[index].minY
        }
        func followSlide() {
            guard let slide, let scroll else { return }
            let width = scroll.contentSize.width
            guard abs(width - slide.to.width) > 0.5 else { endSlide(); return }
            // Come to rest at another width than it was told of, it is there all the same.
            slideCheck?.cancel(); let check = DispatchWorkItem { [weak self] in self?.endSlide() }; slideCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: check)
            programmaticScroll = true
            scroll.magnification = slide.scale(at: width)
            scroll.contentView.setBoundsOrigin(slide.origin(at: width, top: top))
            scroll.reflectScrolledClipView(scroll.contentView)
            programmaticScroll = false
        }
        func endSlide() {
            guard let slide, let scroll, let collection else { return }
            self.slide = nil; slideCheck?.cancel(); slideCheck = nil
            programmaticScroll = true
            scroll.magnification = 1; scroll.allowsMagnification = false; (scroll.contentView as? ClipView)?.isFree = false
            viewportSize = scroll.contentSize
            collection.updateMetrics(width: scroll.contentSize.width); collection.fitDocumentToLayout()
            let y = slide.origin(at: slide.to.width, top: top).y
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(max(0, y), max(0, collection.frame.height - scroll.contentSize.height))))
            scroll.reflectScrolledClipView(scroll.contentView)
            programmaticScroll = false; publishAfterLayout = true; scheduleLayoutCompletion()
        }
        func captureZoomAnchor(at point: CGPoint? = nil) {
            guard zoomAnchor == nil, let collection, let scroll else { return }
            let visible = scroll.documentVisibleRect
            let target = point ?? CGPoint(x: visible.midX, y: visible.minY + min(80, visible.height / 3))
            let attributes = collection.collectionViewLayout?.layoutAttributesForElements(in: visible) ?? []
            guard let nearest = attributes.min(by: { $0.frame.distanceSquared(to: target) < $1.frame.distanceSquared(to: target) }),
                  let index = nearest.indexPath?.item, photos.indices.contains(index) else { return }
            zoomAnchor = PhotoGridZoomAnchor(id: photos[index].id, item: nearest.frame, point: target, viewport: visible)
            pendingAnchor = nil
        }
        func magnify(_ amount: CGFloat, at point: CGPoint) {
            guard active, parent.isActive(), amount.isFinite, let collection, let scroll else { return }
            if !collection.isMagnifying {
                collection.cancelSettlement()
                captureZoomAnchor(at: point); gestureAnchor = zoomAnchor
                requestedPosition = PhotoGridDensity.clamp(parent.zoomPosition)
                gestureColumns = collection.wall?.geometry.columns ?? PhotoGridDensity.columns(for: parent.zoomPosition)
                collection.isMagnifying = true
            }
            requestedPosition = PhotoGridDensity.magnified(position: requestedPosition ?? parent.zoomPosition,
                amount: Double(amount), width: scroll.contentSize.width, inset: collection.horizontalInset)
            guard zoomWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.flushMagnification() }
            zoomWork = work
            // Coalesce input to a display-sized interval, not a new animation for every event.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60, execute: work)
        }
        func flushMagnification() {
            zoomWork?.cancel(); zoomWork = nil
            guard active, let collection, let scroll, let position = requestedPosition,
                  collection.isMagnifying, let wall = collection.wall else { return }
            let side = PhotoGridDensity.side(position: position, width: scroll.contentSize.width, inset: collection.horizontalInset)
            var xOffset: CGFloat = 0
            if let anchor = gestureAnchor, let index = indexByID[anchor.id] {
                let x = collection.horizontalInset + CGFloat(index % gestureColumns) * (side + PhotoWallGeometry.gap)
                xOffset = anchor.viewportX - x - anchor.fractionX * side
            }
            zoomAnchor = gestureAnchor
            collection.zoomPosition = position
            wall.presentGesture(PhotoWallGeometry(itemCount: photos.count, width: scroll.contentSize.width,
                columns: gestureColumns, horizontalInset: collection.horizontalInset, cellSide: side, horizontalTranslation: xOffset))
            collection.fitDocumentToLayout(); collection.needsLayout = true
            collection.layoutSubtreeIfNeeded(); restoreAnchorIfNeeded()
            if parent.zoomPosition != position { parent.zoomPosition = position }
            refreshVisibleCells()
        }
        func finishMagnifying(at point: CGPoint) {
            guard let collection, let scroll, collection.isMagnifying else { return }
            flushMagnification()
            let position = PhotoGridDensity.snapped(requestedPosition ?? parent.zoomPosition)
            collection.isMagnifying = false
            collection.zoomPosition = position
            zoomAnchor = gestureAnchor
            let settlingAnchor = zoomAnchor
            collection.updateMetrics(width: scroll.contentSize.width, animated: true) { [weak self] _ in
                self?.zoomAnchor = settlingAnchor; self?.restoreAnchorIfNeeded()
            }
            // Persist the final stop once; a later endGesture event is a no-op.
            if parent.zoomPosition != position { parent.zoomPosition = position }
            gestureAnchor = nil; requestedPosition = nil
            scheduleLayoutCompletion()
        }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { photos.count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier("photo"), for: path) as! Item
            configure(item, at: path.item); return item
        }
        func configure(_ item: Item, at index: Int) {
            guard photos.indices.contains(index), let collection else { return }
            let photo = photos[index], size = collection.wall?.itemSize(at: index) ?? CGSize(width: 220, height: 160)
            let pixels = PhotoThumbnailResolution.bucket(for: Int(ceil(max(size.width,size.height) * (collection.window?.backingScaleFactor ?? 2))))
            let stamp = "\(photo.id):\(photo.metadata.revision):\(parent.selectedIDs.contains(photo.id)):\(parent.mode.rawValue):\(pixels)"
            guard item.stamp != stamp else { return }
            item.stamp = stamp; item.configure(parent.content(photo, size))
        }
        func refreshVisibleCells() {
            guard let collection else { return }
            for item in collection.visibleItems() {
                guard let path = collection.indexPath(for: item), let item = item as? Item else { continue }
                configure(item, at: path.item)
            }
        }
        func didLayout() {
            refreshVisibleCells()
            if pendingAnchor != nil || zoomAnchor != nil { scheduleLayoutCompletion() }
            if pendingAnchor == nil && zoomAnchor == nil { restoring = false }
        }
        func prepareViewport(_ size: CGSize) {
            guard slide == nil else { followSlide(); return }
            guard size.width > 1, size.height > 1, viewportSize != size else { return }
            if let previous = viewportSize, abs(previous.width - size.width) > 0.5 {
                if collection?.isMagnifying == true { finishMagnifying(at: .zero) }
                collection?.cancelSettlement()
            }
            if hasLaidOut { captureZoomAnchor() } else { pendingAnchor = parent.anchorID }; viewportSize = size; restoring = true
            collection?.needsLayout = true
            scheduleLayoutCompletion()
        }
        func scheduleLayoutCompletion(attempt: Int = 0) {
            guard !layoutScheduled else { return }
            layoutScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard self.active, let collection = self.collection, collection.window != nil else { self.layoutScheduled = false; return }
                collection.layoutSubtreeIfNeeded()
                // Restore after layout returns so AppKit can recycle cells for the new visible rect.
                self.restoreAnchorIfNeeded()
                self.layoutScheduled = false
                if self.pendingAnchor != nil || self.zoomAnchor != nil, attempt < 3 { self.scheduleLayoutCompletion(attempt: attempt + 1) }
                else if self.publishAfterLayout { self.publishAfterLayout = false; self.publishAnchor() }
            }
        }
        func restoreAnchorIfNeeded(animated: Bool = false) {
            guard active, let collection, collection.window != nil, let scroll, scroll.contentSize.height > 1 else { return }
            hasLaidOut = true
            if let anchor = zoomAnchor {
                guard let index = indexByID[anchor.id],
                      let frame = collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { zoomAnchor = nil; return }
                if let height = collection.collectionViewLayout?.collectionViewContentSize.height, collection.frame.height < height - 1 {
                    collection.setFrameSize(NSSize(width: collection.frame.width, height: height)); collection.needsLayout = true; return
                }
                programmaticScroll = true
                let y = anchor.origin(for: frame, viewportHeight: scroll.contentSize.height, contentHeight: collection.bounds.height)
                if animated { scroll.contentView.animator().setBoundsOrigin(CGPoint(x: 0, y: y)) }
                else { scroll.contentView.scroll(to: CGPoint(x: 0, y: y)) }; scroll.reflectScrolledClipView(scroll.contentView)
                programmaticScroll = false; zoomAnchor = nil; pendingAnchor = nil; publishAfterLayout = true
                return
            }
            guard let id = pendingAnchor, let index = indexByID[id] else { pendingAnchor = nil; return }
            let path = IndexPath(item: index, section: 0)
            guard collection.collectionViewLayout?.layoutAttributesForItem(at: path) != nil else { return }
            if let height = collection.collectionViewLayout?.collectionViewContentSize.height,
               collection.bounds.height < height - 1 {
                collection.setFrameSize(NSSize(width: collection.bounds.width, height: height))
                collection.needsLayout = true
                return
            }
            // The anchor's row goes where the first row sits when the grid opens (its top margin kept): scrolling the
            // item flush to the top dropped that margin, so the whole grid slid up 12 points on every return.
            programmaticScroll = true
            let margin = collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame.minY ?? 0
            let frame = collection.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame ?? .zero
            let limit = max(0, collection.bounds.height - scroll.contentSize.height)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(limit, max(0, frame.minY - margin))))
            scroll.reflectScrolledClipView(scroll.contentView)
            programmaticScroll = false
            pendingAnchor = nil
            collection.needsLayout = true
        }
        func publishAnchor() {
            guard active, parent.isActive(), !programmaticScroll, pendingAnchor == nil, zoomAnchor == nil, let collection, collection.window != nil, let scroll,
                  let viewportSize, abs(viewportSize.width - scroll.contentSize.width) < 0.5,
                  abs(viewportSize.height - scroll.contentSize.height) < 0.5 else { return }
            let visible = scroll.documentVisibleRect
            // Bounds notifications precede item reuse. Query layout geometry rather
            // than the old visible-item cache, which still describes the previous rows.
            let candidates = collection.collectionViewLayout?.layoutAttributesForElements(in: visible).filter {
                $0.representedElementCategory == .item && $0.frame.maxY > visible.minY + 1 && $0.frame.minY < visible.maxY - 1
            } ?? []
            guard let index = candidates.compactMap({ $0.indexPath?.item }).min(), photos.indices.contains(index) else { return }
            let id = photos[index].id
            if parent.anchorID != id { parent.anchorID = id }
        }
    }
    @MainActor final class Item: NSCollectionViewItem {
        var stamp: String?
        private var hosting: NSHostingView<AnyView>?
        override func loadView() { view = NSView() }
        override func prepareForReuse() { super.prepareForReuse(); stamp = nil }
        func configure(_ content: AnyView) {
            let content = AnyView(content.atlasInterfaceTypesetting())
            if let hosting { hosting.rootView = content }
            else {
                let hosted = NSHostingView(rootView: content); hosting = hosted
                hosted.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(hosted)
                NSLayoutConstraint.activate([hosted.leadingAnchor.constraint(equalTo: view.leadingAnchor), hosted.trailingAnchor.constraint(equalTo: view.trailingAnchor), hosted.topAnchor.constraint(equalTo: view.topAnchor), hosted.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
            }
        }
    }
    @MainActor final class CollectionView: NSCollectionView {
        var zoomPosition = PhotoGridDensity.defaultPosition
        var mode: PhotoWallMode = .original
        var itemCount = 0
        var horizontalInset = AtlasStyle.pageInset
        var focusedID: UUID?
        var indexByID: [UUID:Int] = [:]
        var keyAction: ((KeyEquivalent, String, EventModifiers, Int) -> Bool)?
        var layoutAction: (() -> Void)?
        var blankAction: (() -> Void)?
        var isMagnifying = false
        private var settlement: Timer?
        private(set) var isSettling = false
        var wall: PhotoWallLayout? { collectionViewLayout as? PhotoWallLayout }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }
        func fitDocumentToLayout(width: CGFloat? = nil) {
            guard let wall else { return }
            let width = width ?? enclosingScrollView?.contentSize.width ?? wall.geometry.contentSize.width
            let height = max(enclosingScrollView?.contentSize.height ?? 0, wall.geometry.contentSize.height)
            if abs(frame.width - width) > 0.01 || abs(frame.height - height) > 0.01 {
                setFrameSize(NSSize(width: width, height: height))
            }
        }
        func cancelSettlement() {
            settlement?.invalidate(); settlement = nil; isSettling = false
        }
        func updateMetrics(width: CGFloat, animated: Bool = false, fits: CGFloat? = nil, alongside: (@MainActor @Sendable (Bool) -> Void)? = nil) {
            guard width > 1, let wall, !isMagnifying else { return }
            if isSettling && !animated && abs(wall.geometry.contentSize.width - width) < 0.01 && wall.geometry.frames.count == itemCount { return }
            let columns = PhotoGridDensity.columns(for: zoomPosition)
            guard wall.needsConfiguration(itemCount: itemCount, viewportWidth: width, columns: columns, horizontalInset: horizontalInset) else { return }
            let from = wall.geometry
            let target = PhotoWallGeometry(itemCount: itemCount, width: width, columns: columns, horizontalInset: horizontalInset)
            cancelSettlement()
            let animate = animated && window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && from.frames.count == target.frames.count && from.frames != target.frames
            let finish: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                self.cancelSettlement()
                wall.configure(itemCount: self.itemCount, viewportWidth: width, columns: columns, horizontalInset: self.horizontalInset)
                wall.prepare(); self.fitDocumentToLayout(width: fits); self.needsLayout = true; self.layoutSubtreeIfNeeded()
                alongside?(false)
            }
            guard animate else { finish(); return }
            isSettling = true
            let started = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let elapsed = (ProcessInfo.processInfo.systemUptime - started) / 0.18
                    guard elapsed < 1 else { finish(); return }
                    let t = CGFloat(max(0, elapsed)), eased = t * t * (3 - 2 * t)
                    wall.presentGesture(PhotoWallGeometry.transition(from: from, to: target, progress: eased))
                    self.fitDocumentToLayout(); self.needsLayout = true; self.layoutSubtreeIfNeeded()
                    // Geometry and scroll origin share this clock, preserving the photo anchor.
                    alongside?(false)
                }
            }
            settlement = timer; RunLoop.main.add(timer, forMode: .common)
        }
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if wall?.geometry.indices(in: CGRect(x: point.x, y: point.y, width: 1, height: 1)).isEmpty != false {
                window?.makeFirstResponder(self); blankAction?()
            } else { super.mouseDown(with: event) }
        }
        override func layout() { super.layout(); layoutAction?() }
        override func keyDown(with event: NSEvent) {
            let key: KeyEquivalent
            switch event.keyCode { case 123: key = .leftArrow; case 124: key = .rightArrow; case 125: key = .downArrow; case 126: key = .upArrow; case 49: key = .space; case 36: key = .return; case 53: key = .escape; default: key = KeyEquivalent(event.charactersIgnoringModifiers?.first ?? "\0") }
            var modifiers: EventModifiers = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            var distance = 1
            if key == .upArrow || key == .downArrow, let id = focusedID, let index = indexByID[id] {
                guard let neighbor = wall?.geometry.verticalNeighbor(from: index, direction: key == .upArrow ? -1 : 1) else { return }
                distance = abs(neighbor - index)
            }
            if keyAction?(key, event.charactersIgnoringModifiers ?? "", modifiers, distance) != true { super.keyDown(with: event) }
        }
    }
    @MainActor final class ScrollView: NSScrollView {
        var layoutAction: ((CGSize) -> Void)?
        override func layout() {
            super.layout(); layoutAction?(contentSize)
            // While the grid is on its way to a width it is laid out for that one already.
            guard !allowsMagnification else { return }
            (documentView as? CollectionView)?.updateMetrics(width: contentSize.width)
        }
    }
    /// Lets the photos stand where they are to be seen while they are shown larger or smaller, a little past their own edges too.
    @MainActor final class ClipView: NSClipView {
        var isFree = false
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect { isFree ? proposed : super.constrainBoundsRect(proposed) }
    }
}

/// The photos on their way from one width to another, laid out for the last: how much larger they are shown at a width in between, and where.
/// At either end every photo is where it is when they stand still.
struct PhotoGridSlide {
    struct Look { let width: CGFloat, side: CGFloat, inset: CGFloat }
    let from: Look, to: Look
    /// Above the first row.
    let margin: CGFloat
    /// The row at the top and how much of it is scrolled past; nil at the very top, where it stays.
    let anchor: (index: Int, past: CGFloat)?
    private func between(_ a: CGFloat, _ b: CGFloat, at width: CGFloat) -> CGFloat { a + (b - a) * (width - from.width) / (to.width - from.width) }
    /// By the step from one photo to the next: by the photos alone the gaps, larger too, pushed those further on out of their places.
    func scale(at width: CGFloat) -> CGFloat { max(0.2, (between(from.side, to.side, at: width) + PhotoWallGeometry.gap) / (to.side + PhotoWallGeometry.gap)) }
    /// The point of the photos at the top left of what is seen. The margins beside and above them do not grow with the photos.
    func origin(at width: CGFloat, top: (Int) -> CGFloat) -> CGPoint {
        let scale = scale(at: width)
        return CGPoint(x: to.inset - between(from.inset, to.inset, at: width) / scale, y: anchor.map { top($0.index) + $0.past * to.side } ?? margin * (1 - 1 / scale))
    }
}
struct PhotoGridZoomAnchor {
    let id: UUID
    let fraction: CGFloat
    let fractionX: CGFloat
    let viewportX: CGFloat
    let viewportY: CGFloat
    init(id: UUID, item: CGRect, point: CGPoint, viewport: CGRect) {
        self.id = id; fraction = min(1, max(0, (point.y - item.minY) / max(1, item.height)))
        fractionX = min(1, max(0, (point.x - item.minX) / max(1, item.width)))
        viewportX = point.x - viewport.minX
        viewportY = point.y - viewport.minY
    }
    func origin(for item: CGRect, viewportHeight: CGFloat, contentHeight: CGFloat) -> CGFloat {
        min(max(0, item.minY + fraction * item.height - viewportY), max(0, contentHeight - viewportHeight))
    }
}
enum PhotoGridDensity {
    static let positions = 0.0...3.0
    static let stops = [9, 7, 5, 3]
    static let defaultPosition = 2.0
    static func clamp(_ position: Double) -> Double { min(3, max(0, position.isFinite ? position : defaultPosition)) }
    static func snapped(_ position: Double) -> Double { clamp(position).rounded() }
    static func columns(for position: Double) -> Int { stops[Int(snapped(position))] }
    static func side(position: Double, width: CGFloat, inset: CGFloat) -> CGFloat {
        let position = clamp(position), lower = Int(floor(position)), upper = min(3, lower + 1)
        let a = packedSide(columns: stops[lower], width: width, inset: inset)
        let b = packedSide(columns: stops[upper], width: width, inset: inset)
        return exp(log(a) + (log(b) - log(a)) * CGFloat(position - Double(lower)))
    }
    private static func packedSide(columns: Int, width: CGFloat, inset: CGFloat) -> CGFloat {
        let available = max(1, width - max(0, inset) * 2)
        let spacing = min(PhotoWallGeometry.gap, available / CGFloat(columns * 2))
        return max(0.01, (available - CGFloat(columns - 1) * spacing) / CGFloat(columns))
    }
    static func magnified(position: Double, amount: Double, width: CGFloat, inset: CGFloat) -> Double {
        guard amount.isFinite else { return clamp(position) }
        let target = side(position: position, width: width, inset: inset) * CGFloat(max(0.01, 1 + amount))
        let sizes = stops.map { packedSide(columns: $0, width: width, inset: inset) }
        guard target > sizes[0] else { return 0 }
        guard target < sizes[3] else { return 3 }
        for index in 0..<3 where target <= sizes[index + 1] {
            return Double(index) + Double((log(target) - log(sizes[index])) / (log(sizes[index + 1]) - log(sizes[index])))
        }
        return 3
    }
}
private extension CGRect {
    func distanceSquared(to point: CGPoint) -> CGFloat {
        let x = max(minX - point.x, 0, point.x - maxX), y = max(minY - point.y, 0, point.y - maxY)
        return x * x + y * y
    }
}
