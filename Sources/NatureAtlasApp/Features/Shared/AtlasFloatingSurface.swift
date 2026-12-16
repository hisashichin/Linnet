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

/// What lies on a large photo (the desk's tools, its 调整 panel and file name, the viewer's arrows): the system's glass under
/// a dark tint, in both appearances. The glass softens branches and feathers so they do not run through the words; the tint
/// keeps white words clear on a bright photo. Only there, a few at a time: each is drawn anew from what is behind it, and
/// with a hundred or more the small labels on thumbnails made scrolling drop frames. Those keep a plain black plate.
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

/// A floating panel's surface: flat over a page, dark glass when it opens from a control on a photo.
struct AtlasFloatingPanelSurface: ViewModifier {
    let onPhoto: Bool
    let contrast: ColorSchemeContrast
    func body(content: Content) -> some View {
        if onPhoto { content.modifier(AtlasPhotoGlass(shape: RoundedRectangle(cornerRadius: AtlasPopoverStyle.menuRadius, style: .continuous), contrast: contrast)) }
        else { content.modifier(AtlasFloatingSurface(radius: AtlasPopoverStyle.menuRadius, contrast: contrast)) }
    }
}
