import AppKit
import SwiftUI

/// What opens in place under a button, one way everywhere: like a drawer, its content standing still behind an edge that
/// moves down, and up again when it closes, with all that lies below moving along the edge. (Content that was simply put in
/// and taken out left the page's layout at once and faded where it stood, so what came up from below was drawn over it.)
/// Closed, it holds nothing.
struct AtlasDrawer<Content: View>: View {
    let open: Bool
    /// The room above the content; part of the drawer, so it opens with it and leaves none when closed.
    var gap: CGFloat = 0
    @ViewBuilder let content: () -> Content
    @State private var built: Bool
    @State private var share: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(open: Bool, gap: CGFloat = 0, @ViewBuilder content: @escaping () -> Content) {
        self.open = open; self.gap = gap; self.content = content
        _built = State(initialValue: open); _share = State(initialValue: open ? 1 : 0)
    }
    var body: some View {
        DrawerLayout(share: share) {
            if built { content().padding(.top, gap).frame(maxWidth: .infinity, alignment: .leading).transition(.identity) }
        }
        .clipShape(DrawerEdge()).allowsHitTesting(open).accessibilityHidden(!open)
        .onChange(of: open) { _, open in
            if open { built = true }
            withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { share = open ? 1 : 0 } completion: {
                // Opened again meanwhile, it stays.
                if share == 0 { built = false }
            }
        }
    }
}
/// As tall as the opened part; the content keeps its full height and its place at the top.
private struct DrawerLayout: Layout {
    var share: CGFloat
    var animatableData: CGFloat { get { share } set { share = newValue } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return CGSize(width: proposal.width ?? 0, height: 0) }
        let full = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: full.width, height: full.height * share)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
/// Cuts above and below only: a plate under the pointer may reach a little past the words at the sides.
private struct DrawerEdge: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -16, dy: 0)) }
}

/// The pictures shown lately, ready before the page is laid out. A card that is built anew (its row moved, the map gave way
/// to the list) shows its picture at once: read again from the start, even from memory, it was grey for a moment first.
@MainActor enum ShownPictures {
    final class Picture { let image: CGImage; let subject: CGRect?; init(_ image: CGImage, subject: CGRect? = nil) { self.image = image; self.subject = subject } }
    private static let kept: NSCache<NSString, Picture> = { let cache = NSCache<NSString, Picture>(); cache.totalCostLimit = 200 << 20; return cache }()
    static func picture(_ key: String) -> Picture? { kept.object(forKey: key as NSString) }
    static func keep(_ image: CGImage, subject: CGRect? = nil, as key: String) {
        kept.setObject(Picture(image, subject: subject), forKey: key as NSString, cost: image.width * image.height * 4)
    }
}
