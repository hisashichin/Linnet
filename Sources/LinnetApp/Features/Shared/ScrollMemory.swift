import AppKit
import SwiftUI

/// Pages are built again each time they are opened, so their scrolling areas would start at the top. This keeps, per
/// page, how far each of its scrolling areas was scrolled (kept as they scroll, and once more as the page is left) and
/// scrolls them back when the page is built again. The page is hidden from its first frame until they are back, so
/// neither the top nor a jump shows. A page passes a context (the open outing, the open species): positions are put back
/// only for the same one. Areas are found again by where they sit on the page, not by how many there are, so a small
/// extra one (a menu, a chip row) does not lose the others. The photo wall keeps its own place by photo.
@MainActor enum ScrollMemory {
    struct Area { let frame: CGRect; let offset: CGFloat }
    struct Entry { let context: String; var areas: [Area] }
    static var saved: [String: Entry] = [:]
    /// The page on screen. While pages change, the old page is still there for a moment and the new one's areas sit
    /// where its were: only the page on screen keeps positions, or the old page took the new one's as its own.
    fileprivate static weak var current: AnyObject?
    /// Before a page goes: one that was never scrolled had not been kept, and was taken for one without a place when it came back.
    static func keep() { (current as? ScrollMemoryProbe.Probe)?.save() }
    static func needsRestore(_ page: String, _ context: String) -> Bool {
        guard let entry = saved[page], entry.context == context else { return false }
        return entry.areas.contains { $0.offset > 1 }
    }
}

extension View {
    func atlasRemembersScroll(page: String, context: String) -> some View { modifier(RemembersScroll(page: page, context: context)) }
}

private struct RemembersScroll: ViewModifier {
    let page: String
    let context: String
    @State private var hidden: Bool
    init(page: String, context: String) {
        self.page = page; self.context = context
        _hidden = State(initialValue: ScrollMemory.needsRestore(page, context))
    }
    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .background { ScrollMemoryProbe(page: page, context: context, done: { hidden = false }).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private struct ScrollMemoryProbe: NSViewRepresentable {
    let page: String
    let context: String
    let done: () -> Void
    func makeNSView(context: Context) -> Probe { let view = Probe(); view.page = page; view.key = self.context; view.done = done; return view }
    func updateNSView(_ view: Probe, context: Context) {
        view.done = done; view.page = page
        // The context changed on the page itself (another outing opened): its positions start afresh.
        if view.key != self.context { view.key = self.context; view.finish() }
    }

    final class Probe: NSView {
        var page = ""
        var key = ""
        var done: () -> Void = {}
        private var observer: NSObjectProtocol?
        private var pendingSave = false
        private var restoring = false
        private var attempt = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, window != nil, ScrollMemory.current === self { save() }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            guard window != nil else { return }
            ScrollMemory.current = self
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] note in
                nonisolated(unsafe) let clip = note.object as? NSClipView
                MainActor.assumeIsolated { self?.scrolled(clip) }
            }
            attempt = 0
            restoring = ScrollMemory.needsRestore(page, key)
            if restoring { DispatchQueue.main.async { [weak self] in self?.restore() } } else { done() }
        }

        private var area: CGRect { convert(bounds, to: nil).insetBy(dx: -2, dy: -2) }
        private func scrollViews() -> [(NSScrollView, CGRect)] {
            guard let window, let root = window.contentView else { return [] }
            let area = self.area
            var found: [(NSScrollView, CGRect)] = []
            func walk(_ view: NSView) {
                if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor {
                    let frame = scroll.convert(scroll.bounds, to: nil)
                    // A list that scrolls inside the page's own scrolling (统计's unfolded lists) counts too.
                    if area.contains(frame), frame.height > 60, frame.width > 120 { found.append((scroll, frame)) }
                }
                view.subviews.forEach(walk)
            }
            walk(root)
            return found
        }
        private static func offset(_ scroll: NSScrollView) -> CGFloat {
            guard let document = scroll.documentView else { return 0 }
            let visible = scroll.documentVisibleRect
            return max(0, document.isFlipped ? visible.minY : document.frame.height - visible.maxY)
        }

        private func scrolled(_ clip: NSClipView?) {
            // The atlas stays under a species' page whose own list came and went.
            if ScrollMemory.current == nil { ScrollMemory.current = self }
            guard !restoring, ScrollMemory.current === self, let clip, let scroll = clip.enclosingScrollView, let window, scroll.window === window else { return }
            guard area.contains(scroll.convert(scroll.bounds, to: nil)), !pendingSave else { return }
            pendingSave = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.pendingSave = false; self?.save() }
        }
        fileprivate func save() {
            guard !restoring, ScrollMemory.current === self else { return }
            let views = scrollViews()
            guard !views.isEmpty else { return }
            ScrollMemory.saved[page] = .init(context: key, areas: views.map { .init(frame: $0.1, offset: Self.offset($0.0)) })
        }

        func finish() {
            guard restoring else { return }
            restoring = false
            done()
        }

        /// Each kept area goes to the scroll view nearest where it was; a lazy list that is not yet long enough is taken
        /// to its end so it builds more, for up to a second and a half.
        private func restore() {
            guard restoring, window != nil, let entry = ScrollMemory.saved[page], entry.context == key else { finish(); return }
            attempt += 1
            var views = scrollViews(), pending = false
            for area in entry.areas where area.offset > 1 {
                guard let index = views.indices.min(by: { distance(views[$0].1, area.frame) < distance(views[$1].1, area.frame) }),
                      distance(views[index].1, area.frame) < 80 else { pending = true; continue }
                let scroll = views.remove(at: index).0
                guard let document = scroll.documentView else { continue }
                let clip = scroll.contentView, room = max(0, document.frame.height - clip.bounds.height)
                let target = min(area.offset, room)
                if room + 1 < area.offset { pending = true }
                let y = document.isFlipped ? target : room - target
                if abs(clip.bounds.minY - y) > 0.5 { clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y)); scroll.reflectScrolledClipView(clip) }
            }
            if pending, attempt < 50 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.restore() } }
            else { finish() }
        }
        private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat { abs(a.minX - b.minX) + abs(a.maxY - b.maxY) + abs(a.width - b.width) / 2 }
    }
}

