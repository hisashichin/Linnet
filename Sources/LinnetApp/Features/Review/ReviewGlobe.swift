import LinnetCore
import simd
import SwiftUI

/// One bird of a flock, wings spread; drawn about its middle.
enum ReviewBird {
    static let wing: Path = {
        var p = Path(); p.move(to: CGPoint(x: 0, y: 3.6))
        p.addCurve(to: CGPoint(x: -19, y: -8.4), control1: CGPoint(x: -1.6, y: 0.4), control2: CGPoint(x: -6.4, y: -6.6))
        p.addCurve(to: CGPoint(x: -6, y: 3.2), control1: CGPoint(x: -12.4, y: -4.6), control2: CGPoint(x: -8.6, y: -0.6))
        p.addCurve(to: CGPoint(x: 0, y: 8.2), control1: CGPoint(x: -4, y: 5.8), control2: CGPoint(x: -1.6, y: 6.6))
        p.addCurve(to: CGPoint(x: 6, y: 3.2), control1: CGPoint(x: 1.6, y: 6.6), control2: CGPoint(x: 4, y: 5.8))
        p.addCurve(to: CGPoint(x: 19, y: -8.4), control1: CGPoint(x: 8.6, y: -0.6), control2: CGPoint(x: 12.4, y: -4.6))
        p.addCurve(to: CGPoint(x: 0, y: 3.6), control1: CGPoint(x: 6.4, y: -6.6), control2: CGPoint(x: 1.6, y: 0.4))
        p.closeSubpath(); return p
    }()
    /// `turn` is held within what a gliding bird would lean; `beat` 1 is the wing flat, less is it folded.
    static func draw(_ context: GraphicsContext, at p: CGPoint, turn: Double, size: Double, beat: Double, opacity: Double, color: Color) {
        guard opacity > 0.01 else { return }
        var c = context; c.translateBy(x: p.x, y: p.y); c.rotate(by: .radians(turn)); c.scaleBy(x: size, y: size * beat); c.opacity = opacity
        c.fill(wing, with: .color(color))
    }
}

