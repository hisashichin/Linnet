import Combine
import LinnetCore
import SwiftUI

/// What every page of the review can do: play once from its beginning, or stand as it ends.
@MainActor protocol ReviewPlaying: AnyObject {
    var runner: ReviewRunner { get }
    func layout(_ grid: ReviewGrid)
    /// One moment, in milliseconds since the page came; false once it is over.
    func tour(at t: Double) -> Bool
    func rest()
    /// What was open on it is closed, once it is out of sight.
    func putAway()
}
extension ReviewPlaying { func putAway() {} }
extension ReviewPlacesModel: ReviewPlaying {}
extension ReviewSpeciesModel: ReviewPlaying {}
extension ReviewMilestonesModel: ReviewPlaying {}
extension ReviewMonthsModel: ReviewPlaying {}
extension ReviewDayModel: ReviewPlaying {}
extension ReviewStampsModel: ReviewPlaying {}

/// The tail on the cover of the home page and on the first page is one and the same: it goes on opening while the window opens.
@MainActor final class ReviewCover: ObservableObject {
    let content: ReviewContent, tail: ReviewTail
    /// When it was made: a later one lies over the one before.
    let made = Date().timeIntervalSinceReferenceDate
    /// The page it is on, which the way back leads to.
    let page: AtlasDestination
    /// Seconds since it began to rise.
    @Published private(set) var time = ReviewTail.opening
    /// Where the cover is in the window, and what is written on it, for the moment it opens and closes.
    var frame = CGRect.zero
    /// It stands alone in a strip, without the year and its numbers beside it.
    var isCentred = false
    /// How far the open tail reaches to either side of its foot.
    let reach: CGFloat
    /// The window has just closed onto it: the tail stands open already.
    var hasJustClosed = false
    private let runner = ReviewRunner()
    init(_ content: ReviewContent, on page: AtlasDestination = .dashboard) { self.content = content; self.page = page; tail = ReviewTail(content.review.weeks); reach = tail.bounds.isNull ? 1 : max(1, abs(tail.bounds.minX), tail.bounds.maxX) }
    func play() { time = 0; runner.run({ [weak self] t in self?.time = t / 1000; return t < ReviewTail.opening * 1000 }, end: { [weak self] in self?.time = ReviewTail.opening }) }
    func rest() { runner.stop(); time = ReviewTail.opening }

    /// Where its foot is and how large it is, in a cover of this size and on a page of this size.
    struct Place { var x, y, scale: CGFloat }
    static func onCover(_ frame: CGRect, reach: CGFloat? = nil) -> Place {
        // In a strip it keeps clear of the edge that is left of it when it closes.
        if let reach { let k = min(frame.height / 348, (frame.width / 2 - HomeStripLayout.reviewClosed - 14) / reach); return Place(x: frame.midX, y: frame.maxY + 104 * k, scale: k) }
        // By its height, but never wider than the cover has room for beside the words.
        let k = min(frame.height / 348, frame.width / 1164 * 1.08); return Place(x: frame.minX + frame.width * 0.68, y: frame.maxY + 104 * k, scale: k)
    }
    static func onPage(_ size: CGSize) -> Place { let k = min(size.width / 1280, size.height / 800); return Place(x: size.width * 0.703, y: size.height * 1.131, scale: 1.66 * k) }
}

/// The review as it runs: which page is on, which one is going, and how far the window has opened.
@MainActor final class ReviewStage: ObservableObject {
    enum Page: Int, CaseIterable { case opening, places, species, milestones, months, day, stamps }
    let content: ReviewContent, cover: ReviewCover
    private(set) var places: ReviewPlacesModel?, species: ReviewSpeciesModel?, milestones: ReviewMilestonesModel?, months: ReviewMonthsModel?, day: ReviewDayModel?, stamps: ReviewStampsModel?
    @Published private(set) var pages: [Page] = [.opening]
    @Published private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    @Published private(set) var page = Page.opening
    /// The one that is going, on top of the next while it fades.
    @Published private(set) var leaving: Page?
    /// Out of the cover and over the window; and the tail down out of the first page.
    @Published private(set) var isOpen = false
    @Published private(set) var hasFallen = false
    /// The pages are made while the first one shows; a page that is not there yet is waited for.
    private var waiting: Page?, seen: Set<Page> = [], turn = 0
    private var making: Task<Void, Never>?
    let closed: () -> Void

