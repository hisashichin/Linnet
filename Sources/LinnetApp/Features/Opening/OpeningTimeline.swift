import CoreGraphics
import Foundation

/// When everything in the opening happens. The idea: the icon's circle is the Earth; the light comes over it and the last of
/// the night becomes the bird. The whole of it plays the first time the app is
/// opened (about 4.4 seconds), a short one at every other launch, over the time the library is being read anyway.
struct OpeningTimeline: Sendable {
    enum Kind: Sendable { case first, daily }
    typealias Span = ClosedRange<Double>
    let kind: Kind
    /// Out of the page's colour; the horizon coming up; the planet drawing away; the light turning from above to the upper left.
    let rise: Span, lift: Span?, pull: Span?, turn: Span?
    /// The light's two edges; the night becoming the bird; the bird's grey and the plate; the icon making room.
    let one: Span, two: Span, morph: Span, tone: Span, plate: Span, up: Span?
    /// When the page's words begin (first), or the app's page can show (daily).
    let content: Double
    /// How large the finished icon is, to its 168 points.
    let scale: Double

    static let first = OpeningTimeline(kind: .first, rise: 0...0.45, lift: 0...1.6, pull: 0.35...2.45, turn: 0.8...2.4, one: 0.55...2.3, two: 1.1...2.55,
                                       morph: 1.6...2.9, tone: 2.6...3.05, plate: 2.65...3.1, up: 3.34...3.98, content: 3.82, scale: 1)
    static let daily = OpeningTimeline(kind: .daily, rise: 0...0.22, lift: nil, pull: nil, turn: nil, one: 0...0.9, two: 0.1...1.0,
                                       morph: 0.22...1.08, tone: 0.88...1.26, plate: 0.88...1.3, up: nil, content: 1.42, scale: 0.62)
    static func of(_ kind: Kind) -> OpeningTimeline { kind == .first ? .first : .daily }
    /// How close the planet is at first.
    static let closeness = 9.0
    static let planet = 53.3
    /// The plate's size on the assistant's first page, where the icon comes to rest.
    static let rest: CGFloat = 84

    struct State: Equatable, Sendable {
        var center: CGPoint
        /// Points to one of the icon's units.
        var scale: Double
        var rise, one, two, morph, tone, plate, turn: Double
    }

    /// The picture at `time` in a page of `size`; `rest` is the middle of the icon's place on the page (first only).
    func state(at time: Double, in size: CGSize, rest: CGPoint? = nil) -> State {
        func ease(_ span: Span?, _ curve: (Double) -> Double = Self.sine) -> Double { span.map { curve(Self.part(time, $0)) } ?? 1 }
        let moved = up == nil ? 0 : ease(up, Self.glide), drawn = ease(pull, Self.settle)
        let whole = scale * (1 + (Self.rest / 168 - 1) * moved), near = exp(log(Self.closeness) * (1 - drawn))
        let home = CGPoint(x: size.width / 2, y: size.height / 2 - (kind == .first ? 8 : 0)), end = rest ?? home
        let middle = CGPoint(x: home.x + (end.x - home.x) * moved, y: home.y + (end.y - home.y) * moved)
        // The horizon comes up to where the finished planet's edge will be and stays there, the planet drawing away beneath it.
        let edge = middle.y - Self.planet * whole, start = size.height + 4
        let top = lift == nil ? edge : start + (edge - start) * ease(lift, Self.lifted), scale = whole * near
        return State(center: CGPoint(x: middle.x, y: top + Self.planet * scale), scale: scale, rise: ease(rise), one: ease(one), two: ease(two),
                     morph: ease(morph), tone: ease(tone), plate: ease(plate), turn: ease(turn))
    }

