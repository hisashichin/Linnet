import LinnetCore
import simd
import SwiftUI

/// 去过的地方: down from the whole earth to where the year took place. There a flock spreads once along every way, and the places it
/// reaches light up. A place is a dot, larger the oftener it was gone to; the ways between are as few as join them all.
@MainActor final class ReviewPlacesModel: ObservableObject {
    typealias Point = ReviewEarth.Point
    enum Mode: Hashable { case all, most, far, place(Int), bead(Int) }
    struct Spot { let index: Int; let place: YearReview.Place; let at: Point; let city: String; let name: String; var bead = 0 }
    /// Places too near one another to tell apart from here.
    struct Bead { let members: [Int]; let at: Point; let days: Int; let radius: CGFloat; var name: String; var note: String }
    struct Way { let a: Int, b: Int; let times: Int; let length: Double }
    struct Leg { let way: Int; let from: Int, to: Int; let begins: Double, lasts: Double }
    struct Words: Equatable { var number: Int; var unit: String; var lead: String; var note: String; var delta: Int? }
    /// One moment of the picture.
    struct Moment {
        var camera: ReviewCamera
        var shown: (Int) -> Double = { _ in 1 }
        /// Ways being flown: how far the line has got, and the flock ahead of it. Nil: all are there.
        var legs: [Int: (from: Int, raw: Double, line: Double)]? = nil
        var open: Int? = nil, opening = 0.0, aside: [Int: CGPoint] = [:], big: Int? = nil
        var names = 1.0, lines = 1.0
        var far: (Int, Int)? = nil, dim = 0.0, arrived = 1.0
        /// The one long way, and how far along it the flock is; its birds are drawn while it flies.
        var arc = 0.0, arcFlies = false
        var time = 0.0
    }

    let palette: ReviewPalette
    let spots: [Spot]
    let earth: ReviewEarth
    let review: YearReview
    let home: Int
    let ends: (Int, Int), kilometers: Double
    private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    private(set) var beads: [Bead] = [], beadOf: [Int] = [], ways: [Way] = [], legs: [Leg] = []
    private var whole = ReviewCamera(center: Point(1, 0, 0), radius: 300), born: [Double] = [], flight = 0.0, fall = 1700.0
    private(set) var narrow = 1.0
    var moment: Moment { didSet { picture.send() } }
    private(set) var words: Words { didSet { text.send() } }
    private(set) var wordsShown: [Double] = [1, 1, 1] { didSet { text.send() } }
    /// The old words going, before the new ones come.
    private(set) var leaving = 1.0 { didSet { if leaving != oldValue { text.send() } } }
    private(set) var choicesShown = 1.0 { didSet { if choicesShown != oldValue { text.send() } } }
    private(set) var lit: [Mode: CGFloat] = [:] { didSet { if lit != oldValue { text.send() } } }
    @Published private(set) var mode = Mode.all
    @Published var over: Hit?
    /// The names keep the side they were put on, so they do not jump about.
    var sides: [String: Int] = [:]
    var hits: [Hit] = []
    struct Hit: Equatable { let key: String; let x, y, r: CGFloat; let mode: Mode }
    /// Said when the picture has moved, and when the words have changed: what follows the one is not made again for the other.
    let picture = ReviewSignal(), text = ReviewSignal()
    let runner = ReviewRunner()
    private var turned: ReviewCamera?

    init?(_ review: YearReview, earth: ReviewEarth, palette: ReviewPalette) {
        guard !review.places.isEmpty else { return nil }
        self.review = review; self.earth = earth; self.palette = palette
        spots = review.places.enumerated().map { i, place in
            let name = locationNameParts(place.name).primary, parts = name.components(separatedBy: "--")
            return Spot(index: i, place: place, at: ReviewEarth.point(latitude: place.latitude, longitude: place.longitude), city: parts[0], name: parts.count > 1 ? parts[1] : name)
        }
        home = spots.max { ($0.place.days, $0.place.species, -$0.index) < ($1.place.days, $1.place.species, -$1.index) }!.index
        var best = (0, 0, -1.0)
        for a in spots { for b in spots where b.index > a.index { let d = ReviewEarth.angle(a.at, b.at); if d > best.2 { best = (a.index, b.index, d) } } }
        ends = spots[best.0].place.days < spots[best.1].place.days ? (best.1, best.0) : (best.0, best.1); kilometers = max(0, best.2) * 6371
        words = Words(number: 0, unit: "", lead: "", note: ""); moment = Moment(camera: whole)
        layout(grid)
    }