    init(_ cover: ReviewCover, closed: @escaping () -> Void) {
        self.cover = cover; content = cover.content; self.closed = closed
        let review = content.review
        pages = [.opening] + (review.places.isEmpty ? [] : [.places]) + (review.seen.isEmpty ? [] : [.species]) + (review.milestones.isEmpty ? [] : [.milestones]) + [.months] + (review.day == nil ? [] : [.day]) + [.stamps]
    }
    private func model(_ page: Page) -> (any ReviewPlaying)? {
        switch page { case .opening: nil; case .places: places; case .species: species; case .milestones: milestones; case .months: months; case .day: day; case .stamps: stamps }
    }
    func isReady(_ page: Page) -> Bool { page == .opening || model(page) != nil }
    func layout(_ size: CGSize) {
        guard size.width > 100, size.height > 100, size != grid.size || !laid else { return }
        laid = true; grid = ReviewGrid(size)
        for page in pages { if let model = model(page) { model.layout(grid); if !model.runner.isRunning { model.rest() } } }
    }
    private var laid = false

    /// The pages, in the order they come.
    func make() async {
        let review = content.review, palette = content.palette
        let ground = Task.detached(priority: .userInitiated) { ReviewEarth(places: review.places.map { ($0.latitude, $0.longitude) }, regions: Set(review.places.compactMap(\.region))) }
        let all = review.seen.count, new = review.totals.new
        let numbers = Task.detached(priority: .userInitiated) { (ReviewNumber.layout(all), ReviewNumber.layout(new)) }
        let months = ReviewMonthsModel(content); months.layout(grid); self.months = months
        if pages.contains(.places), let made = ReviewPlacesModel(review, earth: await ground.value, palette: palette) { made.layout(grid); made.rest(); places = made; arrived(.places) }
        if pages.contains(.species) { let (a, b) = await numbers.value; let made = ReviewSpeciesModel(content, all: a, new: b); made.layout(grid); made.rest(); species = made; arrived(.species) }
        // Each reads its own photos first; the pages that are not shown yet are nobody's to wait for.
        let miles = pages.contains(.milestones) ? ReviewMilestonesModel(content) : nil, best = pages.contains(.day) ? ReviewDayModel(content) : nil
        miles?.layout(grid); best?.layout(grid)
        async let first: Void = miles?.load() ?? (), second: Void = best?.load() ?? (), third: Void = months.load()
        await first; if let miles { miles.rest(); milestones = miles; arrived(.milestones) }
        await second; if let best { best.rest(); day = best; arrived(.day) }
        await third
        await content.makeDiscs(species?.birds.map(\.seen.taxonID) ?? [], side: (species?.discNew ?? 0) > 60 ? 320 : 96) { [weak self] in await self?.calm() }
        guard !Task.isCancelled else { return }
        // The stamps last: they are made of all the others.
        await calm(); let source = ReviewStampSource(self); await source.load()
        let made = ReviewStampsModel(source); made.layout(grid); made.rest(); stamps = made; arrived(.stamps); await made.load { [weak self] in await self?.calm() }
    }
    /// Waits until nothing on the page moves: what is made on the main thread would hold it up.
    private func calm() async { while !Task.isCancelled, model(page)?.runner.isRunning == true || leaving != nil { try? await Task.sleep(for: .milliseconds(60)) } }
    /// What is open on a page is said by the page; the arrows and the way back follow it.
    private var watching: [AnyCancellable] = []
    private func watch() {
        watching = [species?.$opened.map { _ in () }.eraseToAnyPublisher(), milestones?.$wordsAside.map { _ in () }.eraseToAnyPublisher(), months?.$isOpen.map { _ in () }.eraseToAnyPublisher(), day?.$isBare.map { _ in () }.eraseToAnyPublisher()]
            .compactMap { $0?.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] in self?.objectWillChange.send() } }
    }
    private func arrived(_ page: Page) { watch(); if waiting == page { to(page) } }

    // MARK: In and out

    func open() {
        guard making == nil else { return }
        making = Task { [weak self] in await self?.make() }
        withAnimation(Self.window) { isOpen = true }
    }
    static var window: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: 0.75) }
    func close() {
        guard isOpen else { return }
        waiting = nil; if page != .opening { leave(page) }
        stop(); page = .opening
        // The tail waits where the first page has it, under the page that fades.
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { hasFallen = false }
        withAnimation(Self.window) { isOpen = false }
        making?.cancel()
        let wait = Self.window == nil ? 0 : 0.8
        cover.rest(); cover.hasJustClosed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.closed(); DispatchQueue.main.async { [cover = self?.cover] in cover?.hasJustClosed = false } }
    }
    /// Put away, whichever way: nothing goes on behind the page, and the pictures are let go.
    func end() { making?.cancel(); making = nil; for page in pages { model(page)?.runner.stop() }; content.forget() }
    private func stop() { for page in pages where page != leaving { model(page)?.runner.stop() } }

    // MARK: Turning

    func turn(_ step: Int) { if let i = pages.firstIndex(of: page), pages.indices.contains(i + step) { to(pages[i + step]) } }
    func to(_ next: Page) {
        guard isOpen, pages.contains(next), next != page else { waiting = nil; return }
        guard isReady(next) else { waiting = next; return }
        waiting = nil
        let from = page, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if from != .opening { leave(from) }
        // It stands at its beginning before it is seen: set back while already there, what it ends with showed for a moment.
        let model = model(next), plays = !still && (seen.insert(next).inserted || next == .months)
        if plays { _ = model?.tour(at: 0) } else { model?.rest() }
        // From the first page the next one comes over the falling tail; between the others the old one fades off the new.
        withAnimation(from == .opening && !still ? .easeOut(duration: 0.35) : nil) { page = next }
        withAnimation(still ? nil : next == .opening ? .timingCurve(0.2, 0.6, 0.2, 1, duration: 0.55) : .timingCurve(0.5, 0, 0.8, 0.4, duration: 0.5)) { hasFallen = next != .opening }
        if plays { model?.runner.run({ [weak model] t in model?.tour(at: t) ?? false }, end: { [weak model] in model?.rest() }) }
    }
    private func leave(_ page: Page) {
        turn += 1; let turn = turn; leaving = page
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            guard let self else { return }
            // Turned on quickly, a page may have gone already while another is going: it is not left running behind them.
            if self.page != page, self.turn == turn || leaving != page { model(page)?.runner.stop(); model(page)?.putAway(); model(page)?.rest() }
            if self.turn == turn { leaving = nil }
        }
    }
    /// ↑ and ↓: the birds of the best day, or the stamps.
    func step(_ by: Int) {
        if page == .day, let day, !day.isBare, !day.isTouring { day.step(by) }
        if page == .stamps, let stamps { let i = (stamps.chosen ?? -1) + by; stamps.choose(i < 0 ? nil : min(i, stamps.kinds.count - 1)) }
    }
    func roll(_ by: Int) { if page == .day, let day, !day.isBare, !day.isTouring { day.step(by) } }
    /// Esc: out of what is open on the page, else home.
    func back() {
        if let species, page == .species, species.opened != nil { species.close(); return }
        if let months, page == .months, months.isOpen { months.isOpen = false; return }
        if let milestones, page == .milestones, milestones.wordsAside { milestones.wordsAside = false; return }
        if let day, page == .day, day.isBare { day.open(false); return }
        if let stamps, page == .stamps, stamps.chosen != nil { stamps.choose(nil); return }
        close()
    }
    /// The page's own large photo: nothing else is on it.
    var isBare: Bool { page == .species && species?.opened != nil || page == .months && months?.isOpen == true || page == .milestones && milestones?.wordsAside == true || page == .day && day?.isBare == true }
}

