import LinnetCore
import SwiftUI

/// A colour that is mixed with others, in the numbers 0 to 255.
struct Tint: Equatable, Sendable {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(_ hex: Int) { self.init(Double(hex >> 16 & 0xFF), Double(hex >> 8 & 0xFF), Double(hex & 0xFF)) }
    var color: Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }
    var middle: Double { (r + g + b) / 3 }
    func mixed(_ other: Tint, _ t: Double) -> Tint { Tint(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t) }
    func map(_ change: (Double) -> Double) -> Tint { Tint(change(r), change(g), change(b)) }
    /// How far from grey.
    var strength: Double { max(r, g, b) - min(r, g, b) }

    /// The hue of a picture as the ground of a page: always as light (or, on dark, as dark) and never stronger than a breath of it.
    func ground(dark: Bool) -> Tint {
        let m = middle, far = max(abs(r - m), abs(g - m), abs(b - m), 1), k = min(dark ? 7 : 8, far * 0.55) / far
        return map { (dark ? 27 : 238) + ($0 - m) * k }
    }
    static func plain(dark: Bool) -> Tint { dark ? Tint(27, 27, 27) : Tint(238, 238, 238) }
    /// Where a picture is not there, on that ground: the plate of the other pages is as light as the ground itself and could not be seen.
    static func plate(dark: Bool) -> Tint { dark ? Tint(44, 44, 44) : Tint(221, 221, 221) }
    /// The average of a picture, reduced to one pixel.
    static func average(_ image: CGImage) -> Tint? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium; context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Tint(Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }
}

/// The light in the sky by how high the sun stood, for a bird nobody has a photo of: its top, middle and foot.
enum SkyLight {
    /// Where the time or the place is not known.
    static let unknown = 30.0
    private static let steps: [(sun: Double, colors: [Tint])] = [
        (-12, [Tint(0x2A3448), Tint(0x3F4759), Tint(0x5E5A66)]), (-6, [Tint(0x66738A), Tint(0x979AA6), Tint(0xC9B2A8)]),
        (-1.5, [Tint(0xA9B7C6), Tint(0xD0D0D3), Tint(0xF0DDCB)]), (5, [Tint(0xC0CEDA), Tint(0xDFE1E1), Tint(0xF7E8D5)]),
        (14, [Tint(0xCDDAE4), Tint(0xE6EAEB), Tint(0xFAF2E5)]), (30, [Tint(0xD5E1E9), Tint(0xE9EEF0), Tint(0xF9F9F5)]),
        (60, [Tint(0xDDE7EE), Tint(0xEFF3F5), Tint(0xFCFCFA)])
    ]
    static func colors(sun: Double, dark: Bool) -> [Tint] {
        let i = min(steps.count - 2, max(0, (steps.firstIndex { $0.sun >= sun } ?? steps.count - 1) - 1)), a = steps[i], b = steps[i + 1]
        let t = min(1, max(0, (sun - a.sun) / (b.sun - a.sun)))
        return zip(a.colors, b.colors).map { x, y in
            let c = x.mixed(y, t), m = c.middle
            return dark ? c.map { $0 + ($0 - m) * 1.6 }.mixed(Tint(15, 17, 21), 0.78) : c
        }
    }
    static func gradient(sun: Double, dark: Bool) -> Gradient {
        let c = colors(sun: sun, dark: dark)
        return Gradient(stops: (0...16).map { n in
            let at = Double(n) / 16, u = at * at * (3 - 2 * at)
            return Gradient.Stop(color: (u < 0.5 ? c[0].mixed(c[1], u * 2) : c[1].mixed(c[2], u * 2 - 1)).color, location: at)
        })
    }
    /// The page's ground under a sky: from whichever end of it has more colour.
    static func hue(sun: Double) -> Tint {
        let c = colors(sun: sun, dark: false), w = 1 / (1 + exp((c[2].strength - c[0].strength) / 3))
        return c[2].mixed(c[0], w)
    }
}

/// The sky of a sighting with the small feather, where a photo would be.
struct SkyPlume: View {
    /// The year the species was first seen, whose colour the feather has.
    let year: Int
    let sun: Double
    /// The feather's box as a part of the width, and where its middle is.
    var size: CGFloat = card
    /// On a card of the atlas, and in the middle of its species' page, where it would be too heavy as large.
    static let card: CGFloat = 0.16, page: CGFloat = 58 / 452, middle: CGFloat = 0.487
    /// The feather goes as the sky turns away.
    var plume = 1.0
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        LinearGradient(gradient: SkyLight.gradient(sun: sun, dark: dark), startPoint: .top, endPoint: .bottom)
            .overlay {
                GeometryReader { box in
                    let side = min(box.size.width, box.size.height)
                    SkyFeather(year: year).frame(width: side * size, height: side * size).position(x: box.size.width / 2, y: box.size.height * Self.middle)
                }
                .opacity(plume)
            }
            .accessibilityHidden(true)
    }
}
/// The feather alone, filling its box.
struct SkyFeather: View {
    let year: Int
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { c, box in AtlasFeather.draw(c, in: CGRect(origin: .zero, size: box), palette: ReviewPalette.of(year: year), on: scheme == .dark ? .dark : .light) }.accessibilityHidden(true)
    }
}
