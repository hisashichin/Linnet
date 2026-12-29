import LinnetCore
import SwiftUI

/// 新增最多的一天: the year is a ring of 365 marks, longer the more new species a day brought; it turns and stops at the longest. There
/// the middle opens like a telescope, and the birds of that day come into focus one after another, their names round the barrel.
@MainActor final class ReviewDayModel: ObservableObject {
    struct Bird { let index: Int; let number: Int; let name: String; let picture: ReviewContent.Picture?; let outing: Int; let isNew: Bool; let color: Int }
    struct Shot { let image: CGImage; let soft: CGImage; let bird: CGRect; var aspect: CGFloat { CGFloat(image.width) / CGFloat(image.height) } }
    struct Trip: Identifiable { let id: Int; let trip: YearReview.Day.Trip; let count: Int; let first: Int }
    /// One moment. `year`: the ring of days and the one under the mark; `names`: the ring of birds and which is under the mark;
    /// `iris`: how far the glass is open; `focus` 1 soft … 0 sharp; `full`: the photo over the whole window.
    struct Moment: Equatable { var ring = 1.0, year = 0.0, day = 0.0, names = 1.0, position = 0.0, iris = 1.0, focus = 0.0, full = 0.0
        var date = 1.0, lines: [Double] = [1, 1, 1], trips = 1e9 }
    struct Glass { let center: CGPoint; let radius: CGFloat; let scale: CGFloat }
    struct Hit { let index: Int; let angle: Double; let from, to, height: CGFloat }

