import CoreGraphics
import Foundation
import simd

/// The earth as the page of places draws it, made from the App's own boundaries: coasts for the whole globe, closer ones round the places
/// visited, and points spread evenly over the land. Nothing is fetched.
final class ReviewEarth: Sendable {
    typealias Point = SIMD3<Double>
    struct Ring: Sendable { let points: [Point]; let center: Point; let reach: Double; var code: String? = nil }
    let world: [Ring], middle: [Ring], fine: [Ring], dots: [Point]

    static func point(latitude: Double, longitude: Double) -> Point {
        let a = latitude * .pi / 180, b = longitude * .pi / 180
        return Point(cos(a) * cos(b), cos(a) * sin(b), sin(a))
    }
    static func angle(_ a: Point, _ b: Point) -> Double { acos(max(-1, min(1, dot(a, b)))) }
    static func along(_ a: Point, _ b: Point, _ t: Double) -> Point {
        let o = angle(a, b); if o < 1e-7 { return a }
        return a * (sin((1 - t) * o) / sin(o)) + b * (sin(t * o) / sin(o))
    }

    private struct Region: Decodable { let polygons: [[[[Double]]]] }
    /// Off the main thread: it reads and thins a hundred thousand points, which takes a few tenths of a second.
    init(places: [(latitude: Double, longitude: Double)], regions visited: Set<String>) {
        let regions = Bundle.main.url(forResource: "world-regions", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Region].self, from: $0) } ?? []
        let whole = regions.flatMap { $0.polygons.compactMap(\.first) }.compactMap { ring -> [[Double]]? in
            let thin = Self.thin(ring, 0.13); return thin.count > 3 && Self.extent(thin) > 0.35 ? thin : nil
        }
        world = whole.compactMap { Self.ring($0) }
        func near(_ ring: [[Double]], _ d: Double) -> Bool {
            var x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9
            for p in ring { x0 = min(x0, p[0]); x1 = max(x1, p[0]); y0 = min(y0, p[1]); y1 = max(y1, p[1]) }
            return places.contains { $0.longitude > x0 - d && $0.longitude < x1 + d && $0.latitude > y0 - d && $0.latitude < y1 + d }
        }
        var middle: [Ring] = [], fine: [Ring] = []
        for shape in ProvinceShapes.all {
            for ring in shape.rings where near(ring, 9) {
                let code = visited.contains(shape.code) ? shape.code : nil
                let thin = Self.thin(ring, 0.045); if thin.count > 3, Self.extent(thin) > 0.08, let made = Self.ring(thin, code) { middle.append(made) }
                if near(ring, 1.2) { let close = Self.thin(ring, 0.004); if close.count > 3, Self.extent(close) > 0.01, let made = Self.ring(close, code) { fine.append(made) } }
            }
        }
        self.middle = middle; self.fine = fine
        dots = Self.spread(over: whole)
    }

    private static func extent(_ ring: [[Double]]) -> Double {
        let xs = ring.map { $0[0] }, ys = ring.map { $0[1] }
        return max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }
    private static func ring(_ points: [[Double]], _ code: String? = nil) -> Ring? {
        let v = points.map { point(latitude: $0[1], longitude: $0[0]) }, sum = v.reduce(Point.zero, +)
        guard length(sum) > 1e-9 else { return nil }
        let center = normalize(sum); return Ring(points: v, center: center, reach: v.map { angle(center, $0) }.max() ?? 0, code: code)
    }
    /// Douglas and Peucker, without recursion.
    static func thin(_ r: [[Double]], _ e: Double) -> [[Double]] {
        guard r.count > 3 else { return r }
        var keep = [Bool](repeating: false, count: r.count), stack = [(0, r.count - 1)]
        keep[0] = true; keep[r.count - 1] = true
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let ax = r[a][0], ay = r[a][1], dx = r[b][0] - ax, dy = r[b][1] - ay, l = dx * dx + dy * dy
            var far = 0.0, at = -1
            for i in (a + 1)..<b {
                let px = r[i][0] - ax, py = r[i][1] - ay, t = l == 0 ? 0 : max(0, min(1, (px * dx + py * dy) / l)), d = (px - t * dx) * (px - t * dx) + (py - t * dy) * (py - t * dy)
                if d > far { far = d; at = i }
            }
            if far > e * e { keep[at] = true; stack.append((a, at)); stack.append((at, b)) }
        }
        return zip(r, keep).filter(\.1).map(\.0)
    }
    /// Rows a degree and a quarter apart, as far from one another along each row; those on land by a small map of it.
    private static func spread(over rings: [[[Double]]]) -> [Point] {
        let w = 2880, h = 1440
        guard let map = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        map.setFillColor(gray: 1, alpha: 1)
        for ring in rings {
            map.beginPath()
            for (i, p) in ring.enumerated() { let q = CGPoint(x: (p[0] + 180) * 8, y: (p[1] + 90) * 8); if i == 0 { map.move(to: q) } else { map.addLine(to: q) } }
            map.closePath(); map.fillPath()
        }
        guard let land = map.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return [] }
        var result: [Point] = [], row = 0
        for latitude in stride(from: -55.375, to: 82, by: 1.25) {
            let step = 1.25 / cos(latitude * .pi / 180), y = min(h - 1, h - 1 - Int((latitude + 90) * 8))
            for longitude in stride(from: -180 + (row % 2 == 0 ? 0 : step / 2), to: 180, by: step) where land[y * w + min(w - 1, max(0, Int((longitude + 180) * 8)))] > 127 { result.append(point(latitude: latitude, longitude: longitude)) }
            row += 1
        }
        return result
    }
}

