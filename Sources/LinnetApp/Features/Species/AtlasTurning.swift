import AppKit
import LinnetCore
import SwiftUI

/// What a member has seen turned over in the atlas, kept in this Mac's preferences for each library and member. A species' card lies face
/// down (`AtlasPlume`) until it has a photo; the first time the atlas is open after that, the card is taken up, turned and put back.
struct AtlasTurned: Codable, Equatable {
    var species: Set<UUID> = []
    /// The highest round number of the life list that has been shown.
    var milestone = 0
    /// How many species the life list had then.
    var known = 0
    /// More species than this at once come from an import, not from going out.
    static let mostAtOnce = 60
}

/// When each thing happens, in milliseconds from the moment the atlas is on screen, and where a card is then. It follows from how many
/// cards there are, so a year's worth takes no longer than three.
struct AtlasTurningPlan: Equatable {
    let count: Int
    /// The cards are turned where they lie: the atlas had no photo before, or there are too many to take up.
    var inPlace = false
    /// The one card lies further down: the page goes along to its cell and comes back.
    var isFar = false
    var hasMilestone = false

    static let most = 14, lift = 640.0, land = 520.0
    var few: Bool { count <= 3 }
    /// The oldest number first, so that the newest comes last.
    private func turnOf(_ i: Int) -> Double { Double(count - 1 - i) }
    func lifts(_ i: Int) -> Double { 200 + Double(i) * (few ? 30 : 9) }
    func turns(_ i: Int) -> Double {
        if inPlace { return 420 + turnOf(i) * min(45, 700 / Double(max(1, count))) }
        return few ? 820 + turnOf(i) * 150 : 720 + turnOf(i) * (300 / Double(count))
    }
    var turn: Double { few ? 620 : 520 }
    /// All are turned and have been looked at: they go back, nearly together.
    var go: Double { turns(0) + turn + (inPlace ? 0 : few ? 520 + 110 * Double(count) : 600) }
    func lands(_ i: Int) -> Double { inPlace ? turns(i) + turn : go + (isFar ? 420 : 0) + turnOf(i) * (few ? 28 : 9) }
    var done: Double { inPlace ? go : lands(0) + Self.land }
    var back: Double { done + 620 }
    var milestone: Double { done + 240 }
    var milestoneOver: Double { milestone + 3_300 }
    var end: Double { hasMilestone ? milestoneOver + 800 : isFar ? back + 820 : done + 60 }

    /// How far the page is covered while the cards are up, 0 to 1.
    func veil(_ t: Double) -> Double {
        // Clear again the moment the cards are in their cells.
        let from = isFar ? go + 260 : go + 120, over = isFar ? 520 : done + 40 - from, rest = 1 - ReviewMotion.smooth((t - from) / over)
        let cards = inPlace ? 0 : ReviewMotion.smooth((t - 240) / 380) * rest
        guard hasMilestone else { return cards }
        // It stays, or comes, for the round number.
        return max(cards, ReviewMotion.smooth((t - (inPlace ? milestone - 200 : 240)) / 380) * (1 - ReviewMotion.smooth((t - milestoneOver + 60) / 620)))
    }