/// Where a place's name stands beside its dot.
enum ReviewNamePlace {
    /// Eight places, the best first; `edge` is the side its words are set against: 0 the left, 1 the middle, 2 the right.
    static func around(_ p: CGPoint, _ r: CGFloat, _ size: CGSize) -> [(at: CGPoint, edge: Int)] {
        let x = p.x, y = p.y, w = size.width, h = size.height, g: CGFloat = 7
        return [(x + r + g, y - h / 2, 0), (x - r - g - w, y - h / 2, 2), (x - w / 2, y + r + g - 2, 1), (x - w / 2, y - r - g - h + 2, 1), (x + r * 0.8 + g, y + r * 0.5, 0), (x - r * 0.8 - g - w, y + r * 0.5, 2),
                (x + r * 0.8 + g, y - r * 0.5 - h, 0), (x - r * 0.8 - g - w, y - r * 0.5 - h, 2)].map { (CGPoint(x: $0.0, y: $0.1), $0.2) }
    }
    /// The first that is clear, where it stood last before the others; if it may cross the lines, the one that meets least of them.
    static func choose(_ boxes: [CGRect], last: Int?, room: CGRect, taken: [CGRect], lines: [CGRect], crosses: Bool) -> Int? {
        var best: (side: Int, met: Int)?
        for side in (last.map { [$0] } ?? []) + Array(boxes.indices) {
            let box = boxes[side].insetBy(dx: -2, dy: -1)
            guard room.contains(boxes[side]), !taken.contains(where: box.intersects) else { continue }
            let met = lines.count(where: box.intersects)
            if met == 0 { return side }
            if crosses, met < best?.met ?? .max { best = (side, met) }
        }
        return best?.side
    }
    static func cut(_ name: String, to most: Int) -> String { name.count > most ? name.prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" : name }
}

/// The globe, its land in points, the places and the ways between. Close to the ground there are no borders any more: only points,
/// small where the land ends and brighter round where one has been.
struct ReviewGlobe: View {
    let model: ReviewPlacesModel
    let moment: ReviewPlacesModel.Moment
    let over: String?

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            MainActor.assumeIsolated { var painter = Painter(model: model, moment: moment, over: over, size: size); painter.paint(context) }
        }
        .allowsHitTesting(false)
    }

    @MainActor private struct Painter {
        let model: ReviewPlacesModel, m: ReviewPlacesModel.Moment, over: String?
        let W, H, R, k: Double
        let middle: CGPoint, e, n, C: SIMD3<Double>
        let palette: ReviewPalette, cream: Color, warm: Color
        init(model: ReviewPlacesModel, moment: ReviewPlacesModel.Moment, over: String?, size: CGSize) {
            self.model = model; m = moment; self.over = over; W = size.width; H = size.height; R = moment.camera.radius; k = Double(model.scale)
            middle = model.middle; e = moment.camera.east; n = moment.camera.north; C = moment.camera.center; palette = model.palette
            cream = Color(review: ReviewPalette.blend(palette.bright, 0xFFFFFF, 0.36)); warm = Color(review: palette.bright)
        }
        func at(_ v: SIMD3<Double>) -> CGPoint { CGPoint(x: middle.x + R * dot(v, e), y: middle.y - R * dot(v, n)) }
        /// 1 on the near side, going over the edge to 0.
        func visible(_ v: SIMD3<Double>) -> Double { ReviewMotion.smooth((dot(v, C) - 0.02) / 0.14) }

        /// Points nearer than `step` to the one before are left out: they could not be told apart.
        private func trace(_ ring: ReviewEarth.Ring, _ reach: Double, step: Double, move: (CGPoint) -> Void, line: (CGPoint) -> Void, close: () -> Void) {
            if ReviewEarth.angle(ring.center, C) - ring.reach > reach { return }
            var first = true, last = CGPoint.zero; let far = 6000.0
            for v in ring.points {
                var x = dot(v, e), y = dot(v, n)
                // What lies on the far side is drawn along the edge.
                if dot(v, C) < 0 { let h = max(1e-9, (x * x + y * y).squareRoot()); x /= h; y /= h }
                let p = CGPoint(x: max(-far, min(W + far, middle.x + R * x)), y: max(-far, min(H + far, middle.y - R * y)))
                if first { move(p); first = false; last = p } else if abs(p.x - last.x) + abs(p.y - last.y) > step { line(p); last = p }
            }
            close()
        }
        private func path(_ rings: [ReviewEarth.Ring], _ reach: Double, where keep: (ReviewEarth.Ring) -> Bool = { _ in true }) -> Path {
            var path = Path()
            for ring in rings where keep(ring) { trace(ring, reach, step: 0.7, move: { path.move(to: $0) }, line: { path.addLine(to: $0) }, close: { path.closeSubpath() }) }
            return path
        }

        mutating func paint(_ c: GraphicsContext) {
            let earth = model.earth, seen = Set(model.spots.filter { m.shown($0.index) > 0.4 }.compactMap(\.place.region))
            let deep = ReviewMotion.smooth((log(R / k) - log(950)) / (log(1750) - log(950)))
            let diagonal = (W * W + H * H).squareRoot(), reach = R > diagonal ? asin(min(1, diagonal / R)) : Double.pi / 2
            if deep < 1 { globe(c, earth, seen, 1 - deep, reach) }
            var names: [Label] = [], dots: [(CGPoint, CGFloat, Double, Bool)] = [], hits: [ReviewPlacesModel.Hit] = []
            func dot(_ p: CGPoint, _ r: CGFloat, _ opacity: Double, _ key: String, _ mode: ReviewPlacesModel.Mode, _ name: String, _ note: String) {
                guard opacity > 0, r > 0, p.x > -40, p.x < W + 40, p.y > -40, p.y < H + 40 else { return }
                dots.append((p, r, opacity, over == key))
                if opacity > 0.5 { hits.append(.init(key: key, x: p.x, y: p.y, r: max(r, 9 * k), mode: mode)) }
                if opacity > 0.2 { names.append(Label(key: key, at: p, r: r * 1.3 + 2, opacity: opacity, name: name, note: note)) }
            }
            for (i, bead) in model.beads.enumerated() {
                let opened = m.open == i ? m.opening : 0, got = bead.members.filter { m.shown($0) > 0 }
                guard !got.isEmpty else { continue }
                let f = got.map(m.shown).max()!, days = bead.members.reduce(0.0) { $0 + Double(model.spots[$1].place.days) * m.shown($1) }
                let end = m.far.flatMap { far in model.beadOf[far.0] == i ? 0 : model.beadOf[far.1] == i ? 1 : nil } ?? -1, come = end == 1 ? m.arrived : 1
                if opened < 1 {
                    let faint = m.far != nil && end != 0 ? 1 - 0.74 * m.dim * (end == 1 ? 1 - come : 1) : 1
                    dot(at(bead.at), (ReviewPlacesModel.radius(max(1, days)) * (0.35 + 0.65 * f) + (end >= 0 ? 5 * come * m.dim : 0)) * k, f * (1 - opened) * visible(bead.at) * faint, "g\(i)", .bead(i), bead.name, bead.note)
                }
                if opened > 0 {
                    let cities = Set(bead.members.map { model.spots[$0].city }).count > 1
                    for j in bead.members.sorted(by: { ($0 == m.big ? 1 : 0) < ($1 == m.big ? 1 : 0) }) {
                        let spot = model.spots[j], o = m.aside[j] ?? .zero, p = at(spot.at), days = L("\(spot.place.days) 天")
                        dot(CGPoint(x: p.x + o.x * opened, y: p.y + o.y * opened), model.dotSize(j, big: m.big, far: m.far) * (0.4 + 0.6 * opened), opened * m.shown(j), "p\(j)", .place(j), spot.name, cities ? "\(spot.city) · \(days)" : days)
                    }
                }
            }
            model.hits = hits
            let placed = m.names > 0.01 ? place(c, names) : []
            if deep > 0 { ground(c, earth, deep, reach, free: placed.map { $0.box.insetBy(dx: -5, dy: -3) }) }
            var flocks: [(Bow, Double, Int)] = []
            if m.lines > 0 { ways(c, &flocks) }
            if let far = m.far, m.arc > 0, let bow = bow(model.beadOf[far.0] == model.beadOf[far.1] ? model.spots[far.0].at : model.beads[model.beadOf[far.0]].at, model.beadOf[far.0] == model.beadOf[far.1] ? model.spots[far.1].at : model.beads[model.beadOf[far.1]].at, 0.17) {
                let line = bow.path(to: m.arc)
                c.stroke(line, with: .color(cream.opacity(0.1)), style: StrokeStyle(lineWidth: 7 * k, lineCap: .round)); c.stroke(line, with: .color(cream.opacity(0.96)), style: StrokeStyle(lineWidth: 2.2 * k, lineCap: .round))
                if m.arcFlies { flocks.append((bow, m.arc, 5)) }
            }
            for (p, r, opacity, lit) in dots {
                let ring = r * 1.75 + (lit ? 3 : 1) * k
                c.fill(Path(ellipseIn: CGRect(x: p.x - ring, y: p.y - ring, width: ring * 2, height: ring * 2)), with: .color(warm.opacity(opacity * (lit ? 0.34 : 0.2))))
                c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(lit ? .white.opacity(opacity) : cream.opacity(opacity)))
            }
            for (bow, p, seed) in flocks { flight(c, bow, p, seed) }
            if !placed.isEmpty {
                // One shadow for all of them.
                var under = c; under.addFilter(.shadow(color: Color(review: palette.deep), radius: 4))
                under.drawLayer { layer in
                    for label in placed {
                        var t = layer; t.opacity = label.opacity * m.names
                        t.draw(label.name, at: CGPoint(x: label.nameX, y: label.box.minY), anchor: .topLeading); t.opacity *= 0.72; t.draw(label.note, at: CGPoint(x: label.noteX, y: label.box.minY + label.line * 1.28), anchor: .topLeading)
                    }
                }
            }
            if deep > 0.6, m.names > 0 { ruler(c, (deep - 0.6) / 0.4 * m.names * 0.75) }
        }

        // MARK: From afar

        private func globe(_ c: GraphicsContext, _ earth: ReviewEarth, _ seen: Set<String>, _ alpha: Double, _ reach: Double) {
            var c = c; c.opacity = alpha
            let disc = CGRect(x: middle.x - R, y: middle.y - R, width: 2 * R, height: 2 * R), whole = CGRect(x: 0, y: 0, width: W, height: H)
            let inView = R < (middle.x * middle.x + middle.y * middle.y).squareRoot() * 1.05
            if inView {
                // Light behind the edge.
                let far = R + 150 * k, start = R * 0.96, f0 = Color(review: palette.feathers[0]), f3 = Color(review: palette.feathers[3])
                c.fill(Path(whole), with: .radialGradient(Gradient(stops: [.init(color: f3.opacity(0.44), location: 0), .init(color: f0.opacity(0.29), location: 0.16), .init(color: f0.opacity(0.11), location: 0.45), .init(color: f0.opacity(0), location: 1)]), center: middle, startRadius: start, endRadius: far))
            }
            c.clip(to: inView || R < 3000 ? Path(ellipseIn: disc) : Path(whole))
            let sea = [ReviewPalette.blend(palette.grounds[0], palette.feathers[0], 0.15), ReviewPalette.blend(palette.grounds[0], palette.grounds[1], 0.55), ReviewPalette.blend(palette.grounds[1], palette.deep, 0.65)].map { Color(review: $0) }
            c.fill(Path(whole), with: .radialGradient(Gradient(colors: sea), center: CGPoint(x: middle.x + W * 0.06, y: middle.y - min(R, H) * 0.42), startRadius: 0, endRadius: min(R, W * 0.85)))
            net(c, reach)
            c.fill(path(earth.world, reach), with: .color(Color(review: palette.land)))
            let near = ReviewMotion.smooth((R - 520) / 260)
            if near > 0 { c.fill(path(earth.middle, reach) { $0.code.map(seen.contains) ?? false }, with: .color(Color(review: palette.feathers[3]).opacity(0.55 * near))) }
            let r = min(2.4 * k, 0.0021 * R + 0.35); var points = Path()
            for d in earth.dots {
                let q = dot(d, C); if q < 0.06 { continue }
                let x = middle.x + R * dot(d, e), y = middle.y - R * dot(d, n); if x < -4 || x > W + 4 || y < -4 || y > H + 4 { continue }
                let u = r * (0.55 + 0.45 * q), box = CGRect(x: x - u, y: y - u, width: 2 * u, height: 2 * u)
                if r > 0.7 { points.addEllipse(in: box) } else { points.addRect(box) }
            }
            c.fill(points, with: .color(cream.opacity(0.3)))
            if R < 3000 {
                let shade = Color(review: palette.deep)
                c.fill(Path(whole), with: .radialGradient(Gradient(stops: [.init(color: shade.opacity(0), location: 0.35), .init(color: shade.opacity(0.15), location: 0.75), .init(color: shade.opacity(0.5), location: 0.935), .init(color: shade.opacity(0.72), location: 1)]), center: CGPoint(x: middle.x - R * 0.09, y: middle.y - R * 0.11), startRadius: 0, endRadius: R * 1.04))
            }
        }
        /// Latitudes and longitudes.
        private func net(_ c: GraphicsContext, _ reach: Double) {
            let deg = Double.pi / 180, step = [30.0, 15, 10, 5].first { $0 * deg * R < 230 * k } ?? 5, la = asin(C.z) / deg, lo = atan2(C.y, C.x) / deg, sp = min(90, reach / deg * 1.15), ls = min(180, sp / max(0.12, cos(min(88, abs(la)) * deg)))
            var lines = Path()
            func run(_ f: (Double) -> (Double, Double)) {
                var on = false
                for i in 0...40 { let (a, b) = f(Double(i) / 40), v = ReviewEarth.point(latitude: a, longitude: b); if dot(v, C) < 0 { on = false; continue }; if on { lines.addLine(to: at(v)) } else { lines.move(to: at(v)) }; on = true }
            }
            for a in stride(from: ((la - sp) / step).rounded(.up) * step, through: la + sp, by: step) where abs(a) < 89 { run { (a, lo - ls + 2 * ls * $0) } }
            for a in stride(from: ((lo - ls) / step).rounded(.up) * step, through: lo + ls, by: step) { run { (max(-89, la - sp) + (min(89, la + sp) - max(-89, la - sp)) * $0, a) } }
            c.stroke(lines, with: .color(Color(review: palette.quill).opacity(0.1)), lineWidth: 0.6)
        }

        // MARK: Near the ground

        private func ground(_ c: GraphicsContext, _ earth: ReviewEarth, _ deep: Double, _ reach: Double, free: [CGRect]) {
            let near = ReviewMotion.smooth((log(R / k) - log(1800)) / (log(12000) - log(1800))), q = ReviewMotion.mix(5, 10, near) * k, rad = near > 0.5 ? 2 : 1
            let mw = Int((W / q).rounded(.up)) + 2, mh = Int((H / q).rounded(.up)) + 2
            guard let map = CGContext(data: nil, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            map.setFillColor(gray: 1, alpha: 1); map.translateBy(x: 1, y: Double(mh) - 1); map.scaleBy(x: 1 / q, y: -1 / q)
            func lay(_ rings: [ReviewEarth.Ring]) {
                for ring in rings { trace(ring, reach, step: q * 0.4, move: { map.move(to: $0) }, line: { map.addLine(to: $0) }, close: { map.closePath(); map.fillPath() }) }
            }
            if R < 9000 { lay(earth.world) }; lay(earth.middle); if R > 9000 { lay(earth.fine) }
            guard let raw = map.data?.bindMemory(to: UInt8.self, capacity: mw * mh) else { return }
            var f = (0..<mw * mh).map { Float(raw[$0]) / 255 }; let wd = 1 / Float(2 * rad + 1)
            f.withUnsafeMutableBufferPointer { f in
                withUnsafeTemporaryAllocation(of: Float.self, capacity: mw * mh) { t in
                    for _ in 0..<(near > 0.12 ? 3 : 1) {
                        for y in 0..<mh { let row = y * mw; for x in 0..<mw { var a: Float = 0; for d in -rad...rad { a += f[row + max(0, min(mw - 1, x + d))] }; t[row + x] = a * wd } }
                        for y in 0..<mh { let row = y * mw; for x in 0..<mw { f[row + x] = 0 }; for d in -rad...rad { let other = max(0, min(mh - 1, y + d)) * mw; for x in 0..<mw { f[row + x] += t[other + x] * wd } } }
                    }
                }
            }
            let land = palette.land, rgb = [UInt8(land >> 16 & 255), UInt8(land >> 8 & 255), UInt8(land & 255)], most = ReviewMotion.mix(0.86, 0.40, near)
            var pixels = Data(count: mw * mh * 4)
            pixels.withUnsafeMutableBytes { bytes in
                let out = bytes.bindMemory(to: UInt8.self), red = Float(rgb[0]), green = Float(rgb[1]), blue = Float(rgb[2]), most = Float(most)
                for i in 0..<mw * mh { let x = max(0, min(1, f[i])), a = x * x * (3 - 2 * x) * most; out[i * 4] = UInt8(red * a); out[i * 4 + 1] = UInt8(green * a); out[i * 4 + 2] = UInt8(blue * a); out[i * 4 + 3] = UInt8(a * 255) }
            }
            if let provider = CGDataProvider(data: pixels as CFData), let image = CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: mw * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
                var g = c; g.opacity = deep; g.draw(Image(decorative: image, scale: 1).interpolation(.high), in: CGRect(x: -q, y: -q, width: Double(mw) * q, height: Double(mh) * q))
            }
            let lamps = model.spots.compactMap { spot -> (CGPoint, Double, Double)? in
                let s = m.shown(spot.index); guard s > 0 else { return nil }
                let p = at(spot.at), o = m.aside[spot.index] ?? .zero, days = Double(spot.place.days).squareRoot(), q = CGPoint(x: p.x + o.x * m.opening, y: p.y + o.y * m.opening), w = (34 + 9 * days) * k
                return q.x > -200 && q.x < W + 200 && q.y > -200 && q.y < H + 200 ? (q, s * (0.55 + 0.1 * days), 1 / (2 * w * w)) : nil
            }
            var bins = [Path](repeating: Path(), count: 7)
            points { x, y, share in
                guard x > -3, y > -3, x < W + 3, y < H + 3 else { return }
                let u = x / q + 1, v = y / q + 1, i = max(0, min(mw - 2, Int(u))), j = max(0, min(mh - 2, Int(v))), a = u - Double(i), d = v - Double(j)
                let l = (Double(f[j * mw + i]) * (1 - a) + Double(f[j * mw + i + 1]) * a) * (1 - d) + (Double(f[(j + 1) * mw + i]) * (1 - a) + Double(f[(j + 1) * mw + i + 1]) * a) * d
                var g = 0.0
                for (p, strength, w) in lamps { let h = ((x - p.x) * (x - p.x) + (y - p.y) * (y - p.y)) * w; if h < 6 { g += strength * exp(-h) } }
                let on = ReviewMotion.smooth((l - 0.12) / 0.7); g = min(1, g) * ReviewMotion.mix(0.12 + 0.88 * on, 0.4 + 0.6 * on, near)
                let alpha = (0.03 + 0.25 * on + 0.55 * g) * share
                // The points make room for a name.
                if alpha < 0.03 || free.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) { return }
                let r = (0.55 + 0.85 * on + 1.25 * g) * k
                bins[min(6, Int(alpha * 7.6))].addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            for (i, bin) in bins.enumerated() where !bin.isEmpty { c.fill(bin, with: .color(cream.opacity(deep * (Double(i) + 0.5) / 7.6))) }
        }
        /// A net over the ground, halved each time it grows too wide, the new points fading in.
        private func points(_ each: (Double, Double, Double) -> Void) {
            let deg = Double.pi / 180, K = R * deg, q = 2 * log2(K / (15.5 * k)), level = Int(q.rounded(.down)), share = q - Double(level), even = level % 2 == 0
            let g = pow(2, -Double(even ? level : level + 1) / 2), gx = g / model.narrow, la = asin(C.z) / deg, lo = atan2(C.y, C.x) / deg
            let sy = (max(middle.y, H - middle.y) + 20) / K, sx = (max(middle.x, W - middle.x) + 20) / K / max(0.05, cos(la * deg))
            let rows = Int(((la - sy) / g).rounded(.down))...Int(((la + sy) / g).rounded(.up)), columns = Int(((lo - sx) / gx).rounded(.down))...Int(((lo + sx) / gx).rounded(.up))
            guard rows.count * columns.count < 60000 else { return }
            // The sines of a row and of a column are worked out once.
            let across = columns.map { i in let o = Double(i) * gx * deg, h = o + gx / 2 * deg; return (cos(o), sin(o), cos(h), sin(h)) }
            for j in rows {
                let a = Double(j) * g * deg, ca = cos(a), sa = sin(a), h = a + g / 2 * deg, ch = cos(h), sh = sin(h)
                for (i, o) in zip(columns, across) {
                    let first = even || (i + j) % 2 == 0
                    if first || share > 0.03 { let p = at(SIMD3(ca * o.0, ca * o.1, sa)); each(p.x, p.y, first ? 1 : share) }
                    if even, share > 0.03 { let p = at(SIMD3(ch * o.2, ch * o.3, sh)); each(p.x, p.y, share) }
                }
            }
        }
        private func ruler(_ c: GraphicsContext, _ opacity: Double) {
            let grid = model.grid, km = [500.0, 200, 100, 50, 20, 10, 5, 2, 1].first { $0 / 6371 * R < 150 * k } ?? 1, w = km / 6371 * R, x = W - grid.margin, y = grid.foot + 2
            var c = c; c.opacity = opacity
            var line = Path(); line.move(to: CGPoint(x: x - w, y: y - 5)); line.addLine(to: CGPoint(x: x - w, y: y)); line.addLine(to: CGPoint(x: x, y: y)); line.addLine(to: CGPoint(x: x, y: y - 5))
            c.stroke(line, with: .color(.white), lineWidth: 1); c.draw(Text(L("\(Int(km)) 公里")).font(.system(size: grid.pick(11, 11, 14))).foregroundStyle(.white), at: CGPoint(x: x - w / 2, y: y - 6), anchor: .bottom)
        }

        // MARK: Ways and flocks

        struct Bow {
            let a, q, z: CGPoint
            var length: Double { hypot(z.x - a.x, z.y - a.y) }
            func at(_ t: Double) -> CGPoint { let u = 1 - t; return CGPoint(x: u * u * a.x + 2 * u * t * q.x + t * t * z.x, y: u * u * a.y + 2 * u * t * q.y + t * t * z.y) }
            var reversed: Bow { Bow(a: z, q: q, z: a) }
            func path(to t: Double) -> Path { var p = Path(); p.move(to: a); p.addQuadCurve(to: at(t), control: CGPoint(x: a.x + (q.x - a.x) * t, y: a.y + (q.y - a.y) * t)); return p }
        }
        /// One quiet curve that always rises.
        private func bow(_ u: SIMD3<Double>, _ v: SIMD3<Double>, _ bend: Double = 0.15) -> Bow? {
            guard dot(u, C) >= 0, dot(v, C) >= 0 else { return nil }
            let a = at(u), z = at(v), dx = z.x - a.x, dy = z.y - a.y, h = hypot(dx, dy); if h < 1 { return nil }
            var nx = dy / h, ny = -dx / h; if ny > 0 || (abs(ny) < 0.2 && nx < 0) { nx = -nx; ny = -ny }
            return Bow(a: a, q: CGPoint(x: (a.x + z.x) / 2 + nx * h * bend * 2, y: (a.y + z.y) / 2 + ny * h * bend * 2), z: z)
        }
        private func ways(_ c: GraphicsContext, _ flocks: inout [(Bow, Double, Int)]) {
            for (i, way) in model.ways.enumerated() {
                let leg = m.legs?[i]; if m.legs != nil, leg == nil { continue }
                guard var bow = bow(model.beads[way.a].at, model.beads[way.b].at) else { continue }
                if let leg, leg.from != way.a { bow = bow.reversed }
                if let leg, leg.raw < 1.12 { flocks.append((bow, leg.line, way.a * 7 + way.b)) }
                let t = min(1, leg?.line ?? 1); if t <= 0 { continue }
                let full = min(4.4, 1.15 + 0.95 * Double(way.times - 1).squareRoot()), w = ReviewMotion.mix(1.3, full, leg.map { ReviewMotion.smooth(($0.raw - 0.8) / 0.6) } ?? 1) * k, line = bow.path(to: t)
                c.stroke(line, with: .color(cream.opacity(0.08 * m.lines)), style: StrokeStyle(lineWidth: w + 5 * k, lineCap: .round)); c.stroke(line, with: .color(cream.opacity(0.72 * m.lines)), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
        }
        /// A few birds going one way together; they gather at both ends and open out between.
        private func flight(_ c: GraphicsContext, _ bow: Bow, _ p: Double, _ seed: Int) {
            for i in 0..<max(3, min(7, Int((bow.length / 75).rounded()))) {
                let r = ReviewMotion.random(seed * 13 + i), r2 = ReviewMotion.random(seed * 29 + i * 3), t = p + (i > 0 ? 0.02 - 0.085 * r * sin(.pi * ReviewMotion.clamp(p)) : 0.012)
                if t <= 0 || t >= 1 { continue }
                let a = bow.at(t), b = bow.at(min(1, t + 0.02)), dx = b.x - a.x, dy = b.y - a.y, h = max(0.01, hypot(dx, dy)), side = i > 0 ? (r2 - 0.5) * 34 * k * sin(.pi * t) * min(1, bow.length / 260) : 0
                let turn = max(-0.6, min(0.6, atan2(dy, abs(dx) + 0.01) * (dx < 0 ? -1 : 1) * 0.6))
                ReviewBird.draw(c, at: CGPoint(x: a.x - dy / h * side, y: a.y + dx / h * side), turn: turn, size: (i > 0 ? 0.52 + 0.3 * r : 0.78) * k, beat: 0.45 + 0.55 * sin(m.time * (0.018 + 0.006 * r) + r * 6.3), opacity: ReviewMotion.smooth(t / 0.1) * (1 - ReviewMotion.smooth((t - 0.88) / 0.12)), color: .white)
            }
        }

        // MARK: Names

        struct Label { let key: String; let at: CGPoint; let r: CGFloat; let opacity: Double; let name: String; let note: String }
        struct Placed { let box: CGRect; let line: CGFloat; let name: GraphicsContext.ResolvedText; let note: GraphicsContext.ResolvedText; let nameX, noteX: CGFloat; let opacity: Double }
        /// Beside its dot wherever there is room, or not at all. The places gone to most are named all the same: shorter, and at last over a line.
        private func place(_ c: GraphicsContext, _ labels: [Label]) -> [Placed] {
            let grid = model.grid, f: CGFloat = grid.pick(11, 12, 15), room = CGRect(x: grid.margin * 0.6, y: 54, width: W - 20 - grid.margin * 0.6, height: grid.foot + 18 - 54)
            var taken = labels.map { CGRect(x: $0.at.x - $0.r - 1, y: $0.at.y - $0.r - 1, width: $0.r * 2 + 2, height: $0.r * 2 + 2) }, lines: [CGRect] = [], result: [Placed] = []
            taken.append(CGRect(x: 0, y: 0, width: grid.x(4), height: grid.noteLine + 24))
            if m.lines > 0.5 { for way in model.ways { if let bow = bow(model.beads[way.a].at, model.beads[way.b].at) { for i in 1..<24 { let p = bow.at(Double(i) / 24); lines.append(CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)) } } } }
            if let far = m.far, m.dim > 0.5, let bow = bow(model.spots[far.0].at, model.spots[far.1].at, 0.17) { for i in 1..<40 { let p = bow.at(Double(i) / 40); lines.append(CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)) } }
            for (i, l) in labels.sorted(by: { ($0.r, $1.key) > ($1.r, $0.key) }).enumerated() {
                let wide = l.name.utf8.count > l.name.count, full = ReviewNamePlace.cut(l.name, to: wide ? 24 : 36), brief = ReviewNamePlace.cut(l.name, to: wide ? 8 : 14)
                let note = c.resolve(AtlasTypesetting.text(l.note).font(.system(size: f)).foregroundStyle(.white)), sw = note.measure(in: CGSize(width: 600, height: 60)).width
                var found = false
                for (words, crosses) in i < 5 ? [(full, false), (brief, false), (brief, true)] : [(full, false)] {
                    let name = c.resolve(AtlasTypesetting.text(words).font(.system(size: f, weight: .semibold)).foregroundStyle(.white)), nw = name.measure(in: CGSize(width: 600, height: 60)).width
                    let size = CGSize(width: max(nw, sw), height: f * 2.6), places = ReviewNamePlace.around(l.at, l.r, size)
                    guard let side = ReviewNamePlace.choose(places.map { CGRect(origin: $0.at, size: size) }, last: model.sides[l.key], room: room, taken: taken, lines: lines, crosses: crosses) else { continue }
                    model.sides[l.key] = side; found = true
                    let box = CGRect(origin: places[side].at, size: size)
                    taken.append(box.insetBy(dx: -3, dy: -1))
                    func edge(_ t: CGFloat) -> CGFloat { box.minX + (box.width - t) * CGFloat(places[side].edge) / 2 }
                    result.append(Placed(box: box, line: f, name: name, note: note, nameX: edge(nw), noteX: edge(sw), opacity: l.opacity)); break
                }
                if !found { model.sides[l.key] = nil }
            }
            return result
        }
    }
}
