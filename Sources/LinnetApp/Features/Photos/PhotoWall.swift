import AppKit
import LinnetCore
import SwiftUI

/// The works wall on its way between its two arrangements, without the inspector and beside it. It is laid out at once for the one it is going
/// to, and shown moved and sized so that at the beginning it looks as it did: no photo is laid out anew on the way.
@MainActor final class WallTurn: ObservableObject {
    /// 0 without the inspector, 1 beside it.
    @Published private(set) var place: CGFloat = 0
    /// How much further down the wall is scrolled without the inspector than beside it, so that the photo chosen stays at its height.
    private(set) var shift: CGFloat = 0
    private(set) var isMoving = false
    private var motion = Settling(place: 0)
    private let beat = ScreenBeat()
    /// `shift` is taken only at rest: turned back on the way, the wall goes back the way it came.
    func go(open: Bool, shift: CGFloat, still: Bool) {
        if !isMoving { self.shift = shift }
        isMoving = true; motion.place = place * 1000
        let aim: CGFloat = open ? 1000 : 0
        let runs = !still && beat.start { [weak self] seconds in
            guard let self else { return false }
            let moves = motion.move(to: aim, over: seconds); isMoving = moves; place = motion.place / 1000; return moves
        }
        if !runs { stand(open: open) }
    }
    func stand(open: Bool) { beat.stop(); isMoving = false; motion = Settling(place: open ? 1000 : 0); let end: CGFloat = open ? 1 : 0; if place != end { place = end } }
}

/// Puts a part of the wall where it belongs, which has a place in either arrangement.
struct WallPlace: ViewModifier {
    @ObservedObject var turn: WallTurn
    let plain, open: CGRect
    /// The arrangement it is laid out in.
    let isOpen: Bool
    /// What is said at the left is there only without the inspector, what is said above the photos only beside it.
    var shows = Shows.always
    enum Shows { case always, plain, open }
    /// Where it is seen, in the wall as it is laid out.
    static func seen(plain: CGRect, open: CGRect, isOpen: Bool, shift: CGFloat, place: CGFloat) -> CGRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * place }
        return CGRect(x: mix(plain.minX, open.minX), y: mix(plain.minY - (isOpen ? shift : 0), open.minY + (isOpen ? 0 : shift)), width: mix(plain.width, open.width), height: mix(plain.height, open.height))
    }
    @ViewBuilder func body(content: Content) -> some View {
        let here = Self.seen(plain: plain, open: open, isOpen: isOpen, shift: turn.shift, place: turn.place), laid = isOpen ? open : plain
        let there = shows == .plain ? 1 - ReviewMotion.smooth(turn.place * 1.7) : shows == .open ? ReviewMotion.smooth((turn.place - 0.45) / 0.55) : 1
        let placed = content.scaleEffect(CGSize(width: here.width / max(1, laid.width), height: here.height / max(1, laid.height)), anchor: .topLeading).offset(x: here.minX, y: here.minY)
        if shows == .always { placed } else { placed.opacity(there)
            // Not on the way: the second click of a double-click is the photo's, though a date may have come under it.
            .allowsHitTesting(shows == .open ? turn.place == 1 : there > 0.5).accessibilityHidden(there < 0.5) }
    }
}

/// Which part of the wall is built: what is seen and a good way beyond, moved on in steps.
@MainActor final class WallWindow: ObservableObject {
    static let step: CGFloat = 120, beyond: CGFloat = 480
    @Published private(set) var from: CGFloat = 0
    func show(_ offset: CGFloat) { let new = (offset / Self.step).rounded(.down) * Self.step; if new != from { from = new } }
}

/// The works wall's days, and where they stand, kept as long as the photos, the outings and the page are the same: worked out again with every
/// photo chosen, a wall of forty thousand answered a fifth of a second late. (Two arrays of one storage are equal at once, without a look at them.)
@MainActor final class WallContents {
    private(set) var months: [PhotoTimelineMonth] = [], days: [PhotoTimelineDay] = [], entries: [PhotoWallPlan.Entry] = []
    private(set) var ids: [(id: String, photos: [UUID])] = []
    /// The days the index stands for: all that match, read or not; those on the wall while it shows a list of its own.
    private(set) var index: [PhotoIndexDay] = []
    /// How often it was worked out.
    private(set) var made = 0
    private var from: (photos: [Photo], outings: [Outing], oldestFirst: Bool, counts: [String: Int]?)?
    private var laid: (page: PhotoWallPlan.Page, drawer: CGFloat, plain: PhotoWallPlan, open: PhotoWallPlan)?