    struct Pose: Equatable {
        /// 0 in its cell, 1 where it is turned.
        var up: Double
        /// Half a turn shows its face.
        var angle: Double
        /// On its way back, 0 to 1; its words go first.
        var returning: Double
        /// The small feather has grown to the large one, and the grey to the year's colour.
        var grown: Double
    }
    func pose(_ i: Int, at t: Double) -> Pose {
        let angle = ReviewMotion.turn((t - turns(i)) / turn) * 180
        if inPlace { return Pose(up: 0, angle: angle, returning: 0, grown: ReviewMotion.smooth((t - 60 - turnOf(i) * min(45, 700 / Double(max(1, count)))) / 340)) }
        let up = ReviewMotion.turn((t - lifts(i)) / Self.lift), back = ReviewMotion.turn((t - lands(i)) / Self.land)
        return Pose(up: up * (1 - back), angle: angle, returning: back, grown: up)
    }
    /// Where the cards are turned: in the middle of the page, one, two or three large ones, or rows of small ones. In a low window they keep
    /// below `clear`, where the numbers of the page end.
    func places(in page: CGSize, below clear: CGFloat = 0) -> [CGRect] {
        // A round number alone, every card turned already.
        guard count > 0 else { return [] }
        let middle = CGPoint(x: page.width / 2, y: page.height / 2), room = page.height - clear
        let gap: CGFloat = few ? 26 : 14
        var across = count, side: CGFloat = count == 1 ? min(300, page.width * 0.4, page.height * 0.52) : min(262, (page.width - 96 - gap * CGFloat(count - 1)) / CGFloat(count), page.height * 0.5)
        if !few {
            // As many in a row as leave the cards largest in this window.
            side = 0
            for columns in 3...min(9, count) {
                let rows = CGFloat((count + columns - 1) / columns)
                let fits = min(134, (page.width - 64 - gap * CGFloat(columns - 1)) / CGFloat(columns), (room - 36 - gap * (rows - 1)) / rows - Self.words(false))
                if fits > side + 0.5 || fits >= 134 && columns <= 7 { side = fits; across = columns }
            }
        }
        let high = side + Self.words(few), rows = (count + across - 1) / across, whole = CGFloat(rows) * high + CGFloat(rows - 1) * gap, wide = CGFloat(across) * side + CGFloat(across - 1) * gap
        let top = max(middle.y - whole / 2, clear + 18)
        return (0..<count).map { i in CGRect(x: middle.x - wide / 2 + CGFloat(i % across) * (side + gap), y: top + CGFloat(i / across) * (high + gap), width: side, height: high) }
    }
    /// Under the photo of a card that is up.
    static func words(_ few: Bool) -> CGFloat { few ? 82 : 44 }
}

/// Plays it: the clock, the cards and what stands on them.
@MainActor final class AtlasTurning: ObservableObject {
    struct Card: Identifiable {
        var id: UUID { record.id }
        let record: LifeDexCardRecord
        /// How high the sun stood at the last sighting: the sky on the card's back.
        let sun: Double
        let number: Int, year: Int
        let name: String, scientific: String
        let nameIsScientific: Bool
    }
    struct Milestone { let count: Int; let year: Int; let record: LifeDexCardRecord; let hasPhoto: Bool }

    /// On a page that is not playing anything there is nothing of this.
    @Published private(set) var isPlaying = false
    private(set) var cards: [Card] = []
    private(set) var milestone: Milestone?
    private(set) var plan = AtlasTurningPlan(count: 0)
    /// Milliseconds since it began. Only what moves watches it.
    let clock = Clock()
    @MainActor final class Clock: ObservableObject { @Published var t = 0.0 }
    /// Where the cells are on the page, as far as they are on screen.
    var cells: [UUID: CGRect] = [:]
    /// The large feathers of the years these cards are from, drawn once.
    private(set) var feathers: [Int: [CGImage]] = [:]

    private let runner = ReviewRunner()
    private var last = 0.0, speed = 1.0, passed: Set<String> = [], finished: (() -> Void)?

