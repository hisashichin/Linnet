import NatureAtlasCore
import SwiftUI

enum AtlasPopoverStyle {
    static let labelSize: CGFloat = 13.5
    static let tooltipRadius: CGFloat = 13
    /// Every menu and floating panel is the app's own (`atlasFloatingMenu`), never a system popover, whose corner the
    /// system decides. Its corner is the content panel's, so the app keeps one set of radii (14, 10, 8, 6, capsule).
    static let menuRadius: CGFloat = AtlasShellStyle.panelRadius
    /// Space between a floating surface's edge and the rows inside it. A row's highlight is concentric with the
    /// surface: its radius is the surface's minus this inset, 14 − 6 = 8, the same as every control's.
    static let inset: CGFloat = 6
    static let rowRadius: CGFloat = menuRadius - inset
    static let shadowRadius: CGFloat = 16
    static let shadowOffset: CGFloat = 4
    // The complete single shadow must fit inside a borderless panel's backing store.
    static let shadowInset: CGFloat = 52
    static let contentInset: CGFloat = 16
    /// One row height for every menu; rows with an avatar are taller.
    static let rowHeight: CGFloat = 32
    static let avatarRowHeight: CGFloat = 40
}

/// One opaque surface and one soft shadow; native panels do not add a second shadow.
struct AtlasFloatingSurface: ViewModifier {
    var radius: CGFloat
    var contrast: ColorSchemeContrast? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast

    static func fill(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.16) : Color(white: 0.975) }

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Self.fill(scheme))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.primary.opacity((contrast ?? systemContrast) == .increased ? 0.42 : 0.065),
                                          lineWidth: (contrast ?? systemContrast) == .increased ? 1 : 0.5)
                    }
            }
            .compositingGroup()
            .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.10), radius: AtlasPopoverStyle.shadowRadius, y: AtlasPopoverStyle.shadowOffset)
    }
}

/// What lies on a large photo (the desk's tools and its 调整 panel, the viewer's arrows, a card's tag and buttons): the system's glass under
/// a dark tint, in both appearances. The glass softens branches and feathers so they do not run through the words; the tint
/// keeps white words clear on a bright photo. Only there, a few at a time: each is drawn anew from what is behind it, and
/// with a hundred or more the small labels on thumbnails made scrolling drop frames. Those have a still likeness of it (`AtlasPhotoTag`).
struct AtlasPhotoGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    /// Darker under the pointer.
    var hovered = false
    var contrast: ColorSchemeContrast? = nil
    @Environment(\.colorSchemeContrast) private var systemContrast
    func body(content: Content) -> some View {
        content
            .background(.black.opacity(hovered ? 0.6 : 0.45), in: shape)
            .glassEffect(.regular, in: shape)
            .overlay { if (contrast ?? systemContrast) == .increased { shape.strokeBorder(.white.opacity(0.42), lineWidth: 1).allowsHitTesting(false) } }
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func atlasPhotoGlass(_ shape: some InsettableShape, hovered: Bool = false) -> some View { modifier(AtlasPhotoGlass(shape: shape, hovered: hovered)) }
}

/// What a photo says and what can be done with it, told apart at a glance: what is said stands at its lower left in small
/// round corners and is always there (`AtlasPhotoTag`); what can be clicked is a full capsule at its upper corners, comes
/// with the pointer and darkens under it (`AtlasPhotoPill`). Both are the same dark glass, and the middle is the bird's.
///
/// The one button that lies on a photo or a map (封面和裁切, 鉴定, 选片, 在出行地图中查看): 24 high. Without words it is a circle.
struct AtlasPhotoPill: View {
    var title: String? = nil
    var symbol: String? = nil
    /// Leads to another page.
    var leads = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { AtlasIcon(symbol: symbol, size: 12) }
                if let title { Text(title).font(AtlasStyle.Scale.supporting.weight(.semibold)).lineLimit(1) }
                if leads { AtlasIcon(symbol: "arrow.right", size: 10) }
            }
            .foregroundStyle(.white).padding(.horizontal, title == nil ? 0 : 10).frame(width: title == nil ? 24 : nil, height: 24)
            .atlasPhotoGlass(.capsule, hovered: hovered).contentShape(.capsule)
        }
        .buttonStyle(.plain).fixedSize().onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