    func take(_ photos: [Photo], outings: [Outing], oldestFirst: Bool, counts: [String: Int]?) {
        if let from, from.photos == photos, from.outings == outings, from.oldestFirst == oldestFirst, from.counts == counts { return }
        from = (photos, outings, oldestFirst, counts); laid = nil; made += 1
        months = PhotoTimeline.months(photos, outings: outings, oldestFirst: oldestFirst); var counts = counts
#if DEBUG
        if PhotoTimeline.demoEnabled { months = PhotoTimeline.demo(from: photos); counts = nil }
#endif
        days = months.flatMap(\.days); ids = days.map { ($0.id, $0.photos.map(\.id)) }
        entries = days.map { PhotoWallPlan.Entry(id: $0.id, count: $0.photos.count, lines: WallDayWords($0).lines) }
        index = counts.map { PhotoIndexDay.ordered($0, outings: outings, oldestFirst: oldestFirst) } ?? PhotoIndexDay.read(months)
    }
    func plans(_ page: PhotoWallPlan.Page, drawer: CGFloat) -> (plain: PhotoWallPlan, open: PhotoWallPlan) {
        if let laid, laid.page == page, laid.drawer == drawer { return (laid.plain, laid.open) }
        let plain = PhotoWallPlan(page, days: entries, isOpen: false, drawer: drawer), open = PhotoWallPlan(page, days: entries, isOpen: true, drawer: drawer)
        laid = (page, drawer, plain, open); return (plain, open)
    }
}

/// The wall's rows and words that are near what is seen. Scrolled on, those already there are kept as they are: made anew with every step, the
/// whole of what was seen, the wall halted for a few frames each time.
struct WallRows<Cell: View, Beside: View, Above: View>: View {
    /// What a row, or a day's words, are made of.
    struct RowKey: Equatable, Sendable { let photos: [Photo]; let chosen: [Bool]; let side: CGFloat; let outings: [Outing]; let isBusy: Bool }
    struct WordsKey: Equatable, Sendable { let id: String; let count: Int; let places: [String]; let outings: [Outing]; let width: CGFloat; let rests: Bool }
    @ObservedObject var window: WallWindow
    let turn: WallTurn
    let plain, open: PhotoWallPlan
    let isOpen: Bool
    let height: CGFloat
    let days: [PhotoTimelineDay]
    let chosen: Set<UUID>
    /// The library is at work; and the page takes no presses.
    let isBusy, rests: Bool
    @ViewBuilder let cell: (Photo) -> Cell
    @ViewBuilder let beside: (PhotoTimelineDay) -> Beside
    @ViewBuilder let above: (PhotoTimelineDay) -> Above
    var body: some View {
        let plan = isOpen ? open : plain, low = window.from - WallWindow.beyond, high = window.from + WallWindow.step + height + WallWindow.beyond
        ForEach(plan.rows(from: low, to: high)) { row in
            let day = days[row.day], first = row.row * plan.columns, side = plan.side
            let photos = Array(day.photos[min(first, day.photos.count)..<min(first + plan.columns, day.photos.count)])
            Kept(key: RowKey(photos: photos, chosen: photos.map { chosen.contains($0.id) }, side: side, outings: day.outings, isBusy: isBusy)) {
                HStack(spacing: PhotoWallPlan.space) { ForEach(photos) { cell($0).frame(width: side, height: side) } }
            }
            .equatable().frame(width: plan.width, height: side, alignment: .leading)
            .modifier(WallPlace(turn: turn, plain: plain.rect(row), open: open.rect(row), isOpen: isOpen))
        }
        ForEach(Array(plan.days(from: low, to: high)), id: \.self) { index in
            let day = days[index]
            if !open.saysAbove || !isOpen || turn.isMoving || turn.place < 1 {
                let lines = CGFloat(plain.days[index].entry.lines) * PhotoWallPlan.line, room = plan.days[index].height - lines + 10
                Kept(key: key(day, plan.labelWidth)) { VStack(alignment: .leading, spacing: 0) { beside(day) } }.equatable().frame(width: plan.labelWidth, height: lines, alignment: .topLeading)
                    .modifier(StaysInView(top: 15, room: room))
                    .modifier(WallPlace(turn: turn, plain: place(plain, index, lines), open: place(open, index, lines), isOpen: isOpen, shows: open.saysAbove ? .plain : .always))
            }
            if open.saysAbove {
                Kept(key: key(day, open.width)) { above(day) }.equatable().frame(height: 20).padding(.top, 8).padding(.bottom, 5).frame(width: open.width, alignment: .leading).background(AtlasStyle.Palette.content)
                    .modifier(StaysInView(top: 0, room: plan.days[index].height))
                    .modifier(WallPlace(turn: turn, plain: strip(plain, index), open: strip(open, index), isOpen: isOpen, shows: .open))
            }
        }
    }
    private func key(_ day: PhotoTimelineDay, _ width: CGFloat) -> WordsKey { WordsKey(id: day.id, count: day.photos.count, places: day.places, outings: day.outings, width: width, rests: rests) }
    private func place(_ plan: PhotoWallPlan, _ day: Int, _ height: CGFloat) -> CGRect { CGRect(x: plan.labelLeft, y: plan.days[day].top - 5, width: plan.labelWidth, height: height) }
    /// Not made smaller with the photos: words keep their size.
    private func strip(_ plan: PhotoWallPlan, _ day: Int) -> CGRect { CGRect(x: plan.left, y: plan.days[day].top - PhotoWallPlan.strip, width: open.width, height: PhotoWallPlan.strip) }
}

