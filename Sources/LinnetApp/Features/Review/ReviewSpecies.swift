import LinnetCore
import SwiftUI

/// 今年看到多少种鸟: a flock comes over and settles into the number of species seen, one round picture for each. Then those known before
/// step back and fly off, and the new ones gather into their own number. The switch at the upper left goes from one to the other.
@MainActor final class ReviewSpeciesModel: ObservableObject {
    enum Mode { case all, new }
    struct Bird { let k: Int; let seen: YearReview.Seen; let color: Int; var home = CGPoint.zero; var own: CGPoint? = nil; var leaves = 0.0, lasts = 1.0, from = CGPoint.zero, vx = 0.0, vy = 0.0 }
    struct Disc { let k: Int; let at: CGPoint; let r: CGFloat; let opacity: Double; var glint = 0.0 }
    struct Wing { let at: CGPoint; let turn: Double; let size: Double; let beat: Double; let opacity: Double }
    struct Moment { var discs: [Disc] = [], wings: [Wing] = [], told = Told() }
    /// What the words say meanwhile; how far those of the new ones, the comparison and the months have come.
    struct Told: Equatable { var months = [Int](repeating: 0, count: 12), new = 0, saysNew = false, compares = false, showsMonths = false }
    struct Times { var one = 0.0, dim = 0.0, go = 0.0, move = 0.0, end = 0.0 }

    let content: ReviewContent
    var review: YearReview { content.review }
    private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    private(set) var birds: [Bird] = [], discAll: CGFloat = 0, discNew: CGFloat = 0
    private(set) var times = Times()
    private var W: CGFloat = 1280, H: CGFloat = 800
    /// Some are known from before, so there are two numbers to go between.
    let isTwo: Bool, isFew: Bool
    let allLayout: ReviewNumber.Layout; private let newLayout: ReviewNumber.Layout
    private(set) var moment = Moment() { didSet { picture.send(); if moment.told != told { told = moment.told } } }
    private(set) var told = Told() { didSet { text.send() } }
    @Published private(set) var mode = Mode.new
    @Published var over: Int?
    @Published var overMonth: Int?
    /// Whose photo is over the page, and whether it fills the window: it grows out of the bird's place and goes back into it.
    @Published private(set) var opened: Int?
    @Published private(set) var isGrown = false
    private var isClosing = false
    /// Whose light lies over the page while nothing is pointed at.
    let resting: ReviewContent.Picture?
    /// Said when the picture has moved, and when the words have changed: what follows the one is not made again for the other.
    let picture = ReviewSignal(), text = ReviewSignal()
    let runner = ReviewRunner()

    init(_ content: ReviewContent, all: ReviewNumber.Layout, new: ReviewNumber.Layout) {
        self.content = content; allLayout = all; newLayout = new
        let seen = content.review.seen, fresh = seen.filter { $0.number != nil }.count
        isTwo = fresh > 0 && fresh < seen.count; isFew = (isTwo ? fresh : seen.count) < 20
        birds = seen.enumerated().map { Bird(k: $0.offset, seen: $0.element, color: ($0.offset * 7 + $0.offset / 3) % 4) }
        resting = seen.lazy.filter { $0.number != nil || fresh == 0 }.compactMap { content.picture($0.taxonID) }.first
        layout(grid); rest()
    }
    private static let cross = 2150.0
    private static let way: [CGPoint] = [(-0.22, 0.74), (0.02, 0.60), (0.20, 0.27), (0.44, 0.30), (0.66, 0.47), (0.86, 0.40), (1.12, 0.16), (1.34, 0.02)].map { CGPoint(x: $0.0, y: $0.1) }

