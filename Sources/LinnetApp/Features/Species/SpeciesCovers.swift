import LinnetCore
import SwiftUI

/// The picture of a day in its square, or the sky of that hour with a small feather.
struct SpeciesCoverPicture: View, Equatable {
    let cover: LifeDexBrowserModel.Picture?
    let sun: Double
    let year: Int
    let pixels: Int
    /// Says that a picture cannot be read; without it there is only the plate.
    let speaks: Bool
    var plume = 1.0
    /// The photo that could not be read; tried again when a disk comes or its file is another (`StoredPhotoImage`), and then nothing is said over it.
    @State private var unreadable: UUID?
    @ObservedObject private var contents = PhotoContents.shared
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: Self, b: Self) -> Bool { a.cover == b.cover && a.sun == b.sun && a.year == b.year && a.pixels == b.pixels && a.speaks == b.speaks && a.plume == b.plume }
    /// Which picture it is, for one that takes another's place while it is looked at to come in gently.
    private var which: String { switch cover { case .work(let id, _): id.uuidString; case .original(let original): original.originalID.uuidString; case nil: "" } }
    var body: some View {
        ZStack { picture.transition(.opacity).id(which) }.animation(.easeOut(duration: 0.25), value: which)
    }
    @ViewBuilder private var picture: some View {
        switch cover {
        case .work(let id, let crop):
            StoredPhotoImage(photoID: id, fill: true, targetPixelSize: pixels, focus: .card, crop: crop, shown: { }, unreadable: { unreadable = id }, plate: unreadable == id ? Tint.plate(dark: scheme == .dark).color : AtlasStyle.Palette.raised)
                .onChange(of: [contents.disks, contents.revisions[id] ?? 0]) { _, _ in unreadable = nil }
                .overlay { if unreadable == id, speaks { Text(L("照片无法读取，所在磁盘可能未连接。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).multilineTextAlignment(.center).padding(.horizontal, 40).offset(y: 26) } }
        case .original(let original): OriginalCoverImage(cover: original, pixels: 1024, isMarked: false)
        case nil: SkyPlume(year: year, sun: sun, size: SkyPlume.page, plume: plume)
        }
    }
}

/// The ground of the page: the hue of the picture in the middle, going over into the next on the way there.
struct SpeciesGround: View {
    @ObservedObject var flow: SpeciesFlow
    @ObservedObject var page: SpeciesPageModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark, days = page.days, at = min(max(0, flow.position), Double(max(0, days.count - 1))), low = Int(at), high = min(days.count - 1, low + 1)
        (days.isEmpty ? Tint.plain(dark: dark) : page.ground(days[low], dark: dark).mixed(page.ground(days[high], dark: dark), at - Double(low))).color
            // A hue that was not known yet, or of a picture that took another's place, comes in gently.
            .animation(.easeOut(duration: 0.3), value: page.hues)
    }
}

/// A cover in its place in the row, going there or under the pointer: a leaning one turns a little this way and out of its shade.
private struct CoverPlace: ViewModifier, Animatable {
    let grid: SpeciesPageGeometry
    let k: CGFloat
    /// A sky without a photo is as light as the page: brighter still, it was gone.
    let brightens: Bool
    var lift: CGFloat
    nonisolated var animatableData: CGFloat { get { lift } set { lift = newValue } }
    func body(content: Content) -> some View {
        let dark = Color(red: 20 / 255, green: 24 / 255, blue: 32 / 255)
        content.brightness(brightens ? AtlasPhotoLight.brightness * lift : 0)
            .overlay {
                RoundedRectangle(cornerRadius: AtlasStyle.Radius.card)
                    .fill(LinearGradient(colors: [dark.opacity(0.26), dark.opacity(0.02)], startPoint: k > 0 ? .trailing : .leading, endPoint: k > 0 ? UnitPoint(x: 0.15, y: 0.5) : UnitPoint(x: 0.85, y: 0.5)))
                    .opacity(grid.leaning(k) * (1 - 0.55 * lift))
            }
            .projectionEffect(ProjectionTransform(grid.transform(k, lift: lift)))
    }
}

/// The covers of the days side by side: the one in the middle lies flat, the earlier ones lean at the left and the later ones at the right.
/// Clicks and the pointer are taken here for all of them.
struct SpeciesCoverRow: View {
    @ObservedObject var flow: SpeciesFlow
    @ObservedObject var page: SpeciesPageModel
    @ObservedObject var flight: PhotoFlight
    let grid: SpeciesPageGeometry
    let year: Int
    /// Other photos of the day may show behind the top of the middle one.
    let fans: Bool
    /// While a card grows into the middle one, or goes back: that one is not here, and those at its sides come last.
    let arrival: CGFloat
    let showsMiddle, answers: Bool
    /// The middle one is on its way to being looked at large, or back.
    private var isAway: Bool { flight.way?.isCover == true }
    private var isAnswering: Bool { answers && flight.way == nil }
    /// Large, the day's photo or one of those behind it.
    let open: (UUID?) -> Void
    let edit: (() -> Void)?
    /// What the pointer is on: the middle one, one behind it, or one at its side.
    private enum Spot: Equatable { case middle, behind(Int), side(Int) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var spot: Spot?
    @State private var pointer: CGPoint?
    /// The day whose other photos are there behind the middle one; whether they stand out; and whether they are to be gone quickly, for the page is turned.
    @State private var fanned: String?
    @State private var fanIsOut = false
    @State private var fanHurries = false
    @State private var hint: Task<Void, Never>?

    var body: some View {
        let days = page.days, position = CGFloat(flow.position), reach = grid.reach, side = grid.cover, rests = flow.isAtRest
        let _ = (page.pixels = Int(min(2000, side * 2)))
        let shown = days.indices.filter { abs(position - CGFloat($0)) <= reach }, near = min(max(0, days.count - 1), max(0, Int(position.rounded())))
        let highlight = AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)
        ZStack(alignment: .topLeading) {
            Color.clear
            if let fanned, let index = days.firstIndex(where: { $0.id == fanned }) {
                let k = position - CGFloat(index), day = days[index]
                // On the back of its own cover, wherever that goes. Left lying in the middle, they came to the front as soon as the cover had turned a
                // quarter of the way: a grey picture over everything for a moment, whenever the pointer had just been on the middle one.
                SpeciesFan(photos: day.behind, grid: grid, tint: page.ground(day, dark: scheme == .dark), still: reduceMotion, isOut: fanIsOut, hurries: fanHurries, pointed: { if case .behind(let at) = spot { at } else { nil } }())
                    .id(fanned).modifier(CoverPlace(grid: grid, k: k, brightens: false, lift: 0)).opacity(showsMiddle && !isAway ? 1 : 0)
                    .offset(x: grid.middle - side / 2, y: grid.top).zIndex(grid.height(k) - 1).transition(.identity)
            }
            ForEach(shown, id: \.self) { index in
                let k = position - CGFloat(index), day = days[index]
                SpeciesCoverPicture(cover: day.cover, sun: day.sun, year: year, pixels: abs(index - flow.settled.index) <= 1 || index == flow.goal ? page.pixels : 640, speaks: index == near, plume: day.cover == nil ? Double(max(0, 1 - abs(k) * 1.8)) : 1).equatable()
                    .frame(width: side, height: side).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    // As every photo in the app that opens with a click.
                    .modifier(AtlasPhotoLit(on: index == near && spot == .middle && !day.works.isEmpty, radius: AtlasStyle.Radius.card))
                    .modifier(CoverPlace(grid: grid, k: k, brightens: day.cover != nil, lift: spot == .side(index) ? 1 : 0))
                    // Also as it starts to turn (`spot` is nothing then): put back within one frame, the cover that was clicked twitched.
                    .animation(highlight, value: spot)
                    .offset(x: grid.middle - side / 2, y: grid.top)
                    .opacity(index == near && (!showsMiddle || isAway) ? 0 : 1).modifier(Comes(isHere: index == near || arrival == 1))
                    .zIndex(grid.height(k))
            }
            .allowsHitTesting(false)
            // The pictures themselves take no clicks: a leaning one is somewhere else than where it is laid out.
            SpeciesCoverSurface(grid: grid, edit: spot == .middle && days.indices.contains(near) && days[near].cover != nil ? edit : nil) { place in
                switch self.spot(at: place, days: days, near: near) {
                case .behind(let at): open(days[near].behind[at].id)
                case .side(let index): flow.go(to: index)
                case .middle: if rests || abs(position - CGFloat(near)) < 0.4 { open(nil) } else { flow.go(to: near) }
                case nil: break
                }
            } point: { point($0, days: days, near: near) }
            .offset(y: grid.top - SpeciesCoverSurface.over(grid)).zIndex(1001)
        }
        .frame(width: grid.page.width, height: grid.page.height, alignment: .topLeading).clipped()
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: spot == .middle)
        .onChange(of: isAnswering) { _, on in if !on { pointer = nil; spot = nil; fold(at: .zero, quickly: true) } }
        .onChange(of: rests) { _, rest in
            if !rest { spot = nil; fold(at: .zero, quickly: true) }
            // Come to rest under a pointer that did not move: what is there now answers, but nothing opens by itself.
            else if let pointer { spot = self.spot(at: pointer, days: page.days, near: flow.near) }
        }
    }

    /// `place`: across the page, and down from the top of the covers.
    private func spot(at place: CGPoint, days: [SpeciesDay], near: Int) -> Spot? {
        guard days.indices.contains(near) else { return nil }
        if place.y < 0 { return fanned == days[near].id && fanIsOut ? grid.peep(at: place.x, up: -place.y, count: days[near].behind.count).map { .behind($0) } : nil }
        return grid.cover(at: place.x, position: CGFloat(flow.position), count: days.count).map { $0 == near ? .middle : .side($0) }
    }
    /// The pointer over the middle one: it is lit and has its button at once, and after a moment there is more behind it.
    private func point(_ place: CGPoint?, days: [SpeciesDay], near: Int) {
        pointer = place
        let now = flow.isAtRest && isAnswering ? place.flatMap { spot(at: $0, days: days, near: near) } : nil, before = spot
        if now != before { spot = now }
        if flight.way == nil { flight.isLit = now == .middle }
        switch now {
        case .behind: hint?.cancel(); hint = nil
        case .middle:
            guard fans, days.indices.contains(near), days[near].works.count > 1 else { return }
            let id = days[near].id
            hint?.cancel(); hint = nil
            if fanned == id, fanIsOut { return }
            // There at once, hidden, so that its photos are read by the time they come out.
            if fanned != id { fanned = id; fanIsOut = false }
            hint = Task {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, spot == .middle, flow.isAtRest, page.day?.id == id else { return }
                fanHurries = false; fanIsOut = true
            }
        case .side, nil:
            // Once, as the pointer leaves: moving on elsewhere does not put it off.
            switch before { case .middle, .behind: fold(at: fanIsOut ? .milliseconds(220) : .zero); case .side, nil: break }
        }
    }
    private func fold(at delay: Duration, quickly: Bool = false) {
        hint?.cancel(); hint = nil
        guard fanned != nil else { return }
        hint = Task {
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            fanHurries = quickly; fanIsOut = false
            try? await Task.sleep(for: .milliseconds(480))
            if !Task.isCancelled { fanned = nil }
        }
    }
}

/// Takes the clicks and the pointer for the whole row, and carries the button in the corner of the middle one. One surface: with the button
/// beside it, the pointer on the button had left the picture, which took the button away again, and so on, and it could not be clicked.
struct SpeciesCoverSurface: View {
    let grid: SpeciesPageGeometry
    /// Nil while there is no button.
    let edit: (() -> Void)?
    /// Places are across the page, and down from the top of the covers: over it, where others may stand out, they are negative.
    let click: (CGPoint) -> Void
    let point: (CGPoint?) -> Void
    static func over(_ grid: SpeciesPageGeometry) -> CGFloat { (grid.peeps(open: true).last ?? 0) + 6 }
    var body: some View {
        let over = Self.over(grid)
        Color.clear.contentShape(.rect).onTapGesture { click(CGPoint(x: $0.x, y: $0.y - over)) }
            .overlay(alignment: .topLeading) {
                if let edit {
                    CoverButton(action: edit).padding(12).frame(width: grid.cover, height: grid.cover, alignment: .topTrailing).offset(x: grid.middle - grid.cover / 2, y: over).transition(.opacity)
                }
            }
            .frame(width: grid.page.width, height: grid.cover + over)
            .onContinuousHover { phase in if case .active(let place) = phase { point(CGPoint(x: place.x, y: place.y - over)) } else { point(nil) } }
    }
}

extension SpeciesDay {
    /// Up to three more photos of the day, those after its picture first.
    var behind: [Photo] {
        guard case .work(let id, _)? = cover, let at = works.firstIndex(where: { $0.id == id }) else { return Array(works.dropFirst().prefix(3)) }
        return Array((works[(at + 1)...] + works[..<at]).prefix(3))
    }
}

/// Up to three more photos of the day, peeping out over the top of the middle one from behind it: that there is more, not what. With the
/// pointer on them they stand further out, and the one under it further still, and lit.
/// They lie behind it at its own size, in its shade. Coming out they rise into the light one after the other, the nearest first, and grow narrower the
/// further back they stand; they go back the same way, the furthest first, and are never merely faded away.
private struct SpeciesFan: View {
    private enum Stage { case away, hint, open }
    let photos: [Photo]
    let grid: SpeciesPageGeometry
    let tint: Tint
    let still, isOut, hurries: Bool
    let pointed: Int?
    private var stage: Stage { !isOut ? .away : pointed == nil ? .hint : .open }
    var body: some View {
        let stage = stage, ups = grid.peeps(open: stage == .open), side = grid.cover
        let heights = photos.indices.map { stage == .away ? 0 : ups[$0] + (pointed == $0 ? 5 : 0) }
        ZStack(alignment: .top) {
            ForEach(Array(photos.enumerated()).reversed(), id: \.element.id) { i, photo in
                let lit = stage == .open && pointed == i, size = stage == .away ? 0.995 : 1 - grid.narrower[i] * 2 / side
                StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 640, focus: .card)
                    .frame(width: side, height: side)
                    .overlay { tint.color.opacity(lit ? 0 : 0.12 + Double(i) * 0.16) }
                    .overlay(alignment: .top) {
                        // As far down as it is seen: beside the round corners of the one before it that is a little more.
                        let seen = max(0, heights[i] - (i > 0 ? heights[i - 1] : 0)) / size, all = seen + AtlasStyle.Radius.card
                        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.26), location: seen / all), .init(color: .black.opacity(0.26), location: 1)], startPoint: .top, endPoint: .bottom).frame(height: all).opacity(lit ? 0.4 : 1)
                    }
                    .overlay { Color.black.opacity(stage == .away ? 0.1 : 0) }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .modifier(AtlasPhotoLit(on: lit, radius: AtlasStyle.Radius.card))
                    .scaleEffect(size, anchor: .top).offset(y: -heights[i])
                    .animation(still ? nil : going(to: stage, i), value: stage)
                    .animation(still ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.24), value: pointed)
            }
        }
        .frame(width: side, height: side, alignment: .top)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func going(to stage: Stage, _ i: Int) -> Animation {
        let fromBack = Double(photos.count - 1 - i)
        return switch stage {
        // Off quickly and a long way to rest.
        case .hint: .timingCurve(0.16, 1, 0.3, 1, duration: 0.46).delay(Double(i) * 0.04)
        case .open: .timingCurve(0.2, 0.9, 0.2, 1, duration: 0.34).delay(Double(i) * 0.02)
        // Softly off, and softly home.
        case .away: hurries ? .easeOut(duration: 0.16) : .timingCurve(0.45, 0, 0.15, 1, duration: 0.34).delay(fromBack * 0.035)
        }
    }
}