    let content: ReviewContent, day: YearReview.Day, birds: [Bird], trips: [Trip]
    /// How far two names are from each other round the glass, in degrees; with enough of them the ring has no end.
    let step: Double, isRound: Bool
    /// The bird it stops at: the last with a photo.
    let last: Int, dayOfYear: Double
    private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800)), glass = Glass(center: .zero, radius: 1, scale: 1)
    @Published private(set) var shots: [Int: Shot] = [:]
    private(set) var moment = Moment() { didSet { picture.send(); let now = Self.told(moment); if now != told { told = now } } }
    /// The same for the words: once they are there only the bird they are about changes them.
    private(set) var told = Moment() { didSet { text.send() } }
    private static func told(_ m: Moment) -> Moment {
        var now = Moment(year: m.year > 0 && m.iris == 0 ? 1 : 0, day: m.day, position: m.position, iris: m.iris > 0 ? 1 : 0, lines: m.lines.map { max(0, min(1, $0)) }, trips: m.trips > 1500 ? 1e9 : max(-1, m.trips))
        if now.year == 0 { now.day = 0 }; return now
    }
    @Published private(set) var isBare = false
    var hits: [Hit] = []
    private var aim: Double?
    private(set) var isTouring = false
    /// Said when the picture has moved, and when the words have changed: what follows the one is not made again for the other.
    let picture = ReviewSignal(), text = ReviewSignal()
    let runner = ReviewRunner()

    init?(_ content: ReviewContent) {
        guard let day = content.review.day, !day.birds.isEmpty else { return nil }
        self.content = content; self.day = day
        let list = day.birds.enumerated().map { i, b in Bird(index: i, number: b.number, name: content.name(b.taxonID), picture: content.picture(b.taxonID, on: day.date), outing: b.outing, isNew: b.isNew, color: (i * 3 + i / 4) % 4) }
        birds = list; step = min(14, 360 / Double(list.count)); isRound = Double(list.count) * step > 345
        last = list.last { $0.picture != nil }?.index ?? list.count - 1
        dayOfYear = Double(YearReview.dayOfYear(day.date))
        trips = Array(day.trips.enumerated().map { o, trip in Trip(id: o, trip: trip, count: list.filter { $0.outing == o }.count, first: list.firstIndex { $0.outing == o } ?? 0) }.filter { $0.count > 0 }.prefix(6))
        layout(grid); rest()
    }
    func load() async {
        for bird in [birds[last]] + birds.filter({ $0.index != last }) {
            guard let picture = bird.picture, shots[bird.index] == nil, let photo = await content.load(picture, pixels: 1200) else { continue }
            let image = photo.image, box = photo.bird ?? CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
            if let soft = await Task.detached(priority: .userInitiated, operation: { Self.soft(image) }).value { shots[bird.index] = Shot(image: image, soft: soft, bird: box) }
        }
    }
    /// The same photo out of focus: small, so that enlarging it does the rest.
    nonisolated static func soft(_ image: CGImage) -> CGImage? {
        let w = 72, h = max(8, 72 * image.height / image.width)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = context.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
        context.interpolationQuality = .high; context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for c in 0..<3 { for _ in 0..<2 {
            let source = (0..<w * h).map { Int(data[$0 * 4 + c]) }
            for y in 0..<h { for x in 0..<w { var sum = 0; for dy in -1...1 { for dx in -1...1 { sum += source[min(h - 1, max(0, y + dy)) * w + min(w - 1, max(0, x + dx))] } }; data[(y * w + x) * 4 + c] = UInt8(sum / 9) } }
        } }
        return context.makeImage()
    }
    func layout(_ grid: ReviewGrid) {
        self.grid = grid; let k = grid.scale, r = (grid.foot - grid.top) / 2 - 25 * k
        glass = Glass(center: CGPoint(x: grid.width - grid.margin - r - 26 * k, y: (grid.top + grid.foot) / 2), radius: r, scale: k)
    }
    static func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }
    var current: Bird { birds[Self.wrap(Int(moment.position.rounded()), birds.count)] }

    /// The first time: the ring turns to the day, the glass opens, and every bird passes once.
    func tour(at t: Double) -> Bool {
        let n = birds.count, arrive = 2100.0, start = arrive + 1650, each = max(110, min(930, 5600 / Double(n))), u = t - start, position: Double, end: Double
        if n <= 14 {
            let k = max(0, min(n - 1, Int((u / each).rounded(.down)))), q = u - Double(k) * each
            position = u < 0 || k == 0 ? 0 : Double(k - 1) + ReviewMotion.turn(q / min(each, 620)); end = start + each * Double(n) + 100
        } else { let lasts = min(5400, max(3200, each * Double(n))); position = Double(n - 1) * ReviewMotion.fly(u / lasts); end = start + lasts }
        let back = t - end, returns = last != n - 1, over = t - arrive
        var m = Moment(); m.position = back > 0 && returns ? ReviewMotion.mix(Double(n - 1), Double(last), ReviewMotion.turn(back / 700)) : position
        m.ring = ReviewMotion.smooth(t / 350); m.year = 1 - ReviewMotion.smooth((over - 120) / 420); m.day = dayOfYear - 495 * (1 - ReviewMotion.spin(t / arrive))
        m.names = ReviewMotion.smooth((over - 420) / 520); m.iris = ReviewMotion.turn((over - 160) / 900); m.focus = 1 - ReviewMotion.smooth((over - 620) / 760)
        m.date = ReviewMotion.smooth(t / 350); m.lines = [t / 420, (over - 210) / 650, (over - 300) / 650]; m.trips = over - 520
        moment = m; isTouring = true
        return t < end + (returns ? 740 : 60)
    }
    func rest() { runner.stop(); isTouring = false; aim = nil; moment = Moment(day: dayOfYear, position: resting ?? Double(last), full: isBare ? 1 : 0) }
    /// Where it was turned to by hand.
    private var resting: Double?
    /// To a bird, along the ring.
    func go(_ to: Double) {
        let from = moment.position, target = isRound ? to : max(0, min(Double(birds.count - 1), to)); aim = target; resting = isRound ? Double(Self.wrap(Int(target.rounded()), birds.count)) : target
        guard abs(target - from) > 0.001 else { return }
        // Turned on while the photo is still going back into the glass, it goes back all the same.
        let lasts = min(1300, 430 + 176 * abs(target - from).squareRoot()), full = moment.full
        runner.run({ [weak self] (t: Double) -> Bool in
            guard let self else { return false }
            var m = moment; m.position = ReviewMotion.mix(from, target, ReviewMotion.turn(t / lasts)); m.full = full * (1 - ReviewMotion.turn(t / Self.opens)); moment = m
            return t < max(lasts, full > 0 ? Self.opens : 0)
        }, end: { [weak self] in
            guard let self else { return }
            moment.position = resting ?? target; moment.full = 0; aim = nil
        })
    }
    func step(_ by: Int) { go((aim ?? moment.position).rounded() + Double(by)) }
    /// The glass opens to the whole window, or closes again.
    func open(_ on: Bool) {
        guard !on || shots[current.index] != nil else { return }
        let from = moment.full; isBare = on
        runner.run({ [weak self] (t: Double) -> Bool in self?.moment.full = ReviewMotion.mix(from, on ? 1 : 0, ReviewMotion.turn(t / Self.opens)); return t < Self.opens }, end: { [weak self] in self?.moment.full = on ? 1 : 0 })
    }
    private static let opens = 820.0
    func putAway() { isBare = false; moment.full = 0 }
    func press(_ p: CGPoint) {
        if isTouring { rest(); return }
        if isBare { open(false); return }
        if inGlass(p) { open(true) } else if let hit = hit(p) { go(Double(hit)) }
    }
    func inGlass(_ p: CGPoint) -> Bool { hypot(p.x - glass.center.x, p.y - glass.center.y) < glass.radius }
    func hit(_ p: CGPoint) -> Int? {
        let x = p.x - glass.center.x, y = p.y - glass.center.y
        return hits.compactMap { h -> (Int, CGFloat)? in
            let c = cos(-h.angle), s = sin(-h.angle), u = -(x * c + y * s), v = -x * s + y * c
            return u > h.from && u < h.to && abs(v) < h.height ? (h.index, abs(v)) : nil
        }.min { $0.1 < $1.1 }?.0
    }
}