    func layout(_ grid: ReviewGrid) {
        self.grid = grid; W = grid.width; H = grid.height
        let box = CGRect(x: grid.margin, y: grid.top + grid.pick(56, 62, 80), width: grid.width - 2 * grid.margin, height: grid.foot - grid.top - grid.pick(56, 64, 86))
        let all = ReviewNumber.places(allLayout, in: box); discAll = all.size
        for (i, p) in all.at.enumerated() where i < birds.count { birds[i].home = p }
        let fresh = birds.indices.filter { !isTwo || birds[$0].seen.number != nil }
        if isFew {
            // Too few to write a number with: large pictures, and the number beside them. They begin under the words at the upper right,
            // where the written number does too.
            let x0 = grid.x(4), y0 = box.minY, w = grid.width - grid.margin - x0, h = grid.foot - y0, g = grid.gutter, n = fresh.count
            var best = -1.0, columns = 1, side: CGFloat = 0
            for k in 1...max(1, n) {
                let rows = (n + k - 1) / k, q = min((w - CGFloat(k - 1) * g) / CGFloat(k), (h - CGFloat(rows - 1) * g) / CGFloat(rows), grid.column * 2 + g), f = q * (1 - CGFloat(k * rows - n) * 0.05)
                if f > best + 0.5 { best = f; columns = k; side = q }
            }
            discNew = side
            for (i, b) in fresh.enumerated() {
                let p = CGPoint(x: x0 + CGFloat(i % columns) * (side + g) + side / 2, y: y0 + CGFloat(i / columns) * (side + g) + side / 2)
                birds[b].own = p; if !isTwo { birds[b].home = p; discAll = side }
            }
        } else {
            let own = isTwo ? ReviewNumber.places(newLayout, in: box) : all; discNew = own.size
            for (i, b) in fresh.enumerated() where i < own.at.count { birds[b].own = own.at[i] }
        }
        plan()
    }

    // MARK: The way of the flock

