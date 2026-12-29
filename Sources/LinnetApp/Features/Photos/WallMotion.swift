import AppKit
import SwiftUI

/// Something on its way to where it belongs, as a spring that just does not swing: it sets off gently, comes to rest gently, and sent
/// elsewhere on the way it keeps its speed instead of starting again.
struct Settling {
    var place: CGFloat, speed: CGFloat = 0
    /// How soon it is there: about 6 / `rate` seconds. This is `Animation.smooth(duration: 0.28)`, which the inspector slides with.
    static let rate = 2 * Double.pi / 0.28
    /// Whether it is still moving.
    mutating func move(to aim: CGFloat, over seconds: Double, rate: Double = Self.rate) -> Bool {
        let far = Double(place - aim), push = Double(speed) + rate * far, fade = exp(-rate * seconds)
        place = aim + CGFloat((far + push * seconds) * fade); speed = CGFloat((Double(speed) - rate * push * seconds) * fade)
        guard abs(place - aim) > 0.3 || abs(speed) > 10 else { place = aim; speed = 0; return false }
        return true
    }
}

/// How far the wall stands to the left, making room for the inspector over its right side. Read only by what moves: the wall is not drawn
/// again for each point of a swipe.
@MainActor final class WallAside: ObservableObject {
    @Published private(set) var x: CGFloat = 0
    /// Where it will stand.
    private(set) var aim: CGFloat = 0
    private var motion = Settling(place: 0)
    private let beat = ScreenBeat()
    func go(to aim: CGFloat, speed: CGFloat? = nil, still: Bool) {
        self.aim = aim; motion.place = x; if let speed { motion.speed = speed }
        let runs = !still && beat.start { [weak self] seconds in
            guard let self else { return false }
            let moves = motion.move(to: self.aim, over: seconds); x = motion.place; return moves
        }
        if !runs { beat.stop(); motion = Settling(place: aim); x = aim }
    }
    /// Under the fingers.
    func hold(at x: CGFloat) { beat.stop(); motion = Settling(place: x); self.x = x; aim = x }
}
struct WallStepsAside: ViewModifier {
    @ObservedObject var aside: WallAside
    /// The index of days at the wall's left edge gives way to the photos.
    var hides = false
    func body(content: Content) -> some View { content.offset(x: hides ? 0 : -aside.x).opacity(hides ? max(0, 1 - Double(aside.x) / 24) : 1) }
}

/// A swipe to the side over the wall: it goes with the fingers, resists at either end, and let go it comes to rest at the end it was going to,
/// never half way with the photos cut.
struct SidewaysSwipe {
    enum Outcome: Equatable { case notMine, taken, follow(CGFloat), settle(CGFloat, speed: CGFloat) }
    /// Which way it goes, decided once the fingers have gone far enough to tell.
    private var isSideways: Bool?, gone = CGPoint.zero
    private var start: CGFloat = 0, last: TimeInterval = 0, speed: CGFloat = 0

    mutating func begin(at x: CGFloat, time: TimeInterval) { self = SidewaysSwipe(); start = x; last = time }
    mutating func move(_ by: CGPoint, time: TimeInterval, most: CGFloat) -> Outcome {
        gone.x += by.x; gone.y += by.y
        if isSideways == nil, abs(gone.x) + abs(gone.y) >= 4 { isSideways = abs(gone.x) > abs(gone.y) * 1.2 }
        guard isSideways == true else { return .notMine }
        let seconds = max(0.004, time - last); last = time
        speed += (-by.x / seconds - speed) * min(1, seconds / 0.04)
        return .follow(Self.held(start - gone.x, most: most))
    }
    mutating func end(time: TimeInterval, most: CGFloat) -> Outcome {
        guard isSideways == true else { return .notMine }
        // Held still before letting go, it is not thrown.
        let thrown = time - last > 0.08 ? 0 : speed, place = start - gone.x
        let to = abs(thrown) > 160 ? (thrown > 0 ? most : 0) : place > most / 2 ? most : 0
        return .settle(to, speed: min(max(thrown, -2600), 2600))
    }
    /// What the trackpad sends on after the fingers have left it.
    var glides: Outcome { isSideways == true ? .taken : .notMine }
    /// Past an end it follows less and less.
    static func held(_ x: CGFloat, most: CGFloat) -> CGFloat {
        func give(_ over: CGFloat) -> CGFloat { let room: CGFloat = 120; return (1 - 1 / (over * 0.55 / room + 1)) * room }
        return x < 0 ? -give(-x) : x > most ? most + give(x - most) : x
    }
}