/// Everything round and in the glass, one moment of it.
struct ReviewGlass: View {
    let model: ReviewDayModel, moment: ReviewDayModel.Moment, quills: [Int: Image]
    var body: some View { Canvas(opaque: false) { c, size in MainActor.assumeIsolated { draw(c, size) } }.allowsHitTesting(false) }
    private var palette: ReviewPalette { model.content.palette }

    static func lens(_ shot: ReviewDayModel.Shot, _ center: CGPoint, _ R: CGFloat) -> CGRect {
        let b = shot.bird, ar = shot.aspect, cover = 2 * R * max(1, ar), z = max(1, min(2.6, CGFloat(shot.image.width) * 1.15 / cover, 1.24 * R / (b.height * cover / ar), 1.62 * R / (b.width * cover))), w = cover * z, h = w / ar
        return CGRect(x: min(center.x - R, max(center.x + R - w, center.x - b.midX * w)), y: min(center.y - R, max(center.y + R - h, center.y - b.midY * h)), width: w, height: h)
    }
    static func wide(_ shot: ReviewDayModel.Shot, _ size: CGSize) -> CGRect {
        let b = shot.bird, ar = shot.aspect, w = max(size.width, size.height * ar), h = w / ar
        return CGRect(x: min(0, max(size.width - w, size.width / 2 - b.midX * w)), y: min(0, max(size.height - h, size.height * 0.46 - b.midY * h)), width: w, height: h)
    }
    private func draw(_ c: GraphicsContext, _ size: CGSize) {
        let s = moment, g = model.glass, k = g.scale, R = g.radius, o = g.center, n = model.birds.count, mix = { (a: Double, b: Double, t: Double) in ReviewMotion.mix(a, b, t) }, W = size.width, H = size.height
        let u = s.full, wide = 1 - pow(1 - ReviewMotion.clamp(u / 0.42), 1.6), shown = 1 - ReviewMotion.smooth(u * 1.8), whole = CGRect(origin: .zero, size: size)
        let at = Int(s.position.rounded(.down)), part = s.position - Double(at)
        let birds = [(at, -part), (at + 1, 1 - part)].filter { abs($0.1) < 1 && (model.isRound || $0.0 >= 0 && $0.0 < n) }.map { (model.birds[ReviewDayModel.wrap($0.0, n)], $0.1) }
        let halo = Color(review: ReviewPalette.blend(palette.glow, palette.feathers[0], 0.06)), light = birds.reduce(0.0) { $0 + (1 - abs($1.1)) * ($1.0.picture != nil ? 1 : 0.6) }
        // An even light round the glass, so that no dark patch of the photo's own light lies against it.
        if shown > 0, s.iris > 0 {
            var h = c; h.opacity = shown * ReviewMotion.smooth(s.iris * 1.1) * min(1, light)
            h.fill(Path(whole), with: .radialGradient(Gradient(stops: [.init(color: halo.opacity(0.85), location: 0), .init(color: halo.opacity(0.75), location: 0.18), .init(color: halo.opacity(0.45), location: 0.45), .init(color: halo.opacity(0.15), location: 0.75), .init(color: halo.opacity(0), location: 1)]), center: o, startRadius: R * 0.85, endRadius: R * 2.25))
        }
        let radius = R * s.iris
        if radius > 0.5 {
            var open = radius
            if u > 0 {
                // First the photo grows until it fills the window, the circle with it as far as the nearest edge; then the circle goes on past the edges.
                let all = hypot(max(o.x, W - o.x), max(o.y, H - o.y)) + 4, edge = min(o.x, o.y, W - o.x, H - o.y), q = ReviewMotion.clamp((u - 0.42) / 0.58)
                open = u < 0.42 ? mix(R, edge, pow(u / 0.42, 1.6)) : mix(edge, all, q * q * (2.2 - 1.2 * q))
                if wide < 1, let first = birds.first, let shot = model.shots[first.0.index] {
                    let a = Self.lens(shot, o, R), e = Self.wide(shot, size), x = mix(a.minX, e.minX, wide), y = mix(a.minY, e.minY, wide), r = x + mix(a.width, e.width, wide), b = y + mix(a.height, e.height, wide)
                    open = max(R * 0.98, min(open, x > 0 ? o.x - x : 1e9, y > 0 ? o.y - y : 1e9, r < W ? r - o.x : 1e9, b < H ? b - o.y : 1e9))
                }
            }
            var inside = c; inside.clip(to: Path(ellipseIn: CGRect(x: o.x - open, y: o.y - open, width: open * 2, height: open * 2)))
            let back = GraphicsContext.Shading.radialGradient(Gradient(colors: [ReviewPalette.blend(palette.grounds[0], palette.feathers[0], 0.42), ReviewPalette.blend(palette.grounds[0], palette.feathers[0], 0.24), palette.grounds[0]].map { Color(review: $0) }), center: CGPoint(x: o.x + R * 0.2, y: o.y - R * 0.3), startRadius: 0, endRadius: R * 1.1)
            inside.fill(Path(whole), with: back)
            // From one bird to the next: the first runs out of focus and a little aside, the second comes in over it. No edge is ever seen.
            for (i, (bird, away)) in birds.enumerated() {
                let far = abs(away), opacity = i == 0 ? 1 : ReviewMotion.smooth((1 - far - 0.22) / 0.56), dy = away * 0.4 * R, big = (1 + 0.46 * far) * (1 + 0.06 * s.focus), soft = max(s.focus, ReviewMotion.smooth(far / 0.2))
                if opacity <= 0 { continue }
                var p = inside; p.opacity = opacity
                if let shot = model.shots[bird.index] {
                    let a = Self.lens(shot, o, R), e = u > 0 ? Self.wide(shot, size) : a, x = mix(a.minX, e.minX, wide), y = mix(a.minY, e.minY, wide)
                    let box = CGRect(x: o.x + (x - o.x) * big, y: o.y + (y - o.y) * big + dy, width: mix(a.width, e.width, wide) * big, height: mix(a.height, e.height, wide) * big)
                    if soft > 0 { p.draw(Image(decorative: shot.soft, scale: 1).interpolation(.high), in: box) }
                    if soft < 1 { p.opacity = opacity * (1 - soft); p.draw(Image(decorative: shot.image, scale: 1).interpolation(birds.count > 1 || u > 0 && u < 1 ? .medium : .high), in: box) }
                } else {
                    p.fill(Path(whole), with: back); let h = R * 1.92 * big, w = h * 320 / 900
                    p.translateBy(x: o.x, y: o.y + dy); p.rotate(by: .radians(0.42)); p.opacity = opacity * (1 - 0.75 * soft)
                    if let quill = quills[bird.color] { p.draw(quill, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h)) }
                }
            }
            if shown > 0 {
                // A little light caught at the very rim. Nothing dark is laid on the photo.
                var rim = inside; rim.blendMode = .softLight; rim.opacity = shown
                rim.fill(Path(ellipseIn: CGRect(x: o.x - R, y: o.y - R, width: 2 * R, height: 2 * R)), with: .radialGradient(Gradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.05), location: 0.6), .init(color: .white.opacity(0.35), location: 1)]), center: o, startRadius: R * 0.945, endRadius: R))
            }
        }
        guard shown > 0 else { model.hits = []; return }
        let ring = s.ring * shown, warm = Color(review: palette.bright)
        c.stroke(Path(ellipseIn: CGRect(x: o.x - R - 1, y: o.y - R - 1, width: 2 * R + 2, height: 2 * R + 2)), with: .color(.white.opacity(0.28 * ring)), lineWidth: 1.5 * k)
        func pole(_ a: Double, _ r: CGFloat) -> CGPoint { CGPoint(x: o.x + cos(a) * r, y: o.y + sin(a) * r) }
        func mark(_ a: Double, _ r0: CGFloat, _ r1: CGFloat, _ width: CGFloat, _ color: Color, _ opacity: Double) {
            var p = Path(); p.move(to: pole(a, r0)); p.addLine(to: pole(a, r1)); c.stroke(p, with: .color(color.opacity(opacity * ring)), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        if s.year > 0 {
            let review = model.content.review, values = model.day.isMostSeen ? review.speciesByDay : review.newByDay, most = Double(max(1, values.max() ?? 1)), days = values.count
            var quiet = Path(), out = Path(), found = Path()
            func add(_ path: inout Path, _ a: Double, _ to: CGFloat) { path.move(to: pole(a, R + 9 * k)); path.addLine(to: pole(a, to)) }
            for d in 0..<days {
                let a = Double.pi - (Double(d) - s.day) / Double(days) * 2 * .pi, best = d == Int(model.dayOfYear)
                if values[d] > 0 {
                    let to = R + (15 + 40 * (Double(values[d]) / most).squareRoot()) * k
                    if best { mark(a, R + 9 * k, to, 2.8 * k, .white, s.year) } else { add(&found, a, to) }
                } else if review.outingsByDay[d] > 0 { add(&out, a, R + 15 * k) } else { add(&quiet, a, R + 10.5 * k) }
            }
            for (path, width, color) in [(quiet, 1.2, Color.white.opacity(0.2)), (out, 1.4, .white.opacity(0.42)), (found, 1.6, warm.opacity(0.82))] { c.stroke(path, with: .color(color.opacity(s.year * ring)), style: StrokeStyle(lineWidth: width * k, lineCap: .round)) }
            var first = 0; let lengths = YearReview.monthLengths(review.year)
            for m in 1...12 {
                let length = lengths[m - 1], a = Double.pi - (Double(first) + Double(length) / 2 - s.day) / Double(days) * 2 * .pi; first += length
                c.draw(Text(ReviewText.month(m)).font(.system(size: model.grid.pick(11, 12, 15), weight: .semibold)).foregroundStyle(.white.opacity(0.62 * s.year * ring * (1 - ReviewMotion.smooth(s.iris * 3)))), at: pole(a, R - 20 * k))
            }
        }
        var hits: [ReviewDayModel.Hit] = []
        if s.names > 0 {
            let st = model.step * .pi / 180, f0: CGFloat = model.grid.pick(13, 14, 18), f1: CGFloat = model.grid.pick(21, 25, 32), turned = (s.position * st).truncatingRemainder(dividingBy: .pi / 90)
            var ticks = Path(); for i in 0..<180 { let a = Double(i) / 90 * .pi - turned; ticks.move(to: pole(a, R + 8 * k)); ticks.addLine(to: pole(a, R + 10.5 * k)) }
            c.stroke(ticks, with: .color(.white.opacity(0.16 * s.names * ring)), style: StrokeStyle(lineWidth: k, lineCap: .round))
            let low = model.isRound ? Int((s.position - Double(n) / 2).rounded(.down)) + 1 : 0
            for i in low..<(low + n) {
                let bird = model.birds[ReviewDayModel.wrap(i, n)], turn = (Double(i) - s.position) * st, a = Double.pi - turn, e = max(0, 1 - abs(Double(i) - s.position)), near = ReviewMotion.smooth((58 * .pi / 180 - abs(turn)) / (26 * .pi / 180))
                mark(a, R + 8 * k, R + mix(15, 24, e) * k, mix(1.5, 2.8, e) * k, bird.isNew && model.day.isMostSeen || e > 0.5 ? warm : .white, mix(0.55, 1, e) * s.names)
                if near <= 0 { continue }
                let f = mix(f0, f1, e), limit = bird.name.utf8.count > bird.name.count ? (e > 0.5 ? 22 : 14) : 30, name = bird.name.count > limit ? bird.name.prefix(limit - 1) + "…" : Substring(bird.name)
                var t = c; t.translateBy(x: o.x, y: o.y); t.rotate(by: .radians(a + .pi)); let opacity = near * mix(0.58, 1, e) * s.names * ring, x = -(R + mix(24, 34, e) * k)
                let text = t.resolve(AtlasTypesetting.text(String(name)).font(.system(size: f, weight: e > 0.5 ? .bold : .medium)).foregroundStyle(.white.opacity(opacity))), box = text.measure(in: CGSize(width: 900, height: 200))
                t.draw(text, at: CGPoint(x: x, y: 0), anchor: .trailing)
                if e > 0, !model.day.isMostSeen || bird.isNew { t.draw(Text(L("第 \(bird.number.grouped) 种")).font(.system(size: model.grid.pick(12, 13, 16))).foregroundStyle(.white.opacity(opacity * 0.7 * e)), at: CGPoint(x: x - box.width - 10 * k, y: k), anchor: .trailing) }
                hits.append(.init(index: i, angle: turn, from: R + 8 * k, to: -x + box.width + 6, height: max(f * 0.75, min(st * R * 0.5, 16 * k))))
            }
        }
        model.hits = hits
        // The mark that the ring is read by.
        mark(.pi, R - 9 * k, R + 4 * k, 3 * k, warm, 1)
    }
}

