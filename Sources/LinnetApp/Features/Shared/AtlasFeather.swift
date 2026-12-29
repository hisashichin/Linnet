import LinnetCore
import SwiftUI

/// The small feather in one of the twenty-five colours (`ReviewPalette`): in an atlas cell whose species nobody has a photo of yet, and on
/// the avatar of a member without a picture. One half is lighter than the other, and it is lighter towards its tip, as if light came
/// through there. That takes two ways of drawing: on a light ground the tip lets the ground through and the shaft goes from the feather's
/// own colour to white; the same on a dark ground went dull at the tip, so there the tip is made lighter and the shaft is pale all along.
enum AtlasFeather {
    enum Ground { case light, dark, own }

    static func draw(_ context: GraphicsContext, in box: CGRect, palette: ReviewPalette, on ground: Ground) {
        var c = context; c.translateBy(x: box.midX, y: box.midY); c.scaleBy(x: box.width / 40, y: box.height / 40); c.rotate(by: .degrees(28)); c.translateBy(x: -20, y: -20)
        let base = color(palette, on: ground), full = Color(review: base); var inside = c; inside.clip(to: vane)
        switch ground {
        case .light:
            // A pale colour lets less through, or its tip would be lost on the light ground.
            let pale = max(0, 3.2 - ReviewPalette.contrast(base, 0xF5F5F5)) * 0.14, own = Color(review: ReviewPalette.blend(base, palette.grounds[0], 0.28))
            inside.fill(vane, with: fade(full.opacity(0.4 + pale), full.opacity(min(0.8, 0.76 + pale)), 0.75))
            inside.fill(behind, with: fade(full.opacity(0.5 + pale * 1.3), full.opacity(min(1, 0.92 + pale)), 0.75))
            c.fill(shaft, with: .linearGradient(Gradient(stops: [.init(color: own, location: 0), .init(color: own, location: 0.18), .init(color: Color(review: ReviewPalette.blend(base, 0xFFFFFF, 0.7)), location: 0.46), .init(color: .white, location: 0.7)]),
                                                startPoint: CGPoint(x: 20, y: foot), endPoint: CGPoint(x: 20, y: top)))
        case .dark, .own:
            let deep = palette.grounds[1]
            inside.fill(vane, with: fade(Color(review: ReviewPalette.blend(base, palette.quill, 0.42)), full, 0.62))
            inside.fill(behind, with: fade(Color(review: ReviewPalette.blend(ReviewPalette.blend(base, palette.quill, 0.24), deep, 0.12)), Color(review: ReviewPalette.blend(base, deep, 0.3)), 0.62))
            c.fill(shaft, with: .color(Color(review: palette.quill, 0.94)))
        }
    }
    /// The first feather's colour, made lighter or darker until it can be told from what is under it.
    private static func color(_ palette: ReviewPalette, on ground: Ground) -> UInt32 {
        guard ground == .own else { return palette.mark(dark: ground == .dark) }
        var color = palette.feathers[0], step = 0.0
        while ReviewPalette.contrast(color, palette.grounds[0]) < 2.6, step < 1 { step += 0.1; color = ReviewPalette.blend(palette.feathers[0], palette.quill, step) }
        return color
    }
    /// From the tip down.
    private static func fade(_ tip: Color, _ rest: Color, _ at: Double) -> GraphicsContext.Shading {
        .linearGradient(Gradient(stops: [.init(color: tip, location: 0), .init(color: rest, location: at)]), startPoint: CGPoint(x: 20, y: 1.6), endPoint: CGPoint(x: 20, y: 31.5))
    }

    // MARK: Its shape, upright in a box of 40

