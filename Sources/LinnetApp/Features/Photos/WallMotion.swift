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

/// Takes the wall up or down after the photo the arrow keys go to. `left` says how far there is still to go, asked again with every frame;
/// nil when there is nothing to go to.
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