    /// `landed` when the cards are back in their cells, `went` and `came` when the page is to go along with a card and back.
    func play(_ cards: [Card], milestone: Milestone?, inPlace: Bool, landed: @escaping () -> Void, went: @escaping (UUID) -> Void, came: @escaping () -> Void, finished: @escaping () -> Void) {
        self.cards = cards; self.milestone = milestone; self.finished = finished
        plan = AtlasTurningPlan(count: cards.count, inPlace: inPlace, isFar: !inPlace && cards.count == 1 && cells[cards[0].id] == nil, hasMilestone: milestone != nil)
        for year in Set(cards.map(\.year)) { draw(year, colors: 1) }
        if let milestone { draw(milestone.year, colors: 4) }
        clock.t = cards.isEmpty ? plan.done : 0; last = 0; speed = 1; passed = []; isPlaying = true
        let plan = plan
        func once(_ name: String, _ at: Double, _ action: () -> Void) { if clock.t >= at, passed.insert(name).inserted { action() } }
        runner.run { [weak self] now in
            guard let self else { return false }
            // A frame that comes late does not make the cards jump.
            clock.t += min(50, now - last) * speed; last = now
            if plan.isFar { once("went", plan.go) { went(cards[0].id) } }
            once("landed", plan.done) { landed() }
            if plan.isFar { once("came", plan.back) { came() } }
            return clock.t < plan.end
        } end: { [weak self] in
            guard let self else { return }
            if passed.insert("landed").inserted { landed() }
            stop(); finished()
        }
    }
    /// The photos are in memory before a card is taken up; one that cannot be read in two seconds comes when it can.
    static func read(_ pictures: [LifeDexBrowserModel.Picture], model: AppModel) async {
        @MainActor final class Left { var count = 0 }
        let left = Left(), limit = ContinuousClock.now + .seconds(2)
        for picture in pictures {
            left.count += 1
            Task {
                switch picture {
                case .work(let id, _): _ = await StoredPhotoImage.picture(id, pixels: 1024, model: model)
                case .original(let cover): _ = await OriginalThumbnails.shared.image(cover.url, region: cover.crop == nil ? cover.around : nil, part: cover.crop?.surroundings(), side: 1024)
                }
                left.count -= 1
            }
        }
        while left.count > 0, ContinuousClock.now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }
    /// A click or Esc: the rest goes by quickly.
    func hurry() { if isPlaying { speed = 7 } }
    /// The page is left: nothing more is shown.
    func stop() {
        runner.stop(); isPlaying = false; cards = []; milestone = nil; feathers = [:]; finished = nil
    }
    private func draw(_ year: Int, colors: Int) {
        guard (feathers[year]?.count ?? 0) < colors else { return }
        let palette = ReviewPalette.of(year: year)
        feathers[year] = (0..<colors).compactMap { color in
            let renderer = ImageRenderer(content: ReviewQuill(palette: palette, color: color).frame(width: 320, height: 900)); renderer.scale = 1
            return renderer.cgImage
        }
    }
}

/// The cards over the atlas while they are turned, and the round number after them.
struct AtlasTurningLayer: View {
    @ObservedObject var turning: AtlasTurning
    @ObservedObject var clock: AtlasTurning.Clock
    let page: CGSize
    /// The top of the page, with the numbers, that stays uncovered.
    let clear: CGFloat
    /// The photo of a species, exactly as its cell shows it.
    let photo: (LifeDexCardRecord) -> AnyView
    /// Nothing on the page takes the keys by itself, and Esc is to get here.
    @FocusState private var hasKeys: Bool

    var body: some View {
        let t = clock.t, plan = turning.plan, places = plan.places(in: page, below: clear)
        ZStack(alignment: .topLeading) {
            AtlasStyle.Palette.content.opacity(0.9 * plan.veil(t)).padding(.top, clear)
            if t < plan.done + 60 {
                ForEach(Array(turning.cards.enumerated()), id: \.element.id) { i, card in
                    let cell = turning.cells[card.id]
                    if !plan.inPlace || cell != nil { one(card, plan.pose(i, at: t), place: places[i], cell: cell) }
                }
            }
            if let milestone = turning.milestone { AtlasMilestoneFan(milestone: milestone, feathers: turning.feathers[milestone.year] ?? [], plan: plan, t: t, page: page, cell: turning.cells[milestone.record.id], photo: photo) }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading).clipped()
        .contentShape(.rect).onTapGesture { turning.hurry() }
        .focusable().focusEffectDisabled().focused($hasKeys).onAppear { hasKeys = true }.onKeyPress(.escape) { turning.hurry(); return .handled }
        .accessibilityHidden(true)
    }