/// The year's ground and the tail on it, from the size of the cover to the size of the window.
struct ReviewGround: View, @preconcurrency Animatable {
    let palette: ReviewPalette, tail: ReviewTail
    let cover: CGRect, size: CGSize
    /// See `ReviewCover.reach`; nil where the words stand beside it.
    var reach: CGFloat? = nil
    let time: Double
    /// 0 the cover, 1 the window; and 0 the first page, 1 below it.
    var open: Double, fall: Double
    var lifted: [Int: CGFloat] = [:]
    var animatableData: AnimatablePair<Double, Double> { get { .init(open, fall) } set { open = newValue.first; fall = newValue.second } }
    nonisolated static func box(_ cover: CGRect, _ size: CGSize, _ e: Double) -> CGRect {
        CGRect(x: cover.minX * (1 - e), y: cover.minY * (1 - e), width: cover.width + (size.width - cover.width) * e, height: cover.height + (size.height - cover.height) * e)
    }
    var body: some View {
        let box = Self.box(cover, size, open), a = ReviewCover.onCover(cover, reach: reach), b = ReviewCover.onPage(size)
        ZStack(alignment: .topLeading) {
            palette.ground.frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
            Canvas { context, _ in
                var c = context; let rise = ReviewTail.rising(at: time), k = ReviewMotion.mix(a.scale, b.scale, open)
                c.translateBy(x: ReviewMotion.mix(a.x, b.x, open), y: ReviewMotion.mix(a.y, b.y, open) + fall * size.height * 1.02); c.scaleBy(x: k * rise.scale, y: k * rise.scale); c.opacity = rise.opacity
                var moment = ReviewTail.opening(at: time); moment.lifted = lifted
                if fall < 0.999 { tail.draw(c, palette, moment: moment) }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
/// What of the window shows while it opens out of the cover.
private struct ReviewOpening: Shape {
    let cover: CGRect
    var open: Double
    var animatableData: Double { get { open } set { open = newValue } }
    func path(in rect: CGRect) -> Path { Path(roundedRect: ReviewGround.box(cover, rect.size, open), cornerRadius: AtlasStyle.Radius.card * (1 - open), style: .continuous) }
}

struct ReviewView: View {
    @ObservedObject var stage: ReviewStage
    @ObservedObject var cover: ReviewCover
    /// What the cover says, there again as it closes.
    let words: AnyView
    @State var hovered: Int?
    @State private var pointer = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack(alignment: .topLeading) {
                ReviewGround(palette: stage.content.palette, tail: cover.tail, cover: cover.frame, size: size, reach: cover.isCentred ? cover.reach : nil, time: cover.time, open: stage.isOpen ? 1 : 0, fall: stage.hasFallen ? 1 : 0, lifted: hovered.map { [$0: 1] } ?? [:])
                Color.clear.contentShape(.rect).onContinuousHover { phase in
                    if case .active(let p) = phase, stage.page == .opening, stage.isOpen { pointer = p; hovered = feather(p, size) } else { hovered = nil }
                }
                ReviewOpeningWords(content: stage.content, grid: stage.grid, on: stage.isOpen && stage.page == .opening)
                words.frame(width: cover.frame.width, height: cover.frame.height).offset(x: cover.frame.minX, y: cover.frame.minY)
                    .opacity(stage.isOpen ? 0 : 1).animation(reduceMotion ? nil : .easeOut(duration: 0.2).delay(stage.isOpen ? 0 : 0.55), value: stage.isOpen).allowsHitTesting(false)
                if stage.page != .opening { view(stage.page).id(stage.page).zIndex(1).transition(.asymmetric(insertion: .opacity, removal: .identity)) }
                if let leaving = stage.leaving, leaving != stage.page { ReviewGoing { view(leaving, gone: true) }.id(leaving).zIndex(2).allowsHitTesting(false) }
                if let hovered, stage.page == .opening, let week = stage.content.review.weeks.indices.contains(hovered) ? stage.content.review.weeks[hovered] : nil { plate(week, size).zIndex(3) }
                chrome.zIndex(4)
            }
            .onAppear { stage.layout(size) }.onChange(of: size) { _, new in stage.layout(new) }
        }
        .foregroundStyle(.white).clipShape(ReviewOpening(cover: cover.frame, open: stage.isOpen ? 1 : 0)).environment(\.colorScheme, .dark)
        .accessibilityIdentifier("page.review")
    }
    private func feather(_ p: CGPoint, _ size: CGSize) -> Int? {
        let at = ReviewCover.onPage(size); return cover.tail.feather(at: CGPoint(x: (p.x - at.x) / at.scale, y: (p.y - at.y) / at.scale))
    }
    @ViewBuilder private func view(_ page: ReviewStage.Page, gone: Bool = false) -> some View {
        switch page {
        case .places: if let model = stage.places { ReviewPlacesPage(model: model, wordsGone: gone) }
        case .species: if let model = stage.species { ReviewSpeciesPage(model: model, content: stage.content, wordsGone: gone) }
        case .milestones: if let model = stage.milestones { ReviewMilestonesPage(model: model, wordsGone: gone) }
        case .months: if let model = stage.months { ReviewMonthsPage(model: model, wordsGone: gone) }
        case .day: if let model = stage.day { ReviewDayPage(model: model, wordsGone: gone) }
        case .stamps: if let model = stage.stamps { ReviewStampsPage(model: model, wordsGone: gone) }
        case .opening: EmptyView()
        }
    }
    private func plate(_ week: YearReview.Week, _ size: CGSize) -> some View {
        let at = pointer
        return ReviewPlate {
            Text(ReviewText.days(week.first, week.last)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Group {
                Text([ReviewText.outings(week.outings), L("\(week.species.grouped) 种"), week.new > 0 ? L("新增 \(week.new) 种") : nil].compactMap { $0 }.joined(separator: " · "))
                AtlasTypesetting.text(week.places.prefix(3).map(shortPlaceName).joined(separator: L("、")) + (week.places.count > 3 ? "…" : "")).lineLimit(1)
            }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).padding(.top, 2)
        }
        .alignmentGuide(.leading) { v in -max(16, min(size.width - v.width - 16, at.x - v.width / 2)) }
        .alignmentGuide(.top) { v in -max(56, at.y - v.height - 18) }
    }

    /// The arrows at both sides and a dot for every page.
    @ViewBuilder private var chrome: some View {
        let grid = stage.grid, i = stage.pages.firstIndex(of: stage.page) ?? 0, on = stage.isOpen
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if i > 0 { arrow(-1).offset(x: (grid.margin - 38) / 2, y: grid.height / 2 - 19) }
            if i < stage.pages.count - 1 { arrow(1).offset(x: grid.width - (grid.margin + 38) / 2, y: grid.height / 2 - 19) }
            HStack(spacing: 0) {
                ForEach(stage.pages, id: \.self) { page in
                    Capsule().fill(.white.opacity(page == stage.page ? 1 : 0.5)).frame(width: page == stage.page ? 26 : 6, height: 6).padding(.horizontal, 3.5).frame(height: 24).contentShape(.rect).onTapGesture { stage.to(page) }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: stage.page)
            .frame(width: grid.width, height: 24).offset(y: (grid.bottom + grid.height) / 2 - 12).accessibilityHidden(true)
        }
        .opacity(on && !bare ? 1 : 0).allowsHitTesting(on && !bare)
        .animation(reduceMotion ? nil : on && i == 0 ? .easeOut(duration: 0.5).delay(0.7) : .easeOut(duration: 0.2), value: on)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: bare)
    }
    private var bare: Bool { stage.isBare }
    private func arrow(_ step: Int) -> some View {
        Button { stage.turn(step) } label: { AtlasIcon(symbol: step > 0 ? "chevron.right" : "chevron.left", size: 18).foregroundStyle(.white).frame(width: 38, height: 38).background(Color(review: 0x1C1C1C, 0.69), in: .circle).contentShape(.circle) }
            .buttonStyle(ReviewPlainStyle()).accessibilityLabel(step > 0 ? L("下一页") : L("上一页"))
    }
}
/// The page one leaves stays whole and fades, so that nothing is ever empty between two; its words go first, for those of the next stand
/// in the same place.
private struct ReviewGoing<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var gone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View { content.compositingGroup().opacity(gone ? 0 : 1).onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { gone = true } } }
}