/// How high each day's stroke stands at this moment.
private struct DayStrokes: MovingFrame, Equatable {
    static let rest: CGFloat = 6, here: CGFloat = 14, steps: [CGFloat] = [20, 12, 10.5, 8.5]
    private(set) var heights: [CGFloat]
    init(at aim: [CGFloat]) { heights = aim }
    mutating func move(to aim: [CGFloat], over seconds: Double) -> Bool {
        if heights.count != aim.count { heights = aim; return false }
        let share = CGFloat(1 - exp(-seconds / 0.05)); var moving = false
        for i in aim.indices { let left = aim[i] - heights[i]; if abs(left) < 0.05 { heights[i] = aim[i] } else { heights[i] += left * share; moving = true } }
        return moving
    }
}

/// One stroke for each time the species was met, under the covers, as under the growth of the statistics page: the one in the middle stands
/// out, those near the pointer rise, and it says which day it is. A click or a drag leads there.
struct SpeciesDayLine: View {
    /// Not watched: hundreds of strokes were drawn with every frame of the way, and they change only from day to day.
    let flow: SpeciesFlow
    @ObservedObject var place: SpeciesPlace
    let days: [SpeciesDay]
    let grid: SpeciesPageGeometry
    @State private var pointed: Int?
    @State private var held = false
    @State private var dragged = false
    @State private var motion = FrameMotion<DayStrokes>()
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var strokes: (step: CGFloat, every: Int) { SpeciesPageGeometry.strokes(count: days.count, room: grid.cover, scale: scale) }
    private var step: CGFloat { strokes.step }
    private var wide: CGFloat { step * CGFloat(max(0, days.count - 1)) }
    /// Room beside the first and the last, so that a few strokes are not hard to point at.
    private var pad: CGFloat { max(24, (220 - wide) / 2) }

