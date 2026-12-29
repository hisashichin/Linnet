import SwiftUI

/// The tail of a year: a feather for every week with an outing, as long as the species seen in it, with an eye where some were new.
struct ReviewTail: Equatable {
    struct Feather: Equatable {
        let index: Int
        /// Degrees from upright, and how far from the middle, 0…1.
        let angle: Double, aside: Double
        let length, width: CGFloat
        let color: Int
        let eye: CGFloat?
    }
    /// Outermost first: the middle one lies on top.
    let feathers: [Feather]

    init(_ weeks: [YearReview.Week]) {
        let n = weeks.count, span = min(166, 16 * Double(n) + 4), step = span / Double(max(1, n - 1)), most = Double(max(1, weeks.map(\.species).max() ?? 1)), middle = span / 2
        feathers = weeks.enumerated().map { i, week in
            let angle = n == 1 ? 0 : -span / 2 + step * Double(i), length = 268 + 152 * (Double(week.species) / most).squareRoot(), radians = step * .pi / 180
            let width = max(7.5, min(36, radians * length * 0.64))
            // The eye keeps to the part of the feather its neighbour leaves uncovered.
            let eye = week.new == 0 ? nil : max(2.4, min(width * 0.4, 1.5 + Double(week.new).squareRoot() * width * 0.17, (radians * (length - width) - width * 1.08) / 1.45))
            return Feather(index: i, angle: angle, aside: middle > 0 ? abs(angle) / middle : 0, length: length, width: width, color: (i * 7 + i / 3) % 4, eye: eye.map { CGFloat($0) })
        }.sorted { (-abs($0.angle), $0.angle) < (-abs($1.angle), $1.angle) }
    }

    /// Only the weeks of one month, wider apart, for a month without a photo. About 160 high.
    init(month: Int, _ weeks: [YearReview.Week]) {
        let n = weeks.count, step = n < 5 ? 26.0 : 22
        feathers = weeks.enumerated().map { i, week in
            Feather(index: i, angle: (Double(i) - Double(n - 1) / 2) * step, aside: 0, length: 112 + 48 * (min(1, Double(week.species) / 60)).squareRoot(), width: 15, color: (month + i) % 4, eye: week.new > 0 ? 4.6 : nil)
        }.sorted { (-abs($0.angle), $0.angle) < (-abs($1.angle), $1.angle) }
    }

    /// How a moment of it looks: `open` is each feather's own turn and size, `eyes` how far its eye has opened.
    struct Moment { var open: (Feather) -> (turn: Double, scale: CGFloat) = { _ in (1, 1) }; var eyes: (Feather) -> CGFloat = { _ in 1 }; var lifted: [Int: CGFloat] = [:] }

