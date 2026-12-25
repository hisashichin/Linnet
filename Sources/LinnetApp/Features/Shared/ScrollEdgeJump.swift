import AppKit
import SwiftUI

/// Home / End and ⌘↑ / ⌘↓ take a long page to its top or bottom, as in Finder. The keys act on the scrolling area under
/// the pointer, as the trackpad does (出行's list or its outing), or else on the largest one on the page. A lazy page that
/// grows as it is reached is followed once more, so End lands at the real bottom.
@MainActor enum ScrollEdgeJump {
    static func jump(toTop top: Bool) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let content = window.contentView, let frame = content.superview else { return }
        let point = frame.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard let target = scrollView(at: point, in: content) ?? largest(in: content) else { return }
        scroll(target, toTop: top)
        if !top { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { scroll(target, toTop: false) } }
    }

    /// Scrolls the page's largest scrolling area on by `dy` points, back when negative (the photo wall, putting back where
    /// its top photo sat).
    static func nudgeLargest(by dy: CGFloat) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }),
              let content = window.contentView, let target = largest(in: content), let document = target.documentView else { return }
        let clip = target.contentView, end = max(0, document.frame.height - clip.bounds.height)
        let y = min(end, max(0, document.isFlipped ? clip.bounds.minY + dy : clip.bounds.minY - dy))
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y)); target.reflectScrolledClipView(clip)
    }

    private static func scrollsVertically(_ view: NSScrollView) -> Bool {
        guard let document = view.documentView else { return false }
        return document.frame.height > view.contentView.bounds.height + 1
    }
    private static func scrollView(at point: NSPoint, in root: NSView) -> NSScrollView? {
        var view = root.hitTest(point)
        while let current = view {
            if let scroll = current as? NSScrollView, scrollsVertically(scroll) { return scroll }
            view = current.superview
        }
        return nil
    }
    private static func largest(in root: NSView) -> NSScrollView? {
        var best: (NSScrollView, CGFloat)?
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor, scrollsVertically(scroll) {
                let area = scroll.visibleRect.width * scroll.visibleRect.height
                if area > (best?.1 ?? 0) { best = (scroll, area) }
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return best?.0
    }
    private static func scroll(_ view: NSScrollView, toTop top: Bool) {
        guard let document = view.documentView else { return }
        let clip = view.contentView
        let end = max(0, document.frame.height - clip.bounds.height)
        let y: CGFloat = document.isFlipped ? (top ? 0 : end) : (top ? end : 0)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        view.reflectScrolledClipView(clip)
    }
}

extension View {
    /// The four keys, while `enabled`: off where they mean something else (the map's ⌘↑ goes up a level) or where nothing
    /// scrolls (the viewer, the desk).
    func atlasScrollEdgeKeys(enabled: Bool) -> some View {
        background {
            if enabled {
                Group {
                    Button("") { ScrollEdgeJump.jump(toTop: true) }.keyboardShortcut(.upArrow, modifiers: .command)
                    Button("") { ScrollEdgeJump.jump(toTop: false) }.keyboardShortcut(.downArrow, modifiers: .command)
                    Button("") { ScrollEdgeJump.jump(toTop: true) }.keyboardShortcut(.home, modifiers: [])
                    Button("") { ScrollEdgeJump.jump(toTop: false) }.keyboardShortcut(.end, modifiers: [])
                }
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

/// The keys for the page shown: watches 出行 itself, so opening the desk or the map turns them off at once.
struct ScrollEdgeKeys: View {
    @ObservedObject var outings: OutingsModel
    let viewing: Bool
    let onOutings: Bool
    var body: some View {
        Color.clear.atlasScrollEdgeKeys(enabled: !viewing && outings.desk == nil && !(onOutings && outings.browsing == .map))
    }
}