    var body: some View {
        let near = min(max(0, days.count - 1), place.index), every = strokes.every, last = max(0, days.count - 1) / every
        let stroke = { (day: Int) -> Int in min(last, Int((Double(day) / Double(every)).rounded())) }, here = stroke(near), over = pointed.map(stroke), aim = (days.isEmpty ? [] : Array(0...last)).map { i -> CGFloat in
            let away = over.map { abs(i - $0) } ?? 99
            return max(away < DayStrokes.steps.count ? DayStrokes.steps[away] : DayStrokes.rest, i == here ? DayStrokes.here : 0)
        }
        ZStack(alignment: .topLeading) {
            Strokes(motion: motion, aim: aim, near: here, at: CGFloat(near) * step, pointed: over, step: step * CGFloat(every), pad: pad)
            if let pointed, days.indices.contains(pointed) {
                let visit = days[pointed].visit
                StatisticsTooltip(title: OutingText.dated(OutingText.full(visit.date), OutingText.weekday(visit.date)), lines: visit.place.map { [SpeciesText.place(locationNameParts($0).primary)] } ?? [])
                    .placed(above: CGPoint(x: pad + CGFloat(pointed) * step, y: 0), in: CGRect(x: pad + wide / 2 - grid.page.width / 2 + 12, y: 0, width: grid.page.width - 24, height: 0))
                    .allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
            }
        }
        .frame(width: wide + pad * 2, height: 58, alignment: .topLeading)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: pointed != nil)
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active(let spot) = phase { pointed = index(spot.x) } else if !held { pointed = nil } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let at = index(value.location.x)
            pointed = at
            // Pressed, it goes there as by a click on a cover; dragged, it stays under the pointer.
            if !dragged, abs(value.translation.width) < 3 { if !held { flow.go(to: at) } } else { dragged = true; flow.hold(at: Double((value.location.x - pad) / step)) }
            held = true
        }.onEnded { _ in held = false; if dragged { dragged = false; flow.release() } })
        .onChange(of: aim, initial: true) { _, aim in motion.go(to: aim, still: reduceMotion) }
        .onDisappear { motion.stop() }
        .offset(x: ((grid.middle - wide / 2 - pad) * scale).rounded() / scale, y: grid.strokes - 30)
        .accessibilityHidden(true)
    }
    private func index(_ x: CGFloat) -> Int { min(days.count - 1, max(0, Int(((x - pad) / step).rounded()))) }

    private struct Strokes: View {
        @ObservedObject var motion: FrameMotion<DayStrokes>
        let aim: [CGFloat]
        /// The stroke of the day in the middle, which stands where that day is, though it has none of its own.
        let near: Int
        let at: CGFloat
        let pointed: Int?
        let step, pad: CGFloat
        @Environment(\.displayScale) private var scale
        var body: some View {
            let now = motion.frame?.heights ?? aim, thin = SpeciesPageGeometry.stroke(step: step, scale: scale)
            Canvas { context, _ in
                // Those of one ink together.
                var rest = Path(), beside = Path(), here = Path()
                for i in aim.indices {
                    let height = i < now.count ? now[i] : aim[i], width: CGFloat = i == near ? 4 : thin, away = pointed.map { abs(i - $0) } ?? 99
                    let stroke = CGRect(x: ((pad + (i == near ? at : CGFloat(i) * step) + 1 - width / 2) * scale).rounded() / scale, y: 30 - height, width: width, height: height), corner = CGSize(width: width / 2, height: width / 2)
                    if i == near || away == 0 { here.addRoundedRect(in: stroke, cornerSize: corner) } else if away <= 3 { beside.addRoundedRect(in: stroke, cornerSize: corner) } else { rest.addRoundedRect(in: stroke, cornerSize: corner) }
                }
                let ink = AtlasStyle.Palette.ink
                context.fill(rest, with: .color(ink.opacity(0.28))); context.fill(beside, with: .color(ink.opacity(0.45))); context.fill(here, with: .color(ink))
            }
            .allowsHitTesting(false)
        }
    }
}