/// The first page: the year, whose it is, and up to when.
private struct ReviewOpeningWords: View {
    let content: ReviewContent
    let grid: ReviewGrid
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let review = content.review, palette = content.palette, k: CGFloat = grid.pick(0.8, 1, 1.28), top = grid.numberLine + 48 * k, small = grid.noteSize
        let until = review.through.map { L("截至 \(OutingText.full($0))") }
        ZStack(alignment: .topLeading) {
            Color.clear
            ReviewLine(text: String(review.year), size: 176 * k, weight: .bold, tracking: -0.045 * 176 * k, x: grid.margin, y: top).modifier(come(0, 26))
            ReviewLine(text: L("年度回顾"), size: grid.unitSize, weight: .semibold, x: grid.margin, y: top + 64 * k).modifier(come(0.13, 18))
            ReviewLine(text: content.person, styled: AtlasTypesetting.text(content.person), size: small + 2, weight: .medium, color: .white.opacity(0.86), x: grid.margin, y: top + 106 * k).modifier(come(0.24, 14))
            if let until { ReviewLine(text: until, size: small, color: .white.opacity(0.62), x: grid.margin, y: top + (content.person.isEmpty ? 104 : 129) * k).modifier(come(0.33, 12)) }
            ZStack(alignment: .topLeading) {
                Color.clear
                HStack(spacing: 4) { ForEach(0..<4, id: \.self) { RoundedRectangle(cornerRadius: 3).fill(palette.feather($0)).frame(width: 14, height: 14) } }.offset(x: grid.margin, y: grid.bottom - 41)
                ReviewLine(text: palette.name, size: grid.pick(12, 12, 15), color: .white.opacity(0.72), x: grid.margin, y: grid.bottom - 5)
            }.modifier(come(0.42, 10))
        }
        .allowsHitTesting(false)
    }
    private func come(_ wait: Double, _ rise: CGFloat) -> Come { Come(on: on, wait: wait + 0.34, rise: rise, still: reduceMotion) }
    /// Each line rises a little and slows to a stop; all of them go at once.
    private struct Come: ViewModifier {
        let on: Bool, wait: Double, rise: CGFloat, still: Bool
        func body(content: Content) -> some View {
            content.offset(y: on ? 0 : rise).animation(still ? nil : on ? .timingCurve(0.16, 0.84, 0.3, 1, duration: 1.1).delay(wait) : .linear(duration: 0.01).delay(0.2), value: on)
                .opacity(on ? 1 : 0).animation(still ? nil : on ? .timingCurve(0.3, 0.1, 0.3, 1, duration: 0.75).delay(wait) : .easeOut(duration: 0.18), value: on)
        }
    }
}

