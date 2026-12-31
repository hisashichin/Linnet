import LinnetCore
import SwiftUI

/// Which strip is open, and how it got there.
@MainActor final class HomeStripsPlayer: ObservableObject {
    @Published private(set) var motion = HomeStripMotion.at(0, of: 0)
    var open: Int { motion.to }
    func stand(at i: Int, of count: Int) { motion = .at(i, of: count) }
    func turn(to i: Int, _ kind: HomeStripMotion.Kind) {
        guard i != open, motion.from.indices.contains(i) else { return }
        motion = motion.turned(to: i, at: CACurrentMediaTime(), kind: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .still : kind)
    }
    func step(_ by: Int) { let n = motion.from.count; if n > 1 { turn(to: (open + by + n) % n, .asked) } }
    var now: [Double] { motion.open(motion.part(at: CACurrentMediaTime())) }
}

/// The cover of the home page: the year as strips, one for every outing with a finished photo, the earliest at the left. One stands open and
/// shows its photo whole; the others show its colours. Every few seconds the next of today's opens, unless the pointer is on the cover. In
/// December and January the year in review stands at the right end and opens first.
struct HomeStripsCover: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var player: HomeStripsPlayer
    let strips: [HomeStrip]
    /// Today's photos in their order.
    let today: [Int]
    let review: ReviewCover?
    let opening: OpeningModel
    let isReviewOpen: Bool
    let openReview: (AnyView) -> Void
    let size: CGSize
    let title: String
    let numbers: [(Int, String)]
    let caption: (HomeStrip) -> Text?
    let look: (HomeStrip) -> Void
    let coverShown: () -> Void
    let unreadable: (UUID) -> Void
    @StateObject private var pictures = HomeStripPictures()
    @State private var pointer: CGFloat?
    @State private var pointed: Int?
    @State private var hasShown = false
    /// The time the open one has before the next, while it runs.
    @State private var turn: HomeTurnLine.Turn?
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func ratio(_ photo: Photo) -> CGFloat {
        guard let w = photo.fields.pixelWidth, let h = photo.fields.pixelHeight, w > 0, h > 0 else { return 1.5 }
        return min(4, max(0.3, CGFloat(w) / CGFloat(h)))
    }
    private var layout: HomeStripLayout { HomeStripLayout(size: size, ratios: strips.map { Self.ratio($0.photo) }, hasReview: review != nil) }
    private var last: Int { strips.count }
    private var onReview: Bool { review != nil && player.open == last }
    /// What is said at the right: of the strip under the pointer, else of the open one.
    private var told: Int { pointed ?? player.open }

    var body: some View {
        stage
            .task(id: strips.map(\.photo.id)) {
                await pictures.colors(of: strips, model: model)
                // With the review open there is no photo to wait for.
                if !Task.isCancelled, onReview, !hasShown { shown() }
            }
            .task(id: Wanted(ids: strips.map(\.photo.id), today: today, open: player.open, size: size, scale: scale)) { await read() }
            // Passed over, a strip is not worth a file; where the pointer stays it is.
            .task(id: pointed) {
                guard let pointed, strips.indices.contains(pointed) else { return }
                try? await Task.sleep(for: .milliseconds(40)); if !Task.isCancelled { await read(pointed) }
            }
            // What is under a pointer at rest has changed once a strip has opened.
            .task(id: player.motion.began) { try? await Task.sleep(for: .seconds(player.motion.duration)); if !Task.isCancelled { point() } }
            .task(id: Turn(open: player.open, waits: pointer != nil || isReviewOpen || model.isViewingPhoto || reduceMotion)) { await takeTurns() }
    }
    private var stage: some View {
        picture
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            .onContinuousHover { phase in if case .active(let at) = phase { pointer = at.x } else { pointer = nil }; point() }
            .gesture(SpatialTapGesture().onEnded { tap in press(at: tap.location.x) })
            .accessibilityElement(children: .ignore).accessibilityIdentifier("home.season").accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton).accessibilityAction { press(player.open) }
            .accessibilityAdjustableAction { player.step($0 == .increment ? 1 : -1) }
    }
    private var spoken: Text {
        let words = Text(verbatim: ([title] + numbers.map { "\($0.0) \($0.1)" }).joined(separator: "，"))
        guard strips.indices.contains(player.open), let open = caption(strips[player.open]) else { return words }
        return Text("\(words)，\(open)")
    }
    private var picture: some View {
        ZStack(alignment: .bottomLeading) {
            if let review { reviewStrip(review) }
            if let painter = HomeStripsPainter.shared { art(painter) } else if !onReview, strips.indices.contains(player.open) {
                StoredPhotoImage(photoID: strips[player.open].photo.id, fill: true, targetPixelSize: 2400, focus: .cover, shown: { shown() }).overlay { HomeCoverShade() }
            }
            if onReview, let review { HomeCoverWords(title: HomeCoverWords.title(review), numbers: HomeCoverWords.numbers(review), trailing: AnyView(trailing)) }
            else { HomeCoverWords(title: title, numbers: numbers, trailing: AnyView(trailing)) }
            // Under the words at the right, 6 points below them, its right end under theirs.
            HomeTurnLine(turn: turn).frame(width: HomeTurnLine.size.width, height: HomeTurnLine.size.height).padding(.trailing, HomeCoverWords.margin).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .trailing).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    /// It stands still under the strips, which part before it and close over it.
    private func reviewStrip(_ review: ReviewCover) -> some View {
        ReviewCoverArt(cover: review, opening: opening, turn: onReview && !isReviewOpen, isCentred: true)
            .frame(width: layout.reviewOpen, height: size.height)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { review.frame = $0 }
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
    private func art(_ painter: HomeStripsPainter) -> some View {
        let ids = strips.map(\.photo.id); var at: [Int: HomeStripPicture] = [:], waits: (@MainActor () -> Void)?
        for (i, id) in ids.enumerated() { if let found = pictures.pictures[id] { at[i] = found } }
        if !hasShown, !onReview { waits = { shown() } }
        return HomeStripsArt(layout: layout, motion: player.motion, pointed: pointed, dark: scheme == .dark, colors: pictures.colored == ids ? pictures.colors : nil, pictures: at,
                             shown: waits, painter: painter)
    }

    @ViewBuilder private var trailing: some View {
        let i = told
        ZStack(alignment: .trailing) {
            Group {
                if i >= last { ReviewCoverLink() }
                else if let text = caption(strips[i]) { text.font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.9)).lineLimit(1).padding(.trailing, -Self.room(after: strips[i])) }
            }
            .id(i).transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: pointed == nil ? 0.5 : 0.2), value: i)
    }

    /// The empty room at the right of the date's last sign ("日" has two points of it): the words end with their strokes where the line under
    /// them does, not with their box.
    private static func room(after strip: HomeStrip) -> CGFloat {
        guard let last = OutingText.full(String(strip.taken.prefix(10))).last else { return 0 }
        let ink = ReviewInk.edges(String(last), size: 11.5, weight: .regular); return max(0, ink.advance - ink.right)
    }

    // MARK: The pointer

    private func hit(_ x: CGFloat) -> Int? { layout.strip(at: x, open: player.now, main: player.open, now: pointed) }
    private func point() { let new = pointer.flatMap(hit); if new != pointed { pointed = new } }
    private func press(at x: CGFloat) { if let i = hit(x) { press(i) } }
    /// A closed one opens; the open one shows its photo large, or leads into the review.
    private func press(_ i: Int) {
        if i != player.open { player.turn(to: i, .asked); return }
        if i >= last { openReview(AnyView(HomeCoverWords(title: "", numbers: [], trailing: AnyView(ReviewCoverLink())))) } else { look(strips[i]) }
    }

    // MARK: Photos and turns

    private struct Wanted: Equatable { let ids: [UUID], today: [Int], open: Int, size: CGSize, scale: CGFloat }
    private struct Turn: Equatable { let open: Int, waits: Bool }
    private func read(_ i: Int) async {
        guard strips.indices.contains(i), size.height > 0 else { return }
        let strip = strips[i], layout = layout
        if !(await pictures.read(strip, open: layout.open(i), height: size.height, ratio: layout.ratios[i], scale: scale, model: model)), !Task.isCancelled { unreadable(strip.photo.id) }
    }
    private func read() async {
        // A window being resized settles first.
        if hasShown { try? await Task.sleep(for: .milliseconds(120)); if Task.isCancelled { return } }
        let all = layout.showsClosed, order = [player.open] + today + (all ? Array(strips.indices) : []); var seen = Set<Int>()
        for i in order where strips.indices.contains(i) && seen.insert(i).inserted { await read(i); if Task.isCancelled { return } }
        // The one that closes keeps its photo until it has.
        let ends = player.motion.began + player.motion.duration - CACurrentMediaTime()
        if ends > 0 { try? await Task.sleep(for: .seconds(ends + 0.1)); if Task.isCancelled { return } }
        if let pointed { seen.insert(pointed) }
        pictures.keep(Set(seen.filter(strips.indices.contains).map { strips[$0].photo.id }))
    }
    private func shown() { hasShown = true; coverShown() }
    private func takeTurns() async {
        turn = nil
        guard pointer == nil, !isReviewOpen, !model.isViewingPhoto, !reduceMotion else { return }
        // Its time begins once it has opened; after the pointer has left, anew.
        let opens = player.motion.began + player.motion.duration - CACurrentMediaTime()
        if opens > 0 { try? await Task.sleep(for: .seconds(opens)) }
        guard !Task.isCancelled, HomeStrips.next(after: player.open, in: today, review: review == nil ? nil : last) != nil else { return }
        turn = .init(began: CACurrentMediaTime(), lasts: HomeStrips.interval)
        try? await Task.sleep(for: .seconds(HomeStrips.interval))
        // Nobody looks at a window that is covered.
        while !Task.isCancelled, !NSApp.occlusionState.contains(.visible) { try? await Task.sleep(for: .seconds(1)) }
        guard !Task.isCancelled, let next = HomeStrips.next(after: player.open, in: today, review: review == nil ? nil : last) else { return }
        player.turn(to: next, .turn)
    }
}