struct ReviewDayPage: View {
    @ObservedObject var model: ReviewDayModel
    let wordsGone: Bool
    @State private var turned: CGFloat = 0
    @State private var quills: [Int: Image] = [:]
    private var palette: ReviewPalette { model.content.palette }

    var body: some View {
        let grid = model.grid, bare = model.isBare
        ZStack(alignment: .topLeading) {
            palette.ground
            ReviewPart(model.picture) { ReviewLightView(content: model.content, picture: model.current.picture).opacity(ReviewMotion.smooth(model.moment.iris * 1.2)) }
            LinearGradient(stops: ReviewShade.stops(palette.grounds[1], from: 0.86, to: 0.3, between: 0, and: 0.62), startPoint: .leading, endPoint: .trailing)
            ReviewPart(model.picture) { ReviewGlass(model: model, moment: model.moment, quills: quills) }
            Color.clear.contentShape(.rect)
                .onContinuousHover { phase in
                    guard case .active(let p) = phase, !model.runner.isRunning else { return }
                    (model.isBare || model.inGlass(p) && model.shots[model.current.index] != nil || model.hit(p) != nil ? NSCursor.pointingHand : NSCursor.arrow).set()
                }
                .onTapGesture(coordinateSpace: .local) { model.press($0) }
            Group { ReviewPart(model.text) { words(model.told) }; ReviewPart(model.text) { trips(model.told) } }.opacity(wordsGone || bare ? 0 : 1).animation(.easeOut(duration: 0.25), value: bare)
            if bare { ReviewCaption(title: model.current.name, note: L("第 \(model.current.number.grouped) 种"), grid: grid) { model.open(false) }.transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.25), value: bare)
        .frame(width: model.grid.width, height: model.grid.height, alignment: .topLeading).clipped()
        .onAppear { if model.birds.contains(where: { $0.picture == nil }) { for i in 0..<4 { quills[i] = Self.quill(palette, i) } } }
    }
    static func quill(_ palette: ReviewPalette, _ color: Int) -> Image? {
        let renderer = ImageRenderer(content: ReviewQuill(palette: palette, color: color).frame(width: 320, height: 900)); renderer.scale = 1.5
        return renderer.cgImage.map { Image(decorative: $0, scale: 1.5) }
    }