/// What is said on a photo: how many there are, its stars, 原片, RAW, a name. Nothing to click.
struct AtlasPhotoTag<Content: View>: View {
    /// The photo's own corner: a card's 10, a thumbnail's 6, a wall square's 4.
    var on: CGFloat = AtlasStyle.Radius.card
    @ViewBuilder let content: Content
    /// Its distance from the photo's edges, and its corner, which runs parallel to the photo's: that much less.
    static func inset(on radius: CGFloat) -> CGFloat { radius >= AtlasStyle.Radius.card ? 6 : 3 }
    static func corner(on radius: CGFloat) -> CGFloat { max(AtlasStyle.Radius.mark, radius - inset(on: radius)) }

    var body: some View {
        let large = on >= AtlasStyle.Radius.card, shape = RoundedRectangle(cornerRadius: Self.corner(on: on))
        HStack(spacing: large ? 7 : 4) { content }
            .font(large ? AtlasStyle.Scale.supporting.weight(.semibold) : AtlasStyle.Scale.label).monospacedDigit().foregroundStyle(.white).lineLimit(1)
            // A single figure stands in a square, not in an upright sliver.
            .padding(.horizontal, large ? 7 : 5).frame(minWidth: large ? 20 : 17).frame(height: large ? 20 : 17)
            .modifier(AtlasPhotoTagGlass(shape: shape, live: large))
            .padding(Self.inset(on: on)).allowsHitTesting(false)
    }
}
/// The whole of a name that a small photo's tag cut off, in the app's small card while the pointer rests on the name (the
/// user's choice, 2026-12-25: names over two or three lines hid half the photo). It lies over the tag inside the photo's
/// own button, so a click there still chooses the photo, and nothing comes of it where the name fits. Only for the photo
/// under the pointer: a wall has hundreds of names.
struct AtlasPhotoTagFullName: View {
    let name: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Set as in the tag: if this fits, the tag shows it all.
            Text(name).font(AtlasStyle.Scale.label).monospacedDigit().lineLimit(1).fixedSize().padding(.horizontal, 5).hidden()
            Color.clear.frame(height: 17).contentShape(.rect).atlasTooltip(name, edge: .belowLeading)
        }
        .padding(AtlasPhotoTag<EmptyView>.inset(on: AtlasStyle.Radius.photo))
    }
}
/// The glass of `AtlasPhotoGlass`; on the small photos of which a page shows a hundred and more a still likeness of it, as so
/// many live ones made scrolling drop frames.
private struct AtlasPhotoTagGlass: ViewModifier {
    let shape: RoundedRectangle
    let live: Bool
    func body(content: Content) -> some View {
        if live { content.atlasPhotoGlass(shape) }
        else {
            content.background(Color(white: 0.15).opacity(0.66), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }.environment(\.colorScheme, .dark)
        }
    }
}
/// How many photos, in a tag, the same in every language: a small picture and the number on a card, where a bare number beside
/// a bird reads as so many birds; the number alone on a burst's thumbnail, whose heading already says "3 组 · 70 张" and where
/// the picture made the plate large (the user's choice, 2026-12-25).
struct AtlasPhotoCount: View {
    let count: Int
    /// While stars are filtered: how many of them are shown.
    var shown: Int? = nil
    var pictured = true
    private var spoken: String { shown.map { L("\($0) / \(count) 张") } ?? L("\(count) 张") }
    var body: some View {
        HStack(spacing: 4) {
            if pictured { AtlasIcon(symbol: "photo.on.rectangle", size: 12) }
            Text(verbatim: (shown.map { $0.grouped + " / " } ?? "") + count.grouped)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
    }
}

/// A floating panel's surface: flat over a page, dark glass when it opens from a control on a photo.
struct AtlasFloatingPanelSurface: ViewModifier {
    let onPhoto: Bool
    let contrast: ColorSchemeContrast
    func body(content: Content) -> some View {
        if onPhoto { content.modifier(AtlasPhotoGlass(shape: RoundedRectangle(cornerRadius: AtlasPopoverStyle.menuRadius, style: .continuous), contrast: contrast)) }
        else { content.modifier(AtlasFloatingSurface(radius: AtlasPopoverStyle.menuRadius, contrast: contrast)) }
    }
}