/// The review among the covers of the home page: the tail rises and opens each time its turn comes.
struct ReviewCoverArt: View {
    @ObservedObject var cover: ReviewCover
    /// While the App itself is still opening the tail waits.
    @ObservedObject var opening: OpeningModel
    let turn: Bool
    /// Said once it is there, as a photo says it.
    var shown: (() -> Void)? = nil
    var isCentred = false
    private var plays: Bool { turn && opening.showsPage }
    var body: some View {
        GeometryReader { g in
            let box = CGRect(origin: .zero, size: g.size)
            ReviewGround(palette: cover.content.palette, tail: cover.tail, cover: box, size: g.size, reach: isCentred ? cover.reach : nil, time: cover.time, open: 0, fall: 0)
        }
        .clipped()
        .onAppear { cover.isCentred = isCentred; shown?(); if plays { cover.play() } }
        .onChange(of: plays) { _, on in if on, !cover.hasJustClosed { cover.play() } }
    }
}
struct ReviewCoverLink: View {
    var body: some View {
        HStack(spacing: 5) { Text(L("查看回顾")); AtlasIcon(symbol: "arrow.right", size: 10) }.font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.9)).lineLimit(1).fixedSize()
            // The arrow's point stands where other words end, not the room its drawing has round it.
            .padding(.trailing, -1.6)
    }
}