    static func part(_ time: Double, _ span: Span) -> Double { min(1, max(0, (time - span.lowerBound) / (span.upperBound - span.lowerBound))) }
    static func sine(_ x: Double) -> Double { 0.5 - 0.5 * cos(.pi * x) }
    /// Leaves gently and settles for longer than it left.
    static func settle(_ x: Double) -> Double {
        let even = x * x * (3 - 2 * x), late = 1 - pow(1 - x, 3)
        return even + (late - even) * even * 0.55
    }
    static func lifted(_ x: Double) -> Double { bezier(0.34, 0.12, 0.30, 1, x) }
    static func glide(_ x: Double) -> Double { bezier(0.50, 0, 0.14, 1, x) }
    /// A curve as designers draw it: (x1, y1) how it leaves, (x2, y2) how it arrives.
    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        guard x > 0 else { return 0 }; guard x < 1 else { return 1 }
        func at(_ p: Double, _ q: Double, _ u: Double) -> Double { 3 * p * u * (1 - u) * (1 - u) + 3 * q * u * u * (1 - u) + u * u * u }
        var low = 0.0, high = 1.0
        for _ in 0..<30 { let middle = (low + high) / 2; if at(x1, x2, middle) < x { low = middle } else { high = middle } }
        return at(y1, y2, (low + high) / 2)
    }
}

/// The icon's bird (アセット 2.svg), in the icon's units from the middle of its plate, and how far every point is from its
/// outline: what lets the night flow into it.
enum OpeningBird {
    static let side = 384
    /// The map covers this many units each way from the middle.
    static let reach: Float = 100

    /// The outline as short straight pieces.
    static let outline: [SIMD2<Float>] = {
        let scale = 139.0 / 691.6
        func place(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(14.5 - 84 + p.x * scale), Float(38.6 - 84 + p.y * scale)) }
        var points: [SIMD2<Float>] = [], pen = CGPoint(x: 418.4, y: 160.87)
        points.append(place(pen))
        func line(_ dx: Double, _ dy: Double) { pen.x += dx; pen.y += dy; points.append(place(pen)) }
        func curve(_ a: (Double, Double), _ b: (Double, Double), _ c: (Double, Double)) {
            let start = pen
            for step in 1...18 {
                let u = Double(step) / 18, v = 1 - u, p = 3 * v * v * u, q = 3 * v * u * u, w = u * u * u
                points.append(place(CGPoint(x: start.x + a.0 * p + b.0 * q + c.0 * w, y: start.y + a.1 * p + b.1 * q + c.1 * w)))
            }
            pen = CGPoint(x: start.x + c.0, y: start.y + c.1)
        }
        curve((19.92, -19.81), (47.34, -30.36), (74.86, -32.88))
        curve((43.99, -4.03), (85.11, 18.76), (107.87, 55.63))
        line(8.25, 14.55); line(82.23, -82.15)
        curve((-31.6, -0.75), (-59.28, -17.51), (-72.72, -45.49))
        curve((-17.95, -37.39), (-52.29, -63.51), (-93.77, -69.64))
        curve((-37.65, -4.21), (-79.15, 6.76), (-104.96, 32.47))
        curve((-25.81, 25.71), (0 - pen.x, 451.81 - pen.y), (0 - pen.x, 451.81 - pen.y))
        line(84.93, 0.07)
        curve((26.49, 0.02), (51.91, -10.47), (70.67, -29.16))
        return points
    }()

    /// Distance from each cell's middle to the outline, negative inside; row by row from the top.
    static func distances() -> [Float] {
        let points = outline, count = points.count, side = side, cell = 2 * reach / Float(side)
        return [Float](unsafeUninitializedCapacity: side * side) { buffer, used in
            let base = UncheckedCells(start: buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: side) { row in
                let y = (Float(row) + 0.5) * cell - reach
                for column in 0..<side {
                    let p = SIMD2<Float>((Float(column) + 0.5) * cell - reach, y)
                    var nearest = Float.greatestFiniteMagnitude, inside = false, from = points[count - 1]
                    for to in points {
                        let edge = to - from, offset = p - from, length = edge.x * edge.x + edge.y * edge.y
                        let along = length > 0 ? min(1, max(0, (offset.x * edge.x + offset.y * edge.y) / length)) : 0
                        let gap = offset - edge * along
                        nearest = min(nearest, gap.x * gap.x + gap.y * gap.y)
                        if (from.y > p.y) != (to.y > p.y), p.x < (to.x - from.x) * (p.y - from.y) / (to.y - from.y) + from.x { inside.toggle() }
                        from = to
                    }
                    base.start[row * side + column] = inside ? -nearest.squareRoot() : nearest.squareRoot()
                }
            }
            used = side * side
        }
    }
    /// Each row is written by one thread only.
    private struct UncheckedCells: @unchecked Sendable { let start: UnsafeMutablePointer<Float> }
}