/// Stays `top` below the window's upper edge as long as what belongs to it passes by, `room` further down than where it stands.
struct StaysInView: ViewModifier {
    let top, room: CGFloat
    func body(content: Content) -> some View {
        content.visualEffect { [top, room] content, place in content.offset(y: min(max(0, top - place.frame(in: .scrollView(axis: .vertical)).minY), max(0, room))) }
    }
}

/// What is said of a day: when, where and how many. "2026年11月19日 周四 →", its place, its town, "32 张"; the date leads to its outing.
struct WallDayWords {
    let date, weekday: String
    /// eBird writes "台東区--上野恩賜公園": the place first, its town under it. Several places have a line each.
    let places: [String]
    /// The places alone, where all are said in one line.
    let short: [String]
    let count: String
    var lines: Int { 2 + max(1, places.count) }
    init(_ day: PhotoTimelineDay) {
        let known = day.id.count == 10
        date = known ? OutingText.full(day.id) : L("日期不明"); weekday = known ? OutingText.weekday(day.id) : ""
        if day.places.count == 1, let whole = day.places.first {
            let parts = whole.components(separatedBy: "--")
            places = parts.count > 1 ? [parts.dropFirst().joined(separator: "--"), parts[0]] : [whole]
        } else { places = day.places.prefix(3).map(SpeciesText.place) }
        var said = Set<String>()
        short = day.places.map { place in let parts = place.components(separatedBy: "--"); return parts.count > 1 ? parts.dropFirst().joined(separator: "--") : place }.filter { said.insert($0).inserted }
        count = L("\(day.photos.count) 张")
    }
}

/// The date that leads to the day's outing, in the two sizes the wall says it in. With several outings that day it lets one be chosen.
struct WallDate<Choices: View, After: View>: View {
    let words: WallDayWords
    let size: CGFloat
    let outings: Int
    let open: () -> Void
    @ViewBuilder let choices: () -> Choices
    /// What follows the weekday on the same line and leads there too.
    @ViewBuilder let after: () -> After
    var body: some View {
        if outings > 1 {
            Menu(content: choices) { said(false).overlay(alignment: .trailing) { Text(verbatim: "→").font(.system(size: 11)).foregroundStyle(AtlasStyle.Palette.ink.opacity(0.42)).fixedSize().alignmentGuide(.trailing) { _ in -5 }.accessibilityHidden(true) } }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).pointerStyle(.link).accessibilityLabel(L("打开出行"))
        } else { SpeciesLink(isActive: outings == 1, action: open) { said($0) }.accessibilityHint(outings == 1 ? L("打开出行") : "") }
    }
    private func said(_ pointed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: size > 13 ? 10 : 12) {
            Text(words.date).font(.system(size: size, weight: .semibold)).foregroundStyle(pointed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink).fixedSize()
            if !words.weekday.isEmpty { Text(words.weekday).font(AtlasStyle.Scale.body).foregroundStyle(pointed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).fixedSize() }
            after()
        }
        .monospacedDigit().lineLimit(1).accessibilityElement(children: .combine)
    }
}

/// The wall's parts lie one over another, each where `WallPlace` shows it. None is asked for its size: asked again of all of them with every picture
/// that arrived, that took longer than a frame.
struct WallLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for part in subviews { part.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}