/// How much of its time the open strip still has: a short line under its words that fills. It is as long under every photo and under the year in
/// review, and shorter than the shortest of their words. The window server moves it, so the app draws nothing for it; where nothing takes its turn
/// it fades as it stands.
struct HomeTurnLine: NSViewRepresentable {
    struct Turn: Equatable { let began: Double, lasts: Double }
    static let size = CGSize(width: 48, height: 3)
    let turn: Turn?
    func makeNSView(context: Context) -> Line { Line(frame: CGRect(origin: .zero, size: Self.size)) }
    func updateNSView(_ line: Line, context: Context) { line.show(turn) }

    final class Line: NSView {
        private(set) var turn: Turn?
        let fill = CALayer()
        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true; layer?.cornerRadius = HomeTurnLine.size.height / 2; layer?.backgroundColor = NSColor.white.withAlphaComponent(0.3).cgColor; layer?.opacity = 0
            fill.anchorPoint = CGPoint(x: 0, y: 0); fill.bounds = CGRect(x: 0, y: 0, width: HomeTurnLine.size.height, height: HomeTurnLine.size.height)
            fill.cornerRadius = HomeTurnLine.size.height / 2; fill.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
            layer?.addSublayer(fill)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func show(_ new: Turn?) {
            guard new != turn else { return }
            turn = new; let full = HomeTurnLine.size.width, dot = HomeTurnLine.size.height, stands = (fill.presentation() ?? fill).bounds.width
            CATransaction.begin(); CATransaction.setDisableActions(true)
            fill.removeAnimation(forKey: "time"); fill.bounds.size.width = new == nil ? stands : full
            if let new {
                let time = CABasicAnimation(keyPath: "bounds.size.width")
                time.fromValue = dot; time.toValue = full; time.duration = new.lasts; time.beginTime = fill.convertTime(new.began, from: nil); time.fillMode = .both; time.isRemovedOnCompletion = false
                fill.add(time, forKey: "time")
            }
            let shown: Float = new == nil ? 0 : 1, fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = (layer?.presentation() ?? layer)?.opacity; fade.toValue = shown; fade.duration = new == nil ? 0.15 : 0.3
            layer?.opacity = shown; layer?.add(fade, forKey: "shown")
            CATransaction.commit()
        }
    }
}