    // MARK: Laid out for a window

    /// On a stamp: where the globe stands and how much room it has, in place of the page's own.
    var stand: (middle: CGPoint, room: CGSize, scale: CGFloat)?
    var scale: CGFloat { stand?.scale ?? grid.scale }
    var middle: CGPoint {
        if let stand { return stand.middle }
        let k = grid.scale, x0 = grid.x(4) + 34 * k, x1 = grid.width - grid.margin - 70 * k, y0 = grid.top + 44 * k, y1 = grid.foot - 52 * k
        return CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2)
    }
    private var box: CGSize { if let stand { return stand.room }; let k = grid.scale; return CGSize(width: grid.width - grid.margin - 70 * k - grid.x(4) - 34 * k, height: grid.foot - 52 * k - grid.top - 44 * k) }
    static func radius(_ days: Double) -> Double { min(24, 4.2 + 2.35 * days.squareRoot()) }

    func layout(_ grid: ReviewGrid) {
        self.grid = grid
        let k = Double(scale)
        whole = ReviewCamera.holding(spots.map(\.at), width: box.width, height: box.height, most: spots.count < 2 ? 26000 * k : 95000)
        narrow = max(0.05, cos(asin(max(-1, min(1, whole.center.z)))))
        // Places that would lie on one another from here become one bead.
        var groups: [(at: CGPoint, members: [Int])] = []
        for spot in spots.sorted(by: { ($0.place.days, $0.place.species, -$0.index) > ($1.place.days, $1.place.species, -$1.index) }) {
            let p = project(spot.at, whole)
            if let i = groups.firstIndex(where: { hypot($0.at.x - p.x, $0.at.y - p.y) < 34 * k }) { groups[i].members.append(spot.index) } else { groups.append((p, [spot.index])) }
        }
        beadOf = Array(repeating: 0, count: spots.count)
        let manyCities = Set(spots.map(\.city)).count > 1
        beads = groups.enumerated().map { i, group in
            group.members.forEach { beadOf[$0] = i }
            let lead = spots[group.members[0]], days = group.members.reduce(0) { $0 + spots[$1].place.days }, cities = group.members.reduce(into: [String]()) { if !$0.contains(spots[$1].city) { $0.append(spots[$1].city) } }
            let sum = group.members.reduce(Point.zero) { $0 + spots[$1].at * Double(spots[$1].place.days) }
            let name = group.members.count == 1 ? (groups.count > 1 && manyCities && whole.radius < 20000 ? lead.city : lead.name) : cities.count > 1 ? L("\(cities[0])等") : cities[0]
            return Bead(members: group.members, at: group.members.count > 1 ? normalize(sum) : lead.at, days: days, radius: Self.radius(Double(days)) * k, name: name,
                        note: group.members.count == 1 ? L("\(lead.place.days) 天") : L("\(group.members.count) 处"))
        }
        tellApart(); joinBeads(); flock(k)
        fall = 1700 + max(0, min(700, log(whole.radius / 600) * 140))
        moment = still(mode); say(mode)
    }
    /// Two of one name say where they are before their days, as the places of an opened dot do: "星野町 · 1 天" and "青空市 · 11 天". Where
    /// the names were the town's, a place alone has its own again.
    private func tellApart() {
        let names = Dictionary(grouping: beads, by: \.name)
        for i in beads.indices where beads[i].members.count == 1 && names[beads[i].name]!.count > 1 {
            let spot = spots[beads[i].members[0]], regions = Set(names[beads[i].name]!.map { spots[$0.members[0]].place.region })
            // Without a town in its name, the region it is in, where that tells them apart.
            guard let town = spot.city != spot.name ? spot.city : regions.count > 1 ? spot.place.region.map({ OutingRegions.name(code: $0) }) : nil else { continue }
            beads[i].name = spot.name; beads[i].note = town + " · " + beads[i].note
        }
    }
    /// As few ways as join them all, the oftenest gone first.
    private func joinBeads() {
        var trips: [String: (Int, Int, Int)] = [:]
        for (a, b) in zip(review.visits, review.visits.dropFirst()) {
            let x = min(beadOf[a], beadOf[b]), y = max(beadOf[a], beadOf[b]); guard x != y else { continue }
            trips["\(x)-\(y)", default: (x, y, 0)].2 += 1
        }
        var root = Array(beads.indices)
        func find(_ i: Int) -> Int { var i = i; while root[i] != i { root[i] = root[root[i]]; i = root[i] }; return i }
        ways = []
        for trip in trips.values.map({ Way(a: $0.0, b: $0.1, times: $0.2, length: ReviewEarth.angle(beads[$0.0].at, beads[$0.1].at)) }).sorted(by: { ($1.times, $0.length, $0.a, $0.b) < ($0.times, $1.length, $1.a, $1.b) }) {
            let x = find(trip.a), y = find(trip.b); if x != y { root[x] = y; ways.append(trip) }
        }
    }
    /// From the place gone to most, outward along every way at once.
    private func flock(_ k: Double) {
        var came: [Int: Double] = [beadOf[home]: 0], ring = [beadOf[home]]; legs = []
        while !ring.isEmpty {
            var next: [Int] = []
            for from in ring {
                let out = ways.enumerated().filter { ($0.element.a == from || $0.element.b == from) && came[$0.element.a == from ? $0.element.b : $0.element.a] == nil }.sorted { $0.element.length < $1.element.length }
                for (i, way) in out.enumerated() {
                    let to = way.element.a == from ? way.element.b : way.element.a, a = project(beads[from].at, whole), b = project(beads[to].at, whole)
                    let lasts = 720 + min(620, Double(hypot(a.x - b.x, a.y - b.y)) * 0.95 / k), begins = came[from]! * 0.86 + Double(i) * 70
                    came[to] = begins + lasts; legs.append(Leg(way: way.offset, from: from, to: to, begins: begins, lasts: lasts)); next.append(to)
                }
            }
            ring = next
        }
        born = Array(repeating: 0, count: spots.count)
        for (i, bead) in beads.enumerated() {
            for (j, spot) in bead.members.enumerated() { born[spot] = (came[i] ?? 0) + (bead.members.count > 1 ? Double(j) / Double(bead.members.count - 1) * min(620, 45 * Double(bead.members.count)) : 0) }
        }
        flight = (born.max() ?? 0) + 260
    }
    func project(_ v: Point, _ camera: ReviewCamera) -> CGPoint {
        CGPoint(x: middle.x + camera.radius * dot(v, camera.east), y: middle.y - camera.radius * dot(v, camera.north))
    }

    // MARK: What is looked at

    var choices: [(mode: Mode, title: String, note: String)] {
        guard spots.count > 2 else { return [] }
        let most = spots[home]
        return [(.all, L("全部"), L("\(review.totals.places) 个地点")), (.most, L("去得最多"), most.name + " · " + L("\(most.place.days) 天")), (.far, L("相距最远"), farNames + " · " + L("\(farKilometers) 公里"))]
    }
    private var farKilometers: Int { kilometers >= 100 ? Int((kilometers / 10).rounded()) * 10 : Int(kilometers.rounded()) }
    private var farNames: String { let a = spots[ends.0], b = spots[ends.1]; return a.city != b.city ? "\(a.city) – \(b.city)" : "\(a.name) – \(b.name)" }
    static func period(_ place: YearReview.Place) -> String { place.first == place.last ? ReviewText.day(place.first) : "\(ReviewText.day(place.first)) – \(ReviewText.day(place.last))" }
    private func sentence(_ mode: Mode) -> Words {
        func one(_ i: Int) -> Words {
            let place = spots[i].place
            return Words(number: place.days, unit: L("天", as: place.days == 1 ? "one" : "days"), lead: locationNameParts(place.name).primary, note: L("\(place.species) 种") + " · " + Self.period(place))
        }
        switch mode {
        case .all:
            let regions = Set(spots.compactMap(\.place.region)), count = review.totals.places
            let lead = regions.count > 1 ? L("分布在 \(regions.count) 个地区") : spots[0].place.region.map { OutingRegions.name(code: $0) } ?? ""
            return Words(number: count, unit: L("个地点", as: count == 1 ? "one" : nil), lead: lead, note: review.before.map { ReviewText.before(review, L("\($0.places) 个")) } ?? L("图鉴的第一年"), delta: review.before.map { count - $0.places })
        case .most: return one(home)
        case .place(let i): return one(i)
        case .far: return Words(number: farKilometers, unit: L("公里"), lead: farNames, note: L("相距最远的两处"))
        case .bead(let i):
            let bead = beads[i], cities = bead.members.reduce(into: [String]()) { if !$0.contains(spots[$1].city) { $0.append(spots[$1].city) } }, lead = spots[bead.members[0]]
            return Words(number: bead.members.count, unit: L("个地点"), lead: cities.prefix(3).joined(separator: L("、")) + (cities.count > 3 ? L("等地") : ""), note: L("去得最多的是\(lead.name)，\(lead.place.days) 天"))
        }
    }
    /// Once they are there nothing about them changes any more.
    private func reveal(_ lines: [Double]) { let now = lines.map { max(0, min(1, $0)) }; if now != wordsShown { wordsShown = now } }
    private func say(_ mode: Mode, number: Int? = nil) { var w = sentence(mode); if let number { w.number = number }; if w != words { words = w } }

    private func look(_ mode: Mode) -> (camera: ReviewCamera, open: Int?, big: Int?) {
        let k = Double(grid.scale)
        func one(_ i: Int) -> (ReviewCamera, Int?, Int?) { (ReviewCamera(center: spots[i].at, radius: max(whole.radius * 1.5, 72000 * k)), beadOf[i], i) }
        switch mode {
        case .all: return (whole, nil, nil)
        case .most: return one(home)
        case .place(let i): return one(i)
        case .bead(let i): return (ReviewCamera.holding(beads[i].members.map { spots[$0].at }, width: box.width, height: box.height), i, nil)
        case .far: return (ReviewCamera.holding([spots[ends.0].at, spots[ends.1].at], width: box.width, height: box.height * 0.9), beadOf[ends.0] == beadOf[ends.1] ? beadOf[ends.0] : nil, nil)
        }
    }
    func dotSize(_ i: Int, big: Int?, far: (Int, Int)?) -> CGFloat { (Self.radius(Double(spots[i].place.days)) + (big == i || far.map { $0.0 == i || $0.1 == i } == true ? 5 : 0)) * grid.scale }
    /// Opened beads keep clear of one another.
    private func apart(_ camera: ReviewCamera, open: Int?, big: Int?, far: (Int, Int)?) -> [Int: CGPoint] {
        guard let open else { return [:] }
        var points = beads[open].members.map { i in (i: i, home: project(spots[i].at, camera), at: project(spots[i].at, camera), r: dotSize(i, big: big, far: far)) }
        guard points.count > 1 else { return [:] }
        for _ in 0..<120 {
            for a in points.indices where points[a].i != big {
                points[a].at.x += (points[a].home.x - points[a].at.x) * 0.03; points[a].at.y += (points[a].home.y - points[a].at.y) * 0.03
                for b in points.indices where b != a {
                    let dx = points[a].at.x - points[b].at.x, dy = points[a].at.y - points[b].at.y, d = max(0.01, hypot(dx, dy)), m = points[a].r + points[b].r + 3 - d
                    if m > 0 { points[a].at.x += dx / d * m * 0.5; points[a].at.y += dy / d * m * 0.5 }
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: points.map { ($0.i, CGPoint(x: $0.at.x - $0.home.x, y: $0.at.y - $0.home.y)) })
    }
    private func still(_ mode: Mode) -> Moment {
        let l = look(mode), far = mode == .far ? ends : nil
        var m = Moment(camera: l.camera); m.open = l.open; m.opening = l.open == nil ? 0 : 1; m.big = l.big; m.far = far; m.dim = far == nil ? 0 : 1; m.arc = far == nil ? 0 : 1
        m.lines = l.open != nil || far != nil ? 0 : 1; m.aside = apart(l.camera, open: l.open, big: l.big, far: far)
        return m
    }
    /// All of them without a word, for a stamp.
    var wholePicture: Moment { var m = still(.all); m.names = 0; return m }
    func rest() {
        runner.stop(); var m = still(mode); if mode == .all, let turned { m.camera = turned }
        moment = m; say(mode); wordsShown = [1, 1, 1]; leaving = 1; choicesShown = 1; lit = [mode: 1]
    }

    // MARK: Moving

    /// The first time: down from the whole earth, then the flock.
    func tour(at t: Double) -> Bool {
        let latitude = asin(whole.center.z) * 180 / .pi, longitude = atan2(whole.center.y, whole.center.x) * 180 / .pi
        let from = ReviewCamera(center: ReviewEarth.point(latitude: latitude * 0.35 + 8, longitude: longitude - 95), radius: box.height * 0.44)
        let e = ReviewMotion.turn(t / fall), radius = exp(ReviewMotion.mix(log(from.radius), log(whole.radius), e))
        let camera = ReviewCamera(center: normalize(ReviewEarth.along(from.center, whole.center, ReviewMotion.clamp(1 - (1 - e) * from.radius / radius))), radius: radius)
        let f = t - fall * 0.8, over = f - flight
        var m = Moment(camera: camera); m.time = t; m.names = ReviewMotion.smooth((over + 160) / 450)
        let born = born
        m.shown = { ReviewMotion.out((f - born[$0]) / 420) }
        m.legs = [:]
        for leg in legs { let raw = (f - leg.begins) / leg.lasts; if raw > 0 { m.legs![leg.way] = (leg.from, raw, ReviewMotion.fly(raw)) } }
        moment = m
        let count = born.filter { f >= $0 }.count
        say(.all, number: count == born.count ? nil : count)
        let first: Double = (t - fall * 0.72) / 450, second: Double = (over + 60) / 650, third: Double = (over - 20) / 650
        reveal([first, second, third])
        choicesShown = max(0, min(1.5, over / 450)); lit = [.all: ReviewMotion.out(over / 650)]
        return over < 850
    }
    func go(_ mode: Mode) {
        guard mode != self.mode || runner.isRunning else { return }
        if case .bead(let i) = mode, beads[i].members.count == 1 { go(.place(beads[i].members[0])); return }
        let before = moment, target = still(mode), way = ReviewFlight(before.camera, target.camera), move = way.duration
        self.mode = mode; over = nil; turned = nil; var fresh = false
        runner.run({ [weak self] (t: Double) -> Bool in
            guard let self else { return false }
            if t > move * 0.4, !fresh { fresh = true; sides = [:] }
            let e: Double = ReviewMotion.turn(t / move), opening: Bool = target.open != nil, same: Bool = before.open == target.open
            let o: Double = ReviewMotion.smooth((e - 0.52) / 0.4), back: Double = 1 - ReviewMotion.smooth(e / 0.4)
            var m = Moment(camera: way(e)); m.time = t
            let namesOut: Double = 1 - ReviewMotion.smooth(t / 180), namesIn: Double = ReviewMotion.smooth((t - move + 420) / 400)
            m.names = t < move ? max(namesOut, namesIn) : 1
            m.lines = ReviewMotion.mix(before.lines, target.lines, ReviewMotion.smooth(target.lines < before.lines ? e / 0.35 : (e - 0.6) / 0.4))
            if opening, same || e > 0.5 {
                m.open = target.open; m.opening = same ? 1 : o; m.big = target.big; m.aside = target.aside
                if same { m.aside = [:]; for (k, v) in target.aside { let a = before.aside[k] ?? .zero; m.aside[k] = CGPoint(x: a.x + (v.x - a.x) * e, y: a.y + (v.y - a.y) * e) } }
            } else if let was = before.open { m.open = was; m.opening = opening && same ? 1 : back; m.big = before.big; m.aside = before.aside }
            if target.far != nil { m.far = target.far; m.dim = e; m.arrived = ReviewMotion.smooth((t - move * 0.6 - 780) / 420); let raw = (t - move * 0.6) / 1000; m.arc = ReviewMotion.fly(raw); m.arcFlies = raw > 0 && raw < 1 }
            moment = m
            if t < 200 { leaving = 1 - ReviewMotion.smooth(t / 200) } else {
                leaving = 1
                let full = Double(sentence(mode).number), part: Double = ReviewMotion.out((t - 420) / 1100); say(mode, number: Int((full * part).rounded()))
                let since: Double = t - 420; reveal([since / 700, (since - 100) / 700, (since - 200) / 700])
            }
            lit = [mode: ReviewMotion.out(t / 500)]
            return t < max(move, target.far == nil ? 0 : move * 0.6 + 1250) + 120
        }, end: { [weak self] in self?.rest() })
    }
    /// The globe under the hand.
    func drag(from camera: ReviewCamera, by d: CGSize) {
        let c = camera.center - camera.east * (d.width / camera.radius) + camera.north * (d.height / camera.radius)
        turned = ReviewCamera(center: normalize(c), radius: camera.radius); over = nil
        var m = moment; m.camera = turned!; moment = m
    }
    var canDrag: Bool { mode == .all && !runner.isRunning }
    func hit(_ p: CGPoint) -> Hit? { hits.last { hypot($0.x - p.x, $0.y - p.y) < $0.r + 3 } }
}

struct ReviewPlacesPage: View {
    @ObservedObject var model: ReviewPlacesModel
    let wordsGone: Bool
    @State private var held: ReviewCamera?

    var body: some View {
        let grid = model.grid, p = model.palette
        ZStack(alignment: .topLeading) {
            RadialGradient(stops: [.init(color: Color(review: ReviewPalette.blend(p.grounds[0], p.grounds[1], 0.2)), location: 0), .init(color: Color(review: ReviewPalette.blend(p.grounds[1], p.deep, 0.3)), location: 0.68), .init(color: Color(review: p.deep), location: 1)],
                           center: UnitPoint(x: 0.66, y: 0.4), startRadius: 0, endRadius: max(grid.width, grid.height) * 1.1)
            ReviewPart(model.picture) { ReviewGlobe(model: model, moment: model.moment, over: model.over?.key) }
            LinearGradient(stops: ReviewShade.stops(p.deep, from: 0.86, to: 0, between: 0, and: 0.5), startPoint: .leading, endPoint: .trailing).allowsHitTesting(false)
            LinearGradient(stops: ReviewShade.stops(p.deep, from: 0, to: 0.88, between: 0.7, and: 1), startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            Color.clear.contentShape(.rect)
                .onContinuousHover { phase in
                    guard !model.runner.isRunning, held == nil else { return }
                    if case .active(let at) = phase { let hit = model.hit(at); if hit != model.over { model.over = hit }; (hit == nil ? NSCursor.arrow : NSCursor.pointingHand).set() } else { model.over = nil }
                }
                .gesture(DragGesture(minimumDistance: 4).onChanged { g in
                    guard model.canDrag || held != nil else { return }
                    if held == nil { held = model.moment.camera }
                    model.drag(from: held!, by: g.translation)
                }.onEnded { _ in held = nil })
                .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                    if model.runner.isRunning, model.mode == .all { model.rest(); return }
                    if let hit = model.hit(tap.location) { model.go(hit.mode) } else if model.mode != .all { model.go(.all) }
                })
            ReviewPart(model.text) { words }.opacity(wordsGone ? 0 : 1)
            ReviewPart(model.text) { choices }
            plate
        }
        .frame(width: model.grid.width, height: model.grid.height, alignment: .topLeading).clipped()
    }
    private var choices: some View {
        let grid = model.grid
        return ForEach(Array(model.choices.enumerated()), id: \.element.mode) { i, choice in
                ReviewChoice(grid: grid, title: choice.title, note: choice.note, lit: model.lit[choice.mode] ?? 0, on: model.mode == choice.mode, x: grid.x(i * 3), width: grid.span(3)) { model.go(choice.mode) }
                    .opacity(ReviewMotion.smooth(model.choicesShown - Double(i) * 0.18))
        }
    }
    private var words: some View {
        let grid = model.grid, w = model.words, shown = model.wordsShown, size = grid.numberSize, track = -0.045 * size
        let number = w.number.grouped, ink = ReviewInk.edges(number, size: size, weight: .bold, tracking: track)
        func rise(_ i: Int) -> (CGFloat, Double) { let q = shown[i]; return ((1 - ReviewMotion.out(q, 3.4)) * 14, ReviewMotion.smooth(q * 1.3) * model.leaving) }
        return ZStack(alignment: .topLeading) {
            Color.clear
            ReviewLine(text: L("去过的地方"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine)
            Group {
                ReviewLine(text: number, size: size, weight: .bold, tracking: track, x: grid.margin, y: grid.numberLine)
                ReviewLine(text: w.unit, size: grid.unitSize, weight: .semibold, x: grid.margin + ink.width + grid.unitSize * 0.28, y: grid.numberLine)
            }.offset(y: rise(0).0).opacity(rise(0).1)
            ReviewLine(text: w.lead, styled: AtlasTypesetting.text(w.lead), size: grid.leadSize, weight: .semibold, x: grid.margin, y: grid.leadLine, limit: grid.span(5)).offset(y: rise(1).0).opacity(rise(1).1)
            ReviewNote(text: w.note, delta: w.delta, grid: grid, palette: model.palette).offset(y: rise(2).0).opacity(rise(2).1)
        }
        .allowsHitTesting(false)
    }
    @ViewBuilder private var plate: some View {
        if let hit = model.over {
            let below = hit.y - hit.r - 84 < 12, width = model.grid.width
            ReviewPlate {
                switch hit.mode {
                case .place(let i): let spot = model.spots[i]; lines(locationNameParts(spot.place.name).primary, [L("\(spot.place.days) 天") + " · " + L("\(spot.place.species) 种"), ReviewPlacesModel.period(spot.place)])
                case .bead(let i):
                    let bead = model.beads[i]
                    if bead.members.count == 1 { let spot = model.spots[bead.members[0]]; lines(locationNameParts(spot.place.name).primary, [L("\(spot.place.days) 天") + " · " + L("\(spot.place.species) 种"), ReviewPlacesModel.period(spot.place)]) }
                    else { lines("\(bead.name) " + L("\(bead.members.count) 处"), [bead.members.prefix(3).map { model.spots[$0].name }.joined(separator: L("、")) + (bead.members.count > 3 ? "…" : ""), L("\(bead.days) 天")]) }
                default: EmptyView()
                }
            }
            .alignmentGuide(.leading) { d in -max(16, min(width - d.width - 16, hit.x - d.width / 2)) }
            .alignmentGuide(.top) { d in -(below ? hit.y + hit.r + 12 : hit.y - hit.r - d.height - 12) }
        }
    }
    @ViewBuilder private func lines(_ title: String, _ notes: [String]) -> some View {
        AtlasTypesetting.text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
        ForEach(notes, id: \.self) { AtlasTypesetting.text($0).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(1).padding(.top, 2) }
    }
}

/// The quiet line under a page's lead, with how much more or fewer than the year before after it.
struct ReviewNote: View {
    let text: String
    var delta: Int? = nil
    let grid: ReviewGrid
    let palette: ReviewPalette
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            AtlasTypesetting.text(text).font(.system(size: grid.noteSize)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
            if let delta { ReviewDelta(value: delta, size: grid.noteSize, palette: palette) }
        }
        .fixedSize().reviewPlaced(x: grid.margin, baseline: grid.noteLine, ink: ReviewInk.edges(text, size: grid.noteSize, weight: .regular).left)
    }
}
