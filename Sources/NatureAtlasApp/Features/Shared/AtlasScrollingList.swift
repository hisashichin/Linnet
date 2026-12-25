import NatureAtlasCore
import SwiftUI

/// A list that scrolls inside a fixed height. Until its end is in view the bottom fades out and a small line says how many
/// rows are still below: macOS hides scroll bars until one scrolls, so the list would otherwise look complete.
struct AtlasScrollingList<Content: View>: View {
    /// A row with the gap after it, for counting what is below.
    var rowHeight: CGFloat = 34
    /// How many rows there are, where their height depends on what they say; `rowHeight` is not used then.
    var count: Int? = nil
    var unit = L("项")
    /// Where several stand side by side: how many are not fully above a height, in a list this wide.
    var hiddenUnder: ((_ edge: CGFloat, _ width: CGFloat) -> Int)? = nil
    @ViewBuilder let content: () -> Content
    @State private var below = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var fade: CGFloat { 28 }
    private static var line: CGFloat { 24 }

    var body: some View {
        ScrollView { VStack(spacing: 0) { content() } }
            .scrollIndicators(.automatic).scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Int.self) { [rowHeight, count, hiddenUnder] geometry in
                let height = geometry.contentSize.height
                if let hiddenUnder { return height - geometry.visibleRect.maxY > 1 ? max(1, hiddenUnder(geometry.visibleRect.maxY - Self.line, geometry.contentSize.width)) : 0 }
                return Self.rows(hidden: height - geometry.visibleRect.maxY, rowHeight: count.map { max(1, height / CGFloat(max(1, $0))) } ?? rowHeight)
            } action: { below = $1 }
            // Faded by a mask rather than painted over, so it reads the same on a card and in a menu.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: below > 0 ? Self.fade : 0)
                    Color.clear.frame(height: below > 0 ? Self.line : 0)
                }
            }
            .overlay(alignment: .bottom) {
                if below > 0 {
                    HStack(spacing: 5) {
                        AtlasIcon(symbol: "chevron.down", size: 10)
                        Text(L("向下滚动查看其余 \(below) \(unit)")).monospacedDigit()
                    }
                    .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft)
                    .frame(maxWidth: .infinity).frame(height: Self.line).allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: below > 0)
    }
    /// How many rows are below the visible part, the one under the line that says so among them; a sliver of a point is the end.
    static func rows(hidden: CGFloat, rowHeight: CGFloat) -> Int { hidden > 1 ? max(1, Int(((hidden + line) / rowHeight).rounded(.up))) : 0 }
}

/// The rows of a menu that may be many: as tall as they are up to `limit` (and never past the window's screen), then a
/// scrolling list.
struct AtlasMenuList<Content: View>: View {
    var rowHeight: CGFloat = AtlasPopoverStyle.rowHeight + AtlasChoiceMenuMetrics.rowSpacing
    var limit: CGFloat = 340
    var unit = L("项")
    @ViewBuilder let content: () -> Content
    @Environment(\.atlasFloatingMaximumHeight) private var maximum
    var body: some View {
        FittingHeight(limit: max(rowHeight * 2, min(limit, maximum - AtlasPopoverStyle.inset * 2))) { AtlasScrollingList(rowHeight: rowHeight, unit: unit, content: content) }
    }
}

/// Its one view as high as it would like to be, up to a limit.
struct FittingHeight: Layout {
    let limit: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let wanted = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? wanted.width, height: min(wanted.height, limit))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Views side by side that go on to the next line where the width ends.
struct AtlasWrap: Layout {
    var spacing: CGFloat = 6
    private func lines(_ width: CGFloat, _ subviews: Subviews) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            places.append(CGPoint(x: x, y: y)); x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return (places, CGSize(width: min(widest, width), height: y + line))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lines(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, lines(bounds.width, subviews).places) {
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