/// Where one looks at the earth from: the point in the middle and the radius of the globe on the screen.
struct ReviewCamera: Equatable {
    var center: ReviewEarth.Point, radius: Double
    var east: ReviewEarth.Point { normalize(ReviewEarth.Point(-center.y, center.x, 0)) }
    var north: ReviewEarth.Point { cross(center, east) }

    /// Holds all of these inside a box.
    static func holding(_ points: [ReviewEarth.Point], width: Double, height: Double, most: Double = 95000) -> ReviewCamera {
        var c = points.reduce(.zero, +); c = length(c) > 1e-9 ? normalize(c) : points.first ?? .init(1, 0, 0)
        var w = 1e-9, h = 1e-9
        for _ in 0..<14 {
            let camera = ReviewCamera(center: c, radius: 1), e = camera.east, n = camera.north, xs = points.map { dot($0, e) }, ys = points.map { dot($0, n) }
            let x0 = xs.min() ?? 0, x1 = xs.max() ?? 0, y0 = ys.min() ?? 0, y1 = ys.max() ?? 0
            w = max(1e-9, x1 - x0); h = max(1e-9, y1 - y0)
            c = normalize(c + e * ((x0 + x1) / 2) + n * ((y0 + y1) / 2))
        }
        return ReviewCamera(center: c, radius: max(height * 0.42, min(most, width / w, height / h)))
    }
}

/// From one view to another at one even speed of both zoom and slide (van Wijk and Nuij, 2003), eased only at its two ends.
struct ReviewFlight {
    let from, to: ReviewCamera
    let length, duration: Double
    private let slide: (Double) -> (Double, Double)
    init(_ a: ReviewCamera, _ b: ReviewCamera) {
        from = a; to = b
        let u = ReviewEarth.angle(a.center, b.center), w0 = 620 / a.radius, w1 = 620 / b.radius, r = 1.35
        if u < 1e-6 {
            length = abs(log(w1 / w0)) / r; let d = w1 > w0 ? 1.0 : -1
            slide = { s in (0, w0 * exp(d * r * s)) }
        } else {
            let r4 = r * r * r * r, b0 = (w1 * w1 - w0 * w0 + r4 * u * u) / (2 * w0 * r * r * u), b1 = (w1 * w1 - w0 * w0 - r4 * u * u) / (2 * w1 * r * r * u)
            let r0 = -asinh(b0), r1 = -asinh(b1), c0 = cosh(r0), s0 = sinh(r0)
            length = (r1 - r0) / r
            slide = { s in (w0 / (r * r) * (c0 * tanh(r * s + r0) - s0) / u, w0 * c0 / cosh(r * s + r0)) }
        }
        duration = max(1050, min(2300, 760 + length * 290))
    }
    func callAsFunction(_ e: Double) -> ReviewCamera {
        if e <= 0 { return from }; if e >= 1 { return to }
        let (f, w) = slide(e * length)
        return ReviewCamera(center: normalize(ReviewEarth.along(from.center, to.center, ReviewMotion.clamp(f))), radius: max(240, 620 / w))
    }
}