    /// In low from the left, up over the page, a dip, and away to the upper right. Each bird keeps its place along and across that way, so
    /// the flock bends as it turns.
    private func way(_ s: Double) -> CGPoint {
        if s < 0 || s > 0.999 { let a = s < 0 ? 0 : 0.999, p = way(a), q = way(s < 0 ? 0.004 : 0.995), k = (s - a) / (s < 0 ? 0.004 : -0.004); return CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k) }
        let u = s * Double(Self.way.count - 1), i = Int(u), t = u - Double(i)
        func g(_ k: Int) -> CGPoint { Self.way[max(0, min(Self.way.count - 1, k))] }
        func c(_ a: Double, _ b: Double, _ d: Double, _ e: Double) -> Double { let x = 2 * b + (d - a) * t, y = (2 * a - 5 * b + 4 * d - e) * t * t, z = (3 * b - a - 3 * d + e) * t * t * t; return 0.5 * (x + y + z) }
        let a = g(i - 1), b = g(i), d = g(i + 1), e = g(i + 2)
        return CGPoint(x: c(a.x, b.x, d.x, e.x), y: c(a.y, b.y, d.y, e.y))
    }
    private static func bell(_ a: Int, _ b: Int) -> Double { let u = (-2 * log(max(1e-6, ReviewMotion.random(a)))).squareRoot(); return max(-2.1, min(2.1, u * cos(6.2832 * ReviewMotion.random(b)))) }
    private func flock(_ k: Int, _ t: Double) -> CGPoint {
        let along = Self.bell(k, k + 1700), across = Self.bell(k + 3100, k + 5200)
        let s = 1 - pow(1 - ReviewMotion.clamp(t / Self.cross), 1.32) + along * 0.042, a = way(s), b = way(s + 0.012), dx = (b.x - a.x) * W, dy = (b.y - a.y) * H, h = max(0.01, hypot(dx, dy))
        let wide = H * 0.062 * (1 + 0.42 * sin(t * 0.0027 + along * 1.1)), off = across * wide + sin(t * 0.0046 + along * 2.4) * H * 0.022
        return CGPoint(x: a.x * W - dy / h * off, y: a.y * H + dx / h * off + sin(t * 0.006 + Double(k)) * 2.2)
    }
    /// When each leaves the flock, a little before it is over its place.
    private func plan() {
        let lead = W * 0.07; var last = 0.0
        for i in birds.indices {
            let k = birds[i].k, home = birds[i].home; var lo = 0.0, hi = Self.cross * 1.1
            for _ in 0..<16 { let m = (lo + hi) / 2; if flock(k, m).x < home.x - lead - discAll * 0.4 { lo = m } else { hi = m } }
            let t = lo + (ReviewMotion.random(k + 77) - 0.3) * 170, p = flock(k, t), q = flock(k, t + 8)
            birds[i].leaves = t; birds[i].from = p; birds[i].vx = (q.x - p.x) / 8; birds[i].vy = (q.y - p.y) / 8
            birds[i].lasts = min(1250, 560 + hypot(home.x - p.x, home.y - p.y) * 1.25 + ReviewMotion.random(k + 9) * 170); last = max(last, t + birds[i].lasts)
        }
        let one = last - 120
        times = isTwo ? Times(one: one, dim: one + 380, go: one + 760, move: one + 960, end: one + 3150) : Times(one: one, dim: one, go: 0, move: 0, end: one + 950)
    }
    private struct Landing { var at: CGPoint; var turn: Double; var bird: Double; var open: Double; var beat: Double }
    /// From the flock's own speed to a standstill, coming in from a little above.
    private func landing(_ b: Bird, _ t: Double) -> Landing {
        let q = (t - b.leaves) / b.lasts
        if q <= 0 { let p = flock(b.k, t), n = flock(b.k, t + 12); return Landing(at: p, turn: atan2(n.y - p.y, n.x - p.x), bird: 1, open: 0, beat: 0.75) }
        let slow = 1.9
        func at(_ c: Double) -> CGPoint {
            let u = 1 - pow(1 - ReviewMotion.clamp(c), slow), u2 = u * u, u3 = u2 * u, h0 = 2 * u3 - 3 * u2 + 1, h1 = u3 - 2 * u2 + u, h2 = 3 * u2 - 2 * u3, h3 = u3 - u2, k = b.lasts / slow
            let x = h0 * b.from.x + h1 * b.vx * k, y = h0 * b.from.y + h1 * b.vy * k
            return CGPoint(x: x + h2 * b.home.x + h3 * 26, y: y + h2 * b.home.y + h3 * 70)
        }
        let p = at(q), n = at(q + 0.02), large = discAll > 30
        return Landing(at: p, turn: atan2(n.y - p.y, n.x - p.x) * (1 - ReviewMotion.smooth(q * 1.2)), bird: 1 - ReviewMotion.smooth((q - 0.66) / 0.2), open: ReviewMotion.out((q - 0.7) / (large ? 0.75 : 0.42), large ? 4 : 3), beat: q < 0.35 ? 0.5 : q < 0.62 ? 0.22 : 1)
    }
    private func wing(_ k: Int, _ p: CGPoint, _ turn: Double, _ size: Double, _ beat: Double, _ opacity: Double, _ t: Double) -> Wing {
        let f = sin(t * (0.0185 + ReviewMotion.random(k + 3) * 0.006) + ReviewMotion.random(k) * 6.283) * beat
        return Wing(at: p, turn: max(-0.55, min(0.55, turn * 0.6)), size: size, beat: 0.42 + 0.58 * f, opacity: opacity)
    }
    /// Up and off to the right; or home again, the other way round.
    private func away(_ b: Bird, _ q: Double, fade: Double, size: Double, back: Bool, _ t: Double, into m: inout Moment) {
        let r1 = ReviewMotion.random(b.k + 61), r2 = ReviewMotion.random(b.k + 62)
        func at(_ u: Double) -> CGPoint {
            let e = pow(ReviewMotion.clamp(u), 2.1), x = b.home.x + W * (0.62 + 0.55 * r1) * e, y = b.home.y - H * (0.3 + 0.42 * r2) * pow(ReviewMotion.clamp(u), 1.75)
            return CGPoint(x: x + sin(u * 5 + r1 * 6) * 10 * u, y: y - sin(u * 4 + r1 * 4) * 14 * u)
        }
        let p = at(q), n = at(q + 0.02), up = ReviewMotion.smooth(q / 0.16)
        if up < 1 { m.discs.append(Disc(k: b.k, at: p, r: discAll / 2 * (1 - 0.6 * up), opacity: fade * (1 - up))) }
        if up > 0 { m.wings.append(wing(b.k, p, atan2(n.y - p.y, n.x - p.x) * (back ? -1 : 1), size * (0.6 + 0.4 * up) * (1 + 0.25 * pow(q, 2.1)), back ? 0.7 : 1, up * 0.95 * (1 - ReviewMotion.smooth((q - 0.72) / 0.28)), t)) }
    }
    private func size(_ k: Int) -> Double { (0.40 + ReviewMotion.random(k + 33) * 0.26) * W / 1280 }

    // MARK: Its moments

    private var newMonths: [Int] { review.months.map(\.new) }
    private var seenMonths: [Int] { review.months.map(\.species) }
    /// `again`: the new ones gather from the whole number, without the flock coming first.
    private func play(_ t: Double, again: Bool = false) -> Moment {
        var m = Moment(), scale = W / 1280; if discAll > 30 { scale *= 1.45 }
        let fade = again ? 1 : 1 - 0.62 * ReviewMotion.smooth((t - times.dim) / 360)
        for b in birds where isTwo && b.seen.number == nil {
            let lift = times.go + (1 - b.home.x / W) * 420 + ReviewMotion.random(b.k + 15) * 260, q = (t - lift) / 1250
            if q <= 0 {
                let r = landing(b, again ? 1e9 : t)
                if r.bird > 0.01 { m.wings.append(wing(b.k, r.at, r.turn, size(b.k) * (0.55 + 0.45 * r.bird), r.beat, r.bird * 0.95, t)) }
                if r.open > 0.01 { m.discs.append(Disc(k: b.k, at: r.at, r: discAll / 2 * (0.3 + 0.7 * r.open), opacity: fade * min(1, r.open * 1.5))) }
            } else if q < 1 { away(b, q, fade: fade, size: size(b.k), back: false, t, into: &m) }
        }
        for b in birds where !isTwo || b.seen.number != nil {
            let own = b.own ?? b.home, go = times.move + own.x / W * 520 + ReviewMotion.random(b.k + 77) * 110, q = isTwo ? (t - go) / 1180 : -1
            let month = (Int(b.seen.first.dropFirst(5).prefix(2)) ?? 1) - 1, g = (t - (times.end - 900)) / 900 - own.x / W * 0.62, glint = g > 0 && g < 0.38 ? sin(g / 0.38 * .pi) : 0
            if q <= 0 {
                let r = landing(b, again ? 1e9 : t)
                if r.bird > 0.01 { m.wings.append(wing(b.k, r.at, r.turn, size(b.k) * scale / (W / 1280) * (0.55 + 0.45 * r.bird), r.beat, r.bird, t)) }
                if r.open > 0.01 { m.discs.append(Disc(k: b.k, at: r.at, r: discAll / 2 * (0.24 + 0.76 * r.open), opacity: min(1, r.open * 1.7), glint: isTwo ? 0 : glint)) }
                if !isTwo, t > b.leaves + b.lasts * 0.9 { m.told.new += 1; m.told.months[month] += 1 }
            } else {
                let e = ReviewMotion.glide(q), dx = own.x - b.home.x, dy = own.y - b.home.y, far = max(1, hypot(dx, dy)), arc = sin(.pi * e) * min(46, far * 0.16) * (ReviewMotion.random(b.k + 5) > 0.5 ? 1 : -1)
                let s = ReviewMotion.mix(discAll, discNew, ReviewMotion.glide((q - 0.06) / 0.94))
                m.discs.append(Disc(k: b.k, at: CGPoint(x: b.home.x + dx * e - dy / far * arc, y: b.home.y + dy * e + dx / far * arc), r: s / 2, opacity: 1, glint: glint))
                if q > 0.72 { m.told.new += 1; m.told.months[month] += 1 }
            }
        }
        m.told.saysNew = t >= times.dim; m.told.compares = t >= times.end - 700; m.told.showsMonths = t >= (isTwo ? times.dim : 350)
        return m
    }
    private func whole(_ mode: Mode) -> Moment {
        var m = Moment(); m.told.new = review.totals.new; m.told.saysNew = true; m.told.compares = true; m.told.showsMonths = true
        for b in birds {
            if mode == .all || !isTwo { m.discs.append(Disc(k: b.k, at: b.home, r: discAll / 2, opacity: 1)) } else if b.seen.number != nil { m.discs.append(Disc(k: b.k, at: b.own ?? b.home, r: discNew / 2, opacity: 1)) }
        }
        m.told.months = mode == .all ? seenMonths : newMonths
        return m
    }
    /// Left half way it ends as if it had been seen through.
    private var isTouring = false
    func tour(at t: Double) -> Bool { isTouring = true; moment = play(t); let now: Mode = isTwo && t < times.move ? .all : .new; if now != mode { mode = now }; return t < times.end + 60 }
    func open(_ k: Int) { guard opened == nil else { return }; over = nil; opened = k }
    func grow() { if opened != nil, !isClosing, !isGrown { withAnimation(ReviewFill.motion) { isGrown = true } } }
    func close() {
        guard opened != nil, !isClosing else { return }
        isClosing = true; withAnimation(ReviewFill.motion) { isGrown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + (ReviewFill.motion == nil ? 0 : ReviewFill.lasts)) { [weak self] in if self?.isClosing == true { self?.putAway() } }
    }
    func putAway() { opened = nil; isGrown = false; isClosing = false }
    func rest() { runner.stop(); if isTouring { isTouring = false; mode = .new }; moment = whole(mode) }

    private static let homeward = 1750.0
    func go(_ mode: Mode) {
        guard mode != self.mode, isTwo else { return }
        self.mode = mode; over = nil; overMonth = nil
        let from = moment.told.months, to = mode == .all ? seenMonths : newMonths
        runner.run({ [weak self] t in
            guard let self else { return false }
            var m = mode == .all ? home(t) : play(times.go + t * 1.12, again: true)
            m.told.saysNew = true; m.told.compares = true; m.told.showsMonths = true; let e = ReviewMotion.out(t / 1100)
            m.told.months = zip(from, to).map { Int(ReviewMotion.mix(Double($0), Double($1), e).rounded()) }
            moment = m
            return mode == .all ? t < Self.homeward : times.go + t * 1.12 < times.end + 60
        }, end: { [weak self] in self?.rest() })
    }
    /// Back to everything: the new ones shrink into their places and the others fly home.
    private func home(_ t: Double) -> Moment {
        var m = Moment()
        for b in birds {
            if let own = b.own {
                let q = (t - own.x / W * 200 - ReviewMotion.random(b.k + 77) * 80) / 1080, e = ReviewMotion.glide(q), dx = b.home.x - own.x, dy = b.home.y - own.y, far = max(1, hypot(dx, dy)), arc = sin(.pi * e) * min(46, far * 0.16) * (ReviewMotion.random(b.k + 5) > 0.5 ? 1 : -1)
                m.discs.append(Disc(k: b.k, at: CGPoint(x: own.x + dx * e - dy / far * arc, y: own.y + dy * e + dx / far * arc), r: ReviewMotion.mix(discNew, discAll, ReviewMotion.glide(q * 1.06)) / 2, opacity: 1))
            } else {
                let q = (t - 60 - b.home.x / W * 330 - ReviewMotion.random(b.k + 15) * 230) / 1080
                if q > 0 { away(b, 1 - ReviewMotion.clamp(q), fade: 1, size: size(b.k), back: true, t, into: &m) }
            }
        }
        m.told.new = review.totals.new
        return m
    }

    // MARK: Pointed at

    func bird(at p: CGPoint) -> Int? {
        guard !runner.isRunning else { return nil }
        let r = (mode == .all ? discAll : discNew) * 0.62
        return moment.discs.min { hypot($0.at.x - p.x, $0.at.y - p.y) < hypot($1.at.x - p.x, $1.at.y - p.y) }.flatMap { hypot($0.at.x - p.x, $0.at.y - p.y) < r ? $0.k : nil }
    }
    func disc(_ k: Int) -> Disc? { moment.discs.first { $0.k == k } }
    func isBright(_ k: Int) -> Bool {
        guard let month = overMonth else { return true }
        return mode == .all ? birds[k].seen.months >> month & 1 == 1 : Int(birds[k].seen.first.dropFirst(5).prefix(2)) == month + 1
    }
}