    private func one(_ card: AtlasTurning.Card, _ pose: AtlasTurningPlan.Pose, place: CGRect, cell: CGRect?) -> some View {
        // Without its cell on screen a card comes from below and goes there, where its number is.
        let away = cell == nil, home = cell ?? CGRect(x: place.minX, y: page.height + 40, width: place.width, height: place.width)
        let box = turning.plan.inPlace ? home : place, k = pose.up, wide = ReviewMotion.mix(home.width, box.width, k), scale = wide / box.width
        let high = turning.plan.inPlace ? box.width : ReviewMotion.mix(box.width, box.height, k)
        let x = ReviewMotion.mix(home.minX, box.minX, k), y = ReviewMotion.mix(home.minY, box.minY, k) - sin(.pi * pose.returning) * 24
        let edge = sin(.pi * pose.angle / 180), radius = AtlasStyle.Radius.card / scale, lifted = turning.plan.inPlace ? edge : k
        return AtlasTurningCard(card: card, side: box.width, height: high, radius: radius, few: turning.plan.few, pose: pose, bare: turning.plan.inPlace, feather: turning.feathers[card.year]?.first, photo: photo(card.record))
            .background {
                // A plate of its own casts the shadow, always the same one: a shadow of the card itself was made anew for each frame, and with
                // fourteen cards the picture came down to forty frames a second.
                RoundedRectangle(cornerRadius: radius).fill(AtlasStyle.Palette.card).shadow(color: .black.opacity(0.22), radius: 17, y: 10)
                    .opacity(lifted * (1 - ReviewMotion.smooth(pose.returning / 0.3))).rotation3DEffect(.degrees(pose.angle > 90 ? pose.angle - 180 : pose.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
            }
            .scaleEffect(1 + edge * (turning.plan.few ? 0.05 : 0.08))
            .scaleEffect(scale, anchor: .topLeading).offset(x: x, y: y)
            .opacity(away && pose.returning > 0 ? 1 - ReviewMotion.smooth((pose.returning - 0.5) / 0.4) : 1)
            .zIndex(pose.returning > 0 ? 2 : edge > 0.01 ? 1 : 0)
    }
}

/// One card: on its back the feather of the year its species was first seen, on its face the photo.
private struct AtlasTurningCard: View {
    let card: AtlasTurning.Card
    let side, height, radius: CGFloat
    let few: Bool
    let pose: AtlasTurningPlan.Pose
    /// Turned in its cell: the photo alone, its words are under it already.
    let bare: Bool
    let feather: CGImage?
    let photo: AnyView
    var body: some View {
        let faceUp = pose.angle > 90
        ZStack(alignment: .top) {
            // Kept in place behind the back, so that its photo is there when it comes round.
            face.opacity(faceUp ? 1 : 0)
            if !faceUp { back }
        }
        .frame(width: side, height: height, alignment: .top)
        .rotation3DEffect(.degrees(faceUp ? pose.angle - 180 : pose.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
    }
    @Environment(\.colorScheme) private var scheme
    /// The cell as it lay there, taken up: its sky, and the same feather all the way, growing with the card.
    private var back: some View {
        let g = pose.grown, large = ReviewMotion.smooth(g * 2.6), full = side * 1.02, small: CGFloat = 0.16, grow = ReviewMotion.mix(small / 1.02 * 1.12, 1, g), high = height
        return ZStack {
            LinearGradient(gradient: SkyLight.gradient(sun: card.sun, dark: scheme == .dark), startPoint: .top, endPoint: .bottom)
            Canvas { c, box in
                let size = side * ReviewMotion.mix(small, 0.92, g)
                AtlasFeather.draw(c, in: CGRect(x: (box.width - size) / 2, y: high * 0.487 - size / 2, width: size, height: size), palette: ReviewPalette.of(year: card.year), on: scheme == .dark ? .dark : .light)
            }
            .opacity(1 - large)
            if let feather {
                Image(decorative: feather, scale: 1).resizable().interpolation(.high).frame(width: full * 320 / 900, height: full).rotationEffect(.degrees(28)).scaleEffect(grow).opacity(large)
            }
        }
        .frame(width: side, height: height).clipShape(.rect(cornerRadius: radius))
    }
    private var face: some View {
        // On the way back the card under the photo goes first, and the photo alone comes to its cell.
        let plate = 1 - ReviewMotion.smooth(pose.returning / 0.4)
        return ZStack(alignment: .topLeading) {
            if !bare {
                RoundedRectangle(cornerRadius: radius).fill(AtlasStyle.Palette.card).opacity(plate)
                words.padding(.leading, few ? 18 : 10).padding(.trailing, 8).frame(width: side, height: AtlasTurningPlan.words(few), alignment: .leading).offset(y: side).opacity(plate)
            }
            photo.frame(width: side, height: side)
                .clipShape(.rect(topLeadingRadius: radius, bottomLeadingRadius: bare || pose.returning > 0.02 ? radius : 0, bottomTrailingRadius: bare || pose.returning > 0.02 ? radius : 0, topTrailingRadius: radius))
        }
        .frame(width: side, height: height, alignment: .top)
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            let name = AtlasTypesetting.text(card.name).italic(card.nameIsScientific)
            if few {
                Text(L("第 \(card.number) 种")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                name.font(.system(size: 20, weight: .semibold))
                if !card.nameIsScientific { Text(verbatim: card.scientific).italic().font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            } else {
                name.font(AtlasStyle.Scale.body.weight(.semibold))
                Text(L("第 \(card.number) 种")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1)
    }
}

/// A round number of the life list: its species rises out of its cell to the tip of a small tail in the colours of the year it was seen.
private struct AtlasMilestoneFan: View {
    let milestone: AtlasTurning.Milestone
    let feathers: [CGImage]
    let plan: AtlasTurningPlan
    let t: Double
    let page: CGSize
    let cell: CGRect?
    let photo: (LifeDexCardRecord) -> AnyView
    private static let long: CGFloat = 248, count = 21
    var body: some View {
        let m = t - plan.milestone, over = t - plan.milestoneOver, foot = CGPoint(x: page.width / 2, y: page.height / 2 + 152)
        let open = ReviewMotion.open((m - 220) / 900) * (1 - ReviewMotion.open((over + 420) / 480)), there = ReviewMotion.settle((m - 40) / 520) * (1 - ReviewMotion.open((over + 60) / 340))
        let said = ReviewMotion.settle((m - 760) / 620) * (1 - ReviewMotion.smooth((over + 500) / 200)), risen = ReviewMotion.turn((m - 260) / 820) * (1 - ReviewMotion.turn((over + 480) / 560))
        ZStack(alignment: .topLeading) {
            if m > 0, there > 0, !feathers.isEmpty {
                ForEach(0..<Self.count, id: \.self) { i in
                    // From the outside in, so that the middle feather lies on top.
                    let place = i % 2 == 0 ? i / 2 : Self.count - 1 - i / 2, w = Self.long * 320 / 900
                    Image(decorative: feathers[(place * 3 + 2) % feathers.count], scale: 1).resizable().interpolation(.high).frame(width: w, height: Self.long)
                        .rotationEffect(.degrees(Double(place - Self.count / 2) * 8.3 * open), anchor: UnitPoint(x: 0.5, y: 0.97))
                        .offset(x: foot.x - w / 2, y: foot.y - Self.long + (1 - there) * 70)
                }
                .opacity(ReviewMotion.smooth(there * 1.4))
                Text(milestone.count.grouped).font(.system(size: 112, weight: .heavy)).tracking(-5).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 11, y: 4).shadow(color: .black.opacity(0.35), radius: 2, y: 1).fixedSize()
                    .frame(width: page.width).scaleEffect(ReviewMotion.mix(0.86, 1, said)).offset(y: foot.y - 112 + (1 - said) * 24).opacity(ReviewMotion.smooth(said * 1.3))
                medal(risen, foot: foot)
            }
        }
    }
    /// Its photo; without one the large feather of its year, as on the back of a card: the small one of its cell was lost in the round.
    @ViewBuilder private func face(_ box: CGFloat) -> some View {
        if milestone.hasPhoto { photo(milestone.record) } else {
            ZStack {
                ReviewPalette.of(year: milestone.year).ground
                Image(decorative: feathers[0], scale: 1).resizable().interpolation(.high).frame(width: box * 0.92 * 320 / 900, height: box * 0.92).rotationEffect(.degrees(28))
            }
        }
    }
    private func medal(_ u: Double, foot: CGPoint) -> some View {
        // Without its cell on screen it grows at the tip.
        let tip = CGRect(x: foot.x - 51, y: foot.y - Self.long - 65, width: 102, height: 102), home = cell ?? tip.insetBy(dx: 40, dy: 40), box = home.width
        let wide = ReviewMotion.mix(home.width, tip.width, u), round = ReviewMotion.mix(AtlasStyle.Radius.card, box / 2, ReviewMotion.smooth(u * 1.4))
        return face(box).frame(width: box, height: box).clipShape(.rect(cornerRadius: round))
            .overlay { RoundedRectangle(cornerRadius: round).strokeBorder(ReviewPalette.of(year: milestone.year).feather(0), lineWidth: 5 * u * box / wide) }
            .shadow(color: .black.opacity(0.36 * u), radius: 12, y: 8)
            .scaleEffect(wide / box, anchor: .topLeading)
            .offset(x: ReviewMotion.mix(home.minX, tip.minX, u), y: ReviewMotion.mix(home.minY, tip.minY, u) - sin(.pi * u) * 18)
            .opacity(cell == nil ? ReviewMotion.smooth(u * 2) : u > 0 ? 1 : 0)
    }
}