    private static let foot = 38.6, top = 4.4
    private static let vane: Path = {
        var p = Path(); p.move(to: CGPoint(x: 20, y: 31.5))
        p.addCurve(to: CGPoint(x: 14, y: 23.2), control1: CGPoint(x: 17.4, y: 29.6), control2: CGPoint(x: 15, y: 26.6)); p.addLine(to: CGPoint(x: 16.6, y: 22.6)); p.addLine(to: CGPoint(x: 13.4, y: 20.6))
        p.addCurve(to: CGPoint(x: 13.8, y: 11.4), control1: CGPoint(x: 12.8, y: 17.8), control2: CGPoint(x: 12.9, y: 14.6)); p.addCurve(to: CGPoint(x: 20.4, y: 1.6), control1: CGPoint(x: 15, y: 7), control2: CGPoint(x: 17.4, y: 3.2))
        p.addCurve(to: CGPoint(x: 25.9, y: 13.2), control1: CGPoint(x: 23.6, y: 4), control2: CGPoint(x: 25.6, y: 8.4)); p.addCurve(to: CGPoint(x: 25.3, y: 19.8), control1: CGPoint(x: 26, y: 15.6), control2: CGPoint(x: 25.8, y: 17.8))
        p.addLine(to: CGPoint(x: 22.9, y: 20.4)); p.addLine(to: CGPoint(x: 24.9, y: 21.4)); p.addCurve(to: CGPoint(x: 20, y: 31.5), control1: CGPoint(x: 23.9, y: 25.4), control2: CGPoint(x: 22.2, y: 29))
        p.closeSubpath(); return p
    }()
    /// Everything to the right of the shaft; clipped to the vane, its darker half.
    private static let behind: Path = {
        var p = Path(); p.move(to: CGPoint(x: 20.4, y: -2)); p.addLine(to: CGPoint(x: middle(6), y: 6)); p.addCurve(to: CGPoint(x: 20, y: 40), control1: CGPoint(x: 19.9, y: 16), control2: CGPoint(x: 19.8, y: 29))
        p.addLine(to: CGPoint(x: 40, y: 40)); p.addLine(to: CGPoint(x: 40, y: -2)); p.closeSubpath(); return p
    }()
    /// Thinner towards the tip, round at the foot.
    private static let shaft: Path = {
        let thick = 0.37, thin = 0.135, steps = 24
        func edge(_ i: Int, _ side: Double) -> CGPoint { let t = Double(i) / Double(steps), y = foot + (top - foot) * t; return CGPoint(x: middle(y) + side * (thick * (1 - t) + thin), y: y) }
        var p = Path(); p.move(to: edge(0, -1)); for i in 1...steps { p.addLine(to: edge(i, -1)) }; for i in (0...steps).reversed() { p.addLine(to: edge(i, 1)) }; p.closeSubpath()
        p.addEllipse(in: CGRect(x: 20 - thick - thin, y: foot - thick - thin, width: 2 * (thick + thin), height: 2 * (thick + thin))); return p
    }()
    /// Where the shaft is at a height.
    private static func middle(_ y: Double) -> Double { let t = (38.6 - y) / 32.6; return 20 - 0.12 * sin(min(1, max(0, t)) * .pi) + 0.3 * max(0, t) }
}

/// Which of the twenty-five a member has on their avatar. The library keeps the bird's name (`LibraryStore.setPersonFeather`).
enum MemberFeather {
    static var count: Int { ReviewPalette.all.count }
    static func name(_ index: Int) -> String { ReviewPalette.all[index].bird }
    static func index(_ name: String) -> Int? { ReviewPalette.all.firstIndex { $0.bird == name } }

    /// One for a member who has none yet: always the same for the same member beside the same others, and not one that looks like theirs.
    /// With so many members that there is no such colour any more, the one furthest from the others.
    static func pick(for id: UUID, beside others: [Int]) -> Int {
        let start = id.uuidString.utf8.reduce(0) { ($0 * 31 + Int($1)) % 9_973 } % count, order = (0..<count).map { (start + $0) % count }
        func room(_ index: Int) -> Double { others.map { apart(index, $0) }.min() ?? .infinity }
        return order.first { room($0) >= distinct } ?? order.max { room($0) < room($1) } ?? start
    }
    /// Everyone's: what they chose, and for the rest one of their own. It follows from who was there before them and not from what anyone
    /// chose since, so that nobody's changes because another member picked a new one.
    static func all(of people: [Person], chosen: [UUID: String]) -> [UUID: Int] {
        var own: [UUID: Int] = [:], given: [Int] = []
        for person in people.sorted(by: { ($0.metadata.createdAt, $0.id.uuidString) < ($1.metadata.createdAt, $1.id.uuidString) }) {
            let index = pick(for: person.id, beside: given)
            given.append(index); own[person.id] = chosen[person.id].flatMap(self.index) ?? index
        }
        return own
    }
    /// Three pairs in four are at least this far apart; below it are the greens, the oranges and the blues that look alike when small.
    static let distinct = 0.24
    /// How different two look, feather and ground together, as the eye sees colours (OKLab).
    static func apart(_ a: Int, _ b: Int) -> Double { apart[a][b] }
    private static let apart: [[Double]] = {
        func lab(_ hex: UInt32) -> SIMD3<Double> {
            func part(_ shift: UInt32) -> Double { let v = Double(hex >> shift & 255) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let r = part(16), g = part(8), b = part(0)
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }
        func far(_ a: UInt32, _ b: UInt32) -> Double { let d = lab(a) - lab(b); return (d * d).sum().squareRoot() }
        return ReviewPalette.all.map { a in ReviewPalette.all.map { b in far(a.feathers[0], b.feathers[0]) + far(a.grounds[0], b.grounds[0]) } }
    }()
}

/// The feather on its own ground, round.
struct FeatherAvatar: View {
    let index: Int
    let size: CGFloat
    private var palette: ReviewPalette { ReviewPalette.all[index] }
    var body: some View {
        ZStack {
            palette.ground
            Canvas { c, s in
                MainActor.assumeIsolated {
                    let side = s.width * 0.9; AtlasFeather.draw(c, in: CGRect(x: (s.width - side) / 2, y: (s.height - side) / 2, width: side, height: side), palette: palette, on: .own)
                }
            }
        }
        .frame(width: size, height: size).clipShape(.circle)
        // The darkest grounds would run into a dark page.
        .overlay { Circle().strokeBorder(.white.opacity(0.1), lineWidth: max(0.5, size / 90)) }
        .accessibilityHidden(true)
    }
}