struct ReviewSpeciesPage: View {
    @ObservedObject var model: ReviewSpeciesModel
    @ObservedObject var content: ReviewContent
    let wordsGone: Bool
    @State private var measured: [ReviewSpeciesModel.Mode: CGRect] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            content.palette.ground
            ReviewLightView(content: content, picture: (model.over ?? model.opened).flatMap { content.picture(model.birds[$0].seen.taxonID) } ?? model.resting)
            Color(review: ReviewPalette.blend(content.palette.grounds[1], content.palette.deep, 0.1), 0.35)
            ReviewPart(model.picture) {
                let m = model.moment
                Canvas(opaque: false) { context, _ in MainActor.assumeIsolated { draw(context, m) } }.allowsHitTesting(false)
            }
            Color.clear.contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { let k = model.bird(at: p); if k != model.over { model.over = k }; (k == nil ? NSCursor.arrow : NSCursor.pointingHand).set() } else { model.over = nil }
                }
                .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                    if model.runner.isRunning { model.rest() } else if let k = model.bird(at: tap.location), content.picture(model.birds[k].seen.taxonID) != nil { model.open(k) }
                })
            Group { ReviewPart(model.text) { words }; ReviewPart(model.text) { months } }.opacity(wordsGone ? 0 : 1)
            plate
            if let k = model.opened, let disc = model.disc(k), let picture = content.picture(model.birds[k].seen.taxonID) {
                ReviewFill(content: content, picture: picture, from: CGRect(x: disc.at.x - disc.r, y: disc.at.y - disc.r, width: 2 * disc.r, height: 2 * disc.r), title: content.name(model.birds[k].seen.taxonID),
                           note: model.birds[k].seen.number.map { L("第 \($0.grouped) 种") } ?? L("这一年看到 \(model.birds[k].seen.days) 天"), grid: model.grid, open: model.isGrown, ready: model.grow, close: model.close).id(k)
            }
        }
        .frame(width: model.grid.width, height: model.grid.height, alignment: .topLeading).clipped()
    }

    private func draw(_ c: GraphicsContext, _ m: ReviewSpeciesModel.Moment) {
        let warm = Color(review: ReviewPalette.blend(content.palette.quill, content.palette.bright, 0.5))
        for d in m.discs {
            let bird = model.birds[d.k], lit = model.isBright(d.k), raised = model.over == d.k, r = d.r * (raised ? (d.r < 20 ? 1.5 : 1.06) : 1), box = CGRect(x: d.at.x - r, y: d.at.y - r, width: 2 * r, height: 2 * r)
            if raised { continue }
            paint(c, bird, box, d.opacity * (lit ? 1 : 0.14))
            if d.glint > 0.01 { var g = c; g.blendMode = .plusLighter; g.fill(Path(ellipseIn: box), with: .color(warm.opacity(d.glint * 0.34))) }
        }
        for w in m.wings { ReviewBird.draw(c, at: w.at, turn: w.turn, size: w.size, beat: w.beat, opacity: w.opacity, color: warm) }
        // The one under the pointer lies over the rest.
        if let k = model.over, let d = model.disc(k) {
            let r = d.r * (d.r < 20 ? 1.5 : 1.06), box = CGRect(x: d.at.x - r, y: d.at.y - r, width: 2 * r, height: 2 * r)
            paint(c, model.birds[k], box, 1); c.stroke(Path(ellipseIn: box.insetBy(dx: -1, dy: -1)), with: .color(.white.opacity(0.9)), lineWidth: 2)
        }
    }
    private func paint(_ c: GraphicsContext, _ bird: ReviewSpeciesModel.Bird, _ box: CGRect, _ opacity: Double) {
        var c = c; c.opacity = opacity
        if let image = content.discs[bird.seen.taxonID] { c.draw(Image(decorative: image, scale: 1).interpolation(.high), in: box); return }
        c.fill(Path(ellipseIn: box), with: .color(content.palette.feather(bird.color)))
        if box.width > 60 { ReviewPlume.draw(c, in: box, palette: content.palette, flipped: bird.k % 2 == 1) }
    }

    private var words: some View {
        let grid = model.grid, m = model.told, review = model.review, total = review.seen.count, right = grid.width - grid.margin, all = model.mode == .all && model.isTwo
        let small: CGFloat = grid.pick(13, 14, 18), height: CGFloat = grid.pick(26, 28, 34)
        return ZStack(alignment: .topLeading) {
            Color.clear
            // Without the numbers: the page is one itself.
            if model.isTwo {
                HStack(spacing: 0) {
                    choice(.all, L("看到", as: "switch"), small).accessibilityLabel(L("看到 \(total.grouped) 种"))
                    choice(.new, L("新增", as: "switch"), small).accessibilityLabel(L("新增 \(review.totals.new.grouped) 种")).opacity(m.saysNew ? 1 : 0)
                }
                .frame(height: height)
                .background(alignment: .leading) {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 8).fill(Color(review: content.palette.deep, 0.55))
                        if let box = measured[model.mode] { RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.18)).frame(width: box.width - 6, height: height - 6).offset(x: box.minX + 3, y: 3) }
                    }
                    .opacity(m.saysNew ? 1 : 0).animation(ReviewSpeciesPage.slide(reduceMotion), value: model.mode)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: m.saysNew).coordinateSpace(.named("switch"))
                .reviewPlaced(x: grid.margin - 12, baseline: grid.titleLine)
            } else {
                ReviewLine(text: m.saysNew && review.isFirstYear ? L("看到的都是新增") : L("看到", as: "switch"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine)
            }
            if model.isFew {
                let few = model.isTwo ? review.totals.new : total
                Group {
                    ReviewLine(text: few.grouped, size: grid.numberSize, weight: .bold, tracking: -0.045 * grid.numberSize, x: grid.margin, y: grid.numberLine)
                    ReviewLine(text: L("种"), size: grid.unitSize, weight: .semibold, x: grid.margin + ReviewInk.edges(few.grouped, size: grid.numberSize, weight: .bold, tracking: -0.045 * grid.numberSize).width + grid.unitSize * 0.28, y: grid.numberLine)
                }.opacity(m.saysNew && !all ? 1 : 0)
            }
            Group {
                ReviewLine(text: review.isFirstYear ? L("图鉴的第一年") : review.totals.new == 0 ? L("没有新增") : L("图鉴从 \((review.lifeCount - review.totals.new).grouped) 种到 \((review.lifeCount - review.totals.new + m.new).grouped) 种"), size: grid.titleSize, weight: .semibold, x: right, y: grid.titleLine, trailing: true)
                if let before = review.before { compare(ReviewText.before(review, L("新增 \(before.new.grouped) 种")), review.totals.new - before.new, m.compares, y: grid.titleLine + CGFloat(grid.pick(24, 24, 32))) }
            }.opacity(m.saysNew && !all ? 1 : 0)
            if model.isTwo, let before = review.before { compare(ReviewText.before(review, L("\(before.species.grouped) 种")), total - before.species, true, y: grid.titleLine).opacity(all && m.saysNew ? 1 : 0) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: m.saysNew).animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: model.mode)
    }
    static func slide(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .timingCurve(0.42, 0, 0.16, 1, duration: 0.42) }
    private func choice(_ mode: ReviewSpeciesModel.Mode, _ text: String, _ size: CGFloat) -> some View {
        Button { if model.runner.isRunning { model.rest() }; model.go(mode) } label: {
            Text(text).font(.system(size: size, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(model.mode == mode || !model.told.saysNew ? 1 : 0.66)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(ReviewPlainStyle()).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("switch")) } action: { measured[mode] = $0 }
    }
    private func compare(_ text: String, _ delta: Int, _ shown: Bool, y: CGFloat) -> some View {
        let grid = model.grid, right = grid.width - grid.margin
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text).font(.system(size: grid.noteSize)).foregroundStyle(.white.opacity(0.72))
            ReviewDelta(value: delta, size: grid.noteSize, palette: content.palette).opacity(shown ? 1 : 0).animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: shown)
        }
        .fixedSize().alignmentGuide(.leading) { $0.width - right }.alignmentGuide(.top) { $0[.firstTextBaseline] - y }
    }
    private var months: some View {
        let grid = model.grid, m = model.told, most = m.months.max() ?? 0
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(0..<12, id: \.self) { i in
                let n = m.months[i], quiet = n == 0
                VStack(spacing: grid.pick(3, 4, 6)) {
                    Text(verbatim: "\(n)").font(.system(size: grid.pick(18, 24, 30), weight: .semibold)).monospacedDigit().foregroundStyle(quiet ? .white.opacity(0.32) : n == most ? Color(review: content.palette.bright) : .white)
                    Text(ReviewText.month(i + 1)).font(.system(size: grid.pick(11, 12, 15))).foregroundStyle(.white.opacity(quiet ? 0.4 : 0.72))
                }
                .frame(width: grid.column, height: grid.column, alignment: .top).padding(.top, grid.pick(9, 10, 14)).contentShape(.rect)
                .onHover { inside in if !quiet, !model.runner.isRunning { model.overMonth = inside ? i : model.overMonth == i ? nil : model.overMonth } }
                .offset(x: grid.x(i), y: grid.row)
            }
        }
        .opacity(m.showsMonths ? 1 : 0).animation(reduceMotion ? nil : .easeOut(duration: 0.6).delay(0.2), value: m.showsMonths)
    }
    @ViewBuilder private var plate: some View {
        if let k = model.over, let d = model.disc(k) {
            let seen = model.birds[k].seen, r = d.r * 1.5, below = d.at.y - r - 84 < 12, width = model.grid.width, place = locationNameParts(seen.place).primary
            ReviewPlate {
                AtlasTypesetting.text(content.name(seen.taxonID)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Group {
                    Text(L("这一年看到 \(seen.days) 天") + (seen.number.map { " · " + L("新增，第 \($0) 种") } ?? ""))
                    AtlasTypesetting.text([L("首次 \(ReviewText.day(seen.first))"), place].filter { !$0.isEmpty }.joined(separator: " · "))
                }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).padding(.top, 2)
            }
            .alignmentGuide(.leading) { v in -max(16, min(width - v.width - 16, d.at.x - v.width / 2)) }
            .alignmentGuide(.top) { v in -(below ? d.at.y + r + 10 : d.at.y - r - v.height - 10) }
        }
    }
}

