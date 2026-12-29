import AppKit
import LinnetCore
import SwiftUI

extension View {
    /// The name of a species' page, open on eBird with a click. It looks as it always did; under the pointer it has the ground of whatever can
    /// be clicked and a ↗ after its last word. Without a page of its own on eBird it stays plain text that can be selected.
    @ViewBuilder func speciesNameLink(_ name: String, to page: URL?) -> some View {
        if let page { modifier(SpeciesNameLink(name: name, page: page)) } else { textSelection(.enabled) }
    }
}

private struct SpeciesNameLink: ViewModifier {
    let name: String
    let page: URL
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let arrow: CGFloat = 22, gap: CGFloat = 4
    func body(content: Content) -> some View {
        Link(destination: page) {
            content.textSelection(.disabled).multilineTextAlignment(.leading)
                .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { proxy in
                        // Around the name and the arrow after it, wherever its last line ends; no higher than its lines, for the number stands close above.
                        let end = Self.end(layouts, in: proxy), box = CGRect(origin: .zero, size: proxy.size).union(end ?? .zero)
                        RoundedRectangle(cornerRadius: AtlasStyle.Radius.control).fill(AtlasStyle.Palette.ink.opacity(hovered ? AtlasStyle.Fill.plate : 0))
                            .frame(width: box.maxX + 8 + 3, height: proxy.size.height).offset(x: -8)
                    }
                }
                .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { proxy in
                        if let end = Self.end(layouts, in: proxy) { AtlasIcon(symbol: "arrow.up.right", size: Self.arrow).position(x: end.midX, y: end.midY).opacity(hovered ? 1 : 0) }
                    }
                    .foregroundStyle(AtlasStyle.Palette.soft).allowsHitTesting(false)
                }
                .padding(.trailing, Self.arrow + Self.gap + 3).contentShape(.rect)
        }
        .buttonStyle(.plain).pointerStyle(.link)
        .atlasToolbarHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .atlasTooltip(L("在 eBird 中查看"), edge: .aboveLeading)
        .contextMenu {
            Button(L("拷贝名称")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(name, forType: .string) }
        }
        .accessibilityLabel(name).accessibilityIdentifier("lifedex.detail.name")
        // The arrow belongs to the link, also for the pointer on its way there, and takes no room on the page: the name breaks its lines as
        // it did without. Taken back out here and not inside the link, which answers only within its own bounds.
        .padding(.trailing, -(Self.arrow + Self.gap + 3))
    }
    /// Where the arrow goes: after the last line, in the middle of its letters.
    private static func end(_ layouts: Text.LayoutKey.Value, in proxy: GeometryProxy) -> CGRect? {
        guard let text = layouts.last, let line = text.layout.last else { return nil }
        let origin = proxy[text.origin], bounds = line.typographicBounds
        return CGRect(x: origin.x + bounds.origin.x + bounds.width + gap, y: origin.y + bounds.origin.y - 14 - arrow / 2, width: arrow, height: arrow)
    }
}