/// While the inspector is over the wall, a swipe to the side (or the wheel with ⇧) moves the wall under it.
struct WallSideways: NSViewRepresentable {
    let aside: WallAside, scroller: WallScroller
    let still: Bool
    let most: () -> CGFloat
    func makeNSView(context: Context) -> Listener { let view = Listener(); view.take(self); return view }
    func updateNSView(_ view: Listener, context: Context) { view.take(self) }
    static func dismantleNSView(_ view: Listener, coordinator: ()) { view.stop() }
    @MainActor final class Listener: NSView {
        private var owner: WallSideways?, monitor: Any?, swipe = SidewaysSwipe()
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func take(_ owner: WallSideways) {
            self.owner = owner
            if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in MainActor.assumeIsolated { self?.goes(event) ?? false } ? nil : event } }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        /// Whether the wall took it.
        private func goes(_ event: NSEvent) -> Bool {
            guard let owner, let wall = owner.scroller.scrollView, event.window === wall.window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            let most = owner.most(), by = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY), outcome: SidewaysSwipe.Outcome
            guard most > 1 else { return false }
            if event.phase.isEmpty, event.momentumPhase.isEmpty {
                // A wheel: one click takes it to the other end.
                outcome = abs(by.x) > abs(by.y) ? .settle(by.x < 0 ? most : 0, speed: 0) : .notMine
            } else if event.phase.isEmpty { outcome = swipe.glides
            } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) { outcome = swipe.end(time: event.timestamp, most: most)
            } else {
                if event.phase.contains(.began) || event.phase.contains(.mayBegin) { swipe.begin(at: owner.aside.x, time: event.timestamp) }
                outcome = swipe.move(by, time: event.timestamp, most: most)
            }
            switch outcome {
            case .notMine: return false
            case .taken: break
            case .follow(let x): owner.aside.hold(at: x)
            case .settle(let x, let speed): owner.aside.go(to: x, speed: speed, still: owner.still)
            }
            return true
        }
    }
}

/// Takes the wall up or down after the photo the arrow keys go to. `left` says how far there is still to go, asked again with every frame, for a
/// lazy wall learns where a photo is only on the way there; nil when there is nothing to go to.
@MainActor final class WallFollow {
    private var motion = Settling(place: 0), left: (() -> CGFloat?)?
    private weak var scroller: WallScroller?
    private let beat = ScreenBeat()
    func go(_ scroller: WallScroller, still: Bool, left: @escaping () -> CGFloat?) {
        self.scroller = scroller; self.left = left
        scroller.letsGo = { [weak self] in self?.stop() }
        if still { arrive(tries: 0); return }
        if !beat.start({ [weak self] seconds in self?.step(seconds) ?? false }) { arrive(tries: 0) }
    }
    func stop() { beat.stop(); motion = Settling(place: 0); left = nil }
    private func step(_ seconds: Double) -> Bool {
        guard let scroller, let left = left?() else { motion.speed = 0; return false }
        motion.place = 0
        let moves = motion.move(to: left, over: seconds), before = scroller.offset
        scroller.scroll(by: motion.place)
        // At either end of the wall it can go no further.
        if abs(motion.place) > 0.6, abs(scroller.offset - before) < 0.05 { motion.speed = 0; return false }
        return moves
    }
    /// For those who asked for less motion: there at once, or as soon as the photo is built.
    private func arrive(tries: Int) {
        guard let scroller, let left = left?(), abs(left) > 0.5, tries < 40 else { return }
        let before = scroller.offset; scroller.scroll(by: left)
        guard abs(scroller.offset - before) > 0.05 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.arrive(tries: tries + 1) }
    }
}
