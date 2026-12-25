import AppKit
import NatureAtlasCore
import SwiftUI

/// The works wall's photos taken out with the pointer: dropped on Finder, a message or a mail they are copies, under the
/// names they were exported with. What is dragged is a copy already, so whatever takes it cannot change, move or delete
/// the library's own file; on the same disk it takes no room and no time. Pressed on a photo that is chosen, all the
/// chosen ones go; on another, only that one.
struct WallDragOut: NSViewRepresentable {
    let model: AppModel
    let places: SquarePlaces
    let scroller: WallScroller
    func makeCoordinator() -> PhotoDragOut { PhotoDragOut() }
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.isHidden = true; context.coordinator.watch(); return view }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.model = model; context.coordinator.places = places; context.coordinator.scroller = scroller }
    static func dismantleNSView(_ view: NSView, coordinator: PhotoDragOut) { coordinator.stop() }
}

@MainActor final class PhotoDragOut: NSObject, NSDraggingSource {
    weak var model: AppModel?
    var places: SquarePlaces?
    var scroller: WallScroller?
    /// Photos of the wall are being dragged.
    private(set) static var dragging = false
    private var monitor: Any?
    private var pressed: (photo: UUID, point: NSPoint, ids: [UUID])?
    /// Where the pressed photos are, asked for at the press so that a drag begins at once.
    private var files: [PhotoDragFile]?
    private var asking: Task<Void, Never>?

    func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.take(event) ?? false } ? nil : event
        }
    }
    func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; release() }
    private func release() { pressed = nil; files = nil; asking?.cancel(); asking = nil }

    /// Whether the event was the drag's own.
    private func take(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            release()
            guard let model, let wall = scroller?.scrollView, event.window === wall.window, wall.window?.attachedSheet == nil, !model.isViewingPhoto,
                  let photo = photo(at: event, in: wall) else { return false }
            let chosen = model.activeSelectedPhotoIDs
            let ids = chosen.contains(photo) ? model.activePhotos.map(\.id).filter(chosen.contains) : [photo]
            pressed = (photo, event.locationInWindow, ids)
            asking = Task { [weak self] in
                guard let library = try? await model.workspace.library() else { return }
                var found: [PhotoDragFile] = []
                for id in ids {
                    guard !Task.isCancelled else { return }
                    guard let url = try? await library.originalPhotoURL(id: id), let photo = model.activePhotos.first(where: { $0.id == id }) else { continue }
                    found.append(PhotoDragFile(id: id, url: url, name: photo.fields.originalFilename))
                }
                if !Task.isCancelled { self?.files = found }
            }
            return false
        case .leftMouseDragged:
            guard let pressed, let files, !files.isEmpty, let wall = scroller?.scrollView,
                  hypot(event.locationInWindow.x - pressed.point.x, event.locationInWindow.y - pressed.point.y) > 5 else { return false }
            release()
            begin(files, pressed.photo, event, wall); return true
        default: release(); return false
        }
    }
    /// The photo under the pointer, not one behind a day's heading that is held at the wall's top.
    private func photo(at event: NSEvent, in wall: NSScrollView) -> UUID? {
        guard let places else { return nil }
        var point = wall.convert(event.locationInWindow, from: nil)
        if !wall.isFlipped { point.y = wall.bounds.height - point.y }
        guard wall.bounds.contains(CGPoint(x: point.x, y: point.y)), point.y > 52 else { return nil }
        return places.photo(at: point)
    }
    private func begin(_ files: [PhotoDragFile], _ pressed: UUID, _ event: NSEvent, _ wall: NSScrollView) {
        guard let model else { return }
        let side = min(140, max(72, places?.side ?? 120)), pointer = wall.convert(event.locationInWindow, from: nil)
        let frame = NSRect(x: pointer.x - side / 2, y: pointer.y - side / 2, width: side, height: side)
        let copies = PhotoDragFile.copies(files, in: PhotoDragFile.folder)
        // The one pressed lies on top.
        let ordered = copies.filter { $0.id == pressed } + copies.filter { $0.id != pressed }
        let items = ordered.enumerated().map { index, copy in
            let item = NSDraggingItem(pasteboardWriter: copy.url as NSURL)
            item.setDraggingFrame(frame, contents: index < 4 ? Self.picture(copy.id, side: side, model: model) : nil)
            return item
        }
        Self.dragging = true
        let session = wall.beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = items.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    /// The square as the wall shows it, a little see-through so that what lies under it can be aimed at.
    private static func picture(_ id: UUID, side: CGFloat, model: AppModel) -> NSImage {
        let kept = StoredPhotoImage.kept(id, side: Int(side * 2), model: model)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: AtlasStyle.Radius.photo, yRadius: AtlasStyle.Radius.photo).addClip()
            guard let kept, kept.size.width > 0, kept.size.height > 0 else { NSColor.gray.withAlphaComponent(0.6).setFill(); rect.fill(); return true }
            let scale = max(rect.width / kept.size.width, rect.height / kept.size.height), size = NSSize(width: kept.size.width * scale, height: kept.size.height * scale)
            kept.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 0.85)
            return true
        }
    }
    /// Copies elsewhere, nothing here. SwiftUI's own drop places do not ask, so the wall looks at `dragging` too: let go
    /// over it, its photos were offered to be added to it.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { DispatchQueue.main.async { Self.dragging = false } }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}

struct PhotoDragFile: Equatable, Sendable {
    let id: UUID
    let url: URL
    let name: String

    static var folder: URL { AtlasCaches.root.appendingPathComponent((Bundle.main.bundleIdentifier ?? "org.natureatlasstudio.mac") + "/Dragged", isDirectory: true) }

    /// A copy of each under its own name, in a folder of its own as two may have the same. The disk shares their contents
    /// with the library's file; where it cannot (another disk, an older format) the file itself is given, which the drag
    /// only lets be copied. Those of yesterday are removed first: a mail may read one well after the drop.
    static func copies(_ files: [PhotoDragFile], in folder: URL, now: Date = Date()) -> [PhotoDragFile] {
        let manager = FileManager.default
        for old in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let made = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, now.timeIntervalSince(made) > 86_400 { try? manager.removeItem(at: old) }
        }
        let drag = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return files.enumerated().map { index, file in
            let place = drag.appendingPathComponent(String(index + 1), isDirectory: true)
            let name = file.name.isEmpty || file.name.contains("/") ? file.url.lastPathComponent : file.name
            let copy = place.appendingPathComponent(name)
            guard (try? manager.createDirectory(at: place, withIntermediateDirectories: true)) != nil,
                  clonefile(file.url.path, copy.path, 0) == 0 else { return file }
            return PhotoDragFile(id: file.id, url: copy, name: name)
        }
    }
}