    /// Drawn about its foot, which is the context's origin.
    func draw(_ context: GraphicsContext, _ palette: ReviewPalette, moment: Moment = Moment()) {
        let shade = Color(review: palette.grounds[1]), quill = Color(review: palette.quill)
        for feather in feathers {
            let opened = moment.open(feather), lift = moment.lifted[feather.index] ?? 0
            var c = context
            c.rotate(by: .degrees(feather.angle * opened.turn)); c.scaleBy(x: opened.scale, y: opened.scale); c.translateBy(x: 0, y: -9 * lift)
            let L = feather.length, w = feather.width, b = L * 0.26, m = b + (L - b) * 0.62
            let left = Self.side(L, w, b, m, -1), right = Self.side(L, w, b, m, 1)
            var whole = left; whole.addPath(right)
            c.fill(whole, with: .color(palette.feather(feather.color)))
            if lift > 0 { c.fill(whole, with: .color(.white.opacity(0.16 * lift))) }
            // The side turned from the middle is in the shade of the feather over it.
            c.fill(feather.angle < -0.01 ? right : feather.angle > 0.01 ? left : Path(), with: .color(shade.opacity(0.26)))
            c.stroke(whole, with: .color(shade.opacity(0.55)), lineWidth: 1)
            var shaft = Path(); shaft.move(to: CGPoint(x: 0, y: -b * 0.6)); shaft.addLine(to: CGPoint(x: 0, y: -(L - w * 0.5)))
            c.stroke(shaft, with: .color(quill.opacity(0.5)), style: StrokeStyle(lineWidth: max(0.8, w * 0.07), lineCap: .round))
            if w > 13 {
                var barbs = Path()
                for q in [0.5, 0.62, 0.74, 0.84] {
                    let y = b + (L - b) * q, k = w * (q < 0.6 ? 0.52 : 0.66)
                    for s in [-1.0, 1] { barbs.move(to: CGPoint(x: 0, y: -y)); barbs.addLine(to: CGPoint(x: s * k, y: -(y + k * 0.62))) }
                }
                c.stroke(barbs, with: .color(quill.opacity(0.17)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
            if let eye = feather.eye {
                let shown = moment.eyes(feather); guard shown > 0 else { continue }
                let e = eye * shown, y = -(L - w * 0.98)
                c.opacity = Double(min(1, shown * 1.6))
                c.fill(Path(ellipseIn: CGRect(x: -e * 1.42, y: y - e * 1.62, width: e * 2.84, height: e * 3.24)), with: .color(shade))
                c.fill(Path(ellipseIn: CGRect(x: -e, y: y - e * 1.12, width: e * 2, height: e * 2)), with: .color(Color(review: palette.eye)))
            }
        }
    }
    private static func side(_ L: CGFloat, _ w: CGFloat, _ b: CGFloat, _ m: CGFloat, _ s: CGFloat) -> Path {
        var p = Path(); p.move(to: CGPoint(x: 0, y: -b))
        p.addCurve(to: CGPoint(x: s * w * 0.9, y: -(L - w * 1.05)), control1: CGPoint(x: s * w * 0.34, y: -(b + (L - b) * 0.3)), control2: CGPoint(x: s * w * 1.02, y: -m))
        p.addCurve(to: CGPoint(x: 0, y: -L), control1: CGPoint(x: s * w * 0.78, y: -(L - w * 0.3)), control2: CGPoint(x: s * w * 0.34, y: -L))
        p.closeSubpath(); return p
    }

    /// The first time it is seen it rises and opens from the middle, a little over two seconds; `t` in seconds.
    static let opening = 2.45
    private static let grow = ReviewMotion.Curve(0.22, 0.61, 0.25, 1), spread = ReviewMotion.Curve(0.42, 0, 0.24, 1)
    static func rising(at t: Double) -> (scale: CGFloat, opacity: Double) {
        let e = grow((t - 0.05) / 0.95); return (0.4 + 0.6 * e, min(1, e / 0.45))
    }
    static func opening(at t: Double) -> Moment {
        Moment(open: { f in let e = spread((t - 0.22 - f.aside * 0.14) / 1.75); return (0.05 + 0.95 * e, 1 - f.aside * 0.24 * (1 - e)) },
               eyes: { f in CGFloat(grow((t - 1.4 - f.aside * 0.5) / 0.5)) })
    }
    /// What is really covered: tighter than the boxes of the turned feathers.
    var bounds: CGRect {
        feathers.reduce(CGRect.null) { box, f in
            var p = Self.side(f.length, f.width, f.length * 0.26, f.length * 0.26 * 0.38 + f.length * 0.62, -1); p.addPath(Self.side(f.length, f.width, f.length * 0.26, f.length * 0.26 * 0.38 + f.length * 0.62, 1))
            return box.union(p.applying(CGAffineTransform(rotationAngle: f.angle * .pi / 180)).cgPath.boundingBoxOfPath)
        }
    }
    /// The feather under a point given about the foot.
    func feather(at point: CGPoint) -> Int? {
        feathers.reversed().first { f in
            let a = -f.angle * .pi / 180, x = point.x * cos(a) - point.y * sin(a), y = point.x * sin(a) + point.y * cos(a)
            return -y > f.length * 0.26 && -y < f.length && abs(x) < f.width * 0.98 * min(1, (-y - f.length * 0.26) / (f.length * 0.3))
        }?.index
    }
}