/// A small feather for a bird without a photo.
enum ReviewPlume {
    private static let vane: Path = {
        var p = Path(); p.move(to: CGPoint(x: 20, y: 31.5))
        p.addCurve(to: CGPoint(x: 14, y: 23.2), control1: CGPoint(x: 17.4, y: 29.6), control2: CGPoint(x: 15, y: 26.6)); p.addLine(to: CGPoint(x: 16.6, y: 22.6)); p.addLine(to: CGPoint(x: 13.4, y: 20.6))
        p.addCurve(to: CGPoint(x: 13.8, y: 11.4), control1: CGPoint(x: 12.8, y: 17.8), control2: CGPoint(x: 12.9, y: 14.6)); p.addCurve(to: CGPoint(x: 20.4, y: 1.6), control1: CGPoint(x: 15, y: 7), control2: CGPoint(x: 17.4, y: 3.2))
        p.addCurve(to: CGPoint(x: 25.9, y: 13.2), control1: CGPoint(x: 23.6, y: 4), control2: CGPoint(x: 25.6, y: 8.4)); p.addCurve(to: CGPoint(x: 25.3, y: 19.8), control1: CGPoint(x: 26, y: 15.6), control2: CGPoint(x: 25.8, y: 17.8))
        p.addLine(to: CGPoint(x: 22.9, y: 20.4)); p.addLine(to: CGPoint(x: 24.9, y: 21.4)); p.addCurve(to: CGPoint(x: 20, y: 31.5), control1: CGPoint(x: 23.9, y: 25.4), control2: CGPoint(x: 22.2, y: 29))
        p.closeSubpath(); return p
    }()
    private static let shaft: Path = { var p = Path(); p.move(to: CGPoint(x: 20, y: 38.6)); p.addCurve(to: CGPoint(x: 20.3, y: 6), control1: CGPoint(x: 19.8, y: 27), control2: CGPoint(x: 19.9, y: 16)); return p }()
    static func draw(_ c: GraphicsContext, in box: CGRect, palette: ReviewPalette, flipped: Bool) {
        var c = c; c.translateBy(x: box.midX, y: box.midY); c.scaleBy(x: (flipped ? -1 : 1) * box.width / 40, y: box.height / 40); c.rotate(by: .degrees(28)); c.translateBy(x: -20, y: -20)
        c.fill(vane, with: .color(Color(review: palette.quill, 0.85))); c.stroke(shaft, with: .color(Color(review: palette.deep, 0.7)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
    }
    static func falling(_ c: GraphicsContext, at p: CGPoint, turn: Double, size: Double, opacity: Double, color: Color, palette: ReviewPalette) {
        var c = c; c.opacity = opacity; c.translateBy(x: p.x, y: p.y); c.scaleBy(x: size, y: size); c.rotate(by: .radians(turn)); c.translateBy(x: -20, y: -20)
        c.fill(vane, with: .color(color)); c.stroke(shaft, with: .color(Color(review: palette.quill, 0.84)), lineWidth: 1.1)
    }
}