    private func rise(_ q: Double, _ way: CGFloat = 14) -> (CGFloat, Double) { ((1 - ReviewMotion.out(q, 3.4)) * way, ReviewMotion.smooth(q * 1.2)) }
    private func words(_ m: ReviewDayModel.Moment) -> some View {
        let grid = model.grid, day = model.day, a = rise(m.lines[1]), b = rise(m.lines[2])
        let at = YearReview.monthDay(m.year > 0 && m.iris == 0 ? Int(m.day.rounded()) : Int(model.dayOfYear), year: model.content.review.year)
        let note = [ReviewText.weekday(day.date), day.isMostSeen ? (day.new > 0 ? L("其中新增 \(day.new) 种") : L("没有新增")) : day.isFirst ? L("图鉴的第一天") : L("共看到 \(day.seen) 种")].joined(separator: " · ")
        return ZStack(alignment: .topLeading) {
            Color.clear
            ReviewLine(text: day.isMostSeen ? L("看到鸟种最多的一天") : L("新增最多的一天"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine)
            ReviewLargeLine(parts: ReviewText.large(month: at.month, day: at.day), size: grid.numberSize, unit: grid.unitSize, x: grid.margin, y: grid.numberLine).opacity(ReviewMotion.smooth(m.lines[0] * 1.2))
            ReviewLine(text: day.isMostSeen ? L("看到 \(day.seen) 种") : L("新增 \(day.new) 种"), size: grid.leadSize, weight: .semibold, x: grid.margin, y: grid.leadLine).offset(y: a.0).opacity(a.1)
            ReviewLine(text: note, size: grid.noteSize, color: .white.opacity(0.72), x: grid.margin, y: grid.noteLine).offset(y: b.0).opacity(b.1)
        }
        .allowsHitTesting(false)
    }
    /// The outings of the day in words alone: from when to when, where, how long and how many.
    private func trips(_ m: ReviewDayModel.Moment) -> some View {
        let grid = model.grid, n = model.trips.count, span = n == 1 ? 5 : n <= 4 ? 3 : 2, big: CGFloat = n <= 4 ? grid.pick(23, 28, 38) : grid.pick(17, 22, 30), current = model.current.outing
        return ForEach(Array(model.trips.enumerated()), id: \.element.id) { i, item in
            let up = rise((m.trips - Double(i) * 110) / 650), on = item.id == current
            ReviewTrip(grid: grid, when: ReviewText.hours(item.trip.start, item.trip.minutes), place: locationNameParts(item.trip.place).primary,
                       note: [item.trip.minutes.map { L("\($0) 分钟") }, model.day.isMostSeen ? L("\(item.count) 种") : L("新增 \(item.count) 种")].compactMap { $0 }.joined(separator: " · "),
                       big: big, lit: lit(item, m.position), on: on, x: grid.x(i * span), width: grid.span(span)) { model.go(Double(item.first)) }
                .offset(y: up.0).opacity(up.1)
        }
    }
    /// How many of an outing's birds have passed.
    private func lit(_ item: ReviewDayModel.Trip, _ position: Double) -> CGFloat {
        let n = Double(model.birds.count), x = (position.truncatingRemainder(dividingBy: n) + n).truncatingRemainder(dividingBy: n)
        func full(_ v: Double) -> Double { ReviewMotion.clamp((v + 1 - Double(item.first)) / Double(item.count)) }
        return x > n - 1 ? ReviewMotion.mix(full(n - 1), full(0), ReviewMotion.smooth(x - n + 1)) : full(x)
    }
}
private struct ReviewTrip: View {
    let grid: ReviewGrid
    let when: String?, place: String, note: String
    let big: CGFloat, lit: CGFloat, on: Bool, x: CGFloat, width: CGFloat
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        let bright = on || hovered, first = when ?? place
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                Color.clear
                ReviewBar(lit: lit)
                ReviewLine(text: first, styled: when == nil ? AtlasTypesetting.text(place) : Text(first).monospacedDigit(), size: big, weight: .semibold, tracking: when == nil ? 0 : -0.02 * big, color: .white.opacity(bright ? 1 : 0.55), x: 0, y: grid.pick(25, 32, 45), limit: width)
                if when != nil { ReviewLine(text: place, styled: AtlasTypesetting.text(place), size: grid.pick(13, 15, 19), weight: .medium, color: .white.opacity(bright ? 0.9 : 0.5), x: 0, y: grid.pick(42, 55, 76), limit: width) }
                ReviewLine(text: note, size: grid.pick(11.5, 13, 16), color: .white.opacity(bright ? 0.66 : 0.4), x: 0, y: when == nil ? grid.pick(42, 55, 76) : grid.pick(57, 75, 103), limit: width)
            }
            .contentShape(.rect)
        }
        .buttonStyle(ReviewPlainStyle()).onHover { hovered = $0 }.frame(width: width, height: grid.column).offset(x: x, y: grid.row).animation(.easeOut(duration: 0.25), value: bright)
    }
}
