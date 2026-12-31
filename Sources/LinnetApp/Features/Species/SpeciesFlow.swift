import AppKit
import SwiftUI

/// Which day stands in the middle, for what need not know of the way there.
@MainActor final class SpeciesPlace: ObservableObject { @Published fileprivate(set) var index = 0 }
/// The days whose words are set, for those of them that come to the middle only to fade in.
@MainActor final class SpeciesTold: ObservableObject { @Published fileprivate(set) var days: [Int] = [] }

/// Leafing through the days of a species: a place between them that follows where it is sent, and comes to rest on one of them. Only what is
/// drawn anew on the way (the covers, the ground, the strokes) watches this.
@MainActor final class SpeciesFlow: ObservableObject {
    @Published private(set) var position = 0.0
    let place = SpeciesPlace()
    /// The day it last came to rest on. What takes long is made ready around it, never on the way: as one day gave way to the next that frame took three,
    /// and it was the one looked at.
    let settled = SpeciesPlace()
    /// Those beside the day it rests on, and the one it was sent to, however far: known as it sets off, when a frame more is not seen.
    let told = SpeciesTold()
    private(set) var goal: Int?
    private(set) var aim = 0.0
    private(set) var count = 0
    /// For those who asked for less motion: from one day straight to the next.
    var still = false
    private var held = false
    private var pushed: Date?
    /// Where the fingers have brought it, before the days hold on to it (`felt`); nil while there are none.
    private var finger: Double?
    private var moves: [(time: TimeInterval, days: Double)] = []
    /// After a flick it goes on for a while.
    private var coasting = false
    /// Sent to a day by a click or a key: how hard it is drawn there. Off gently and home gently, however it was moving; nil while it goes by other means.
    private var pull: Double?
    /// In days a second.
    private var speed = 0.0
    private let beat = ScreenBeat()
    /// How long until two thirds of the way are made: by itself, under the hand, and after a flick; how far a flick goes on, in seconds of its speed;
    /// and how long after the last push it settles.
    nonisolated static let follow = 0.1, hand = 0.045, coast = 0.2, carry = 0.12, rest = 0.11

    var last: Int { max(0, count - 1) }
    var near: Int { place.index }
    var isAtRest: Bool { !held && pushed == nil && abs(aim - position) < 0.02 }
    private func inside(_ value: Double) -> Double { min(Double(last), max(0, value)) }

    /// At once, without the way there.
    func stand(at index: Int, of count: Int) {
        beat.stop(); self.count = count; held = false; pushed = nil; finger = nil; coasting = false; pull = nil; speed = 0
        aim = inside(Double(index)); show(aim); settle()
    }
    func go(to index: Int) { pushed = nil; coasting = false; aim = inside(Double(index)); pull = Self.pull(over: abs(aim - position)); setOff(); run() }
    private func setOff() { let to = Int(aim); goal = to; tell(to) }
    private func tell(_ index: Int) {
        guard !told.days.contains(index), index >= 0, index < count else { return }
        told.days = (told.days.filter { abs($0 - near) <= Self.ahead } + [index]).sorted()
    }
    private func settle() {
        if near != settled.index { settled.index = near }
        goal = nil
        let near = near, keeps = told.days.filter { abs($0 - near) <= Self.ahead }, beside = [near, near - 1, near + 1].filter { $0 >= 0 && $0 < count && !keeps.contains($0) }
        if keeps != told.days || !beside.isEmpty { told.days = (keeps + beside).sorted() }
        // The next ones one at a time, while nothing moves: a hard flick finds them there.
        preparing?.cancel()
        preparing = Task { [weak self] in
            for away in 2...Self.ahead { for index in [near - away, near + away] {
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, !Task.isCancelled, self.isAtRest, self.near == near, self.count > 0 else { return }
                self.tell(index)
            } }
        }
    }
    private var preparing: Task<Void, Never>?
    nonisolated private static let ahead = 3
    /// With a key held down it is always some days behind: then it hurries after.
    func step(_ by: Int) { go(to: Int(aim.rounded()) + by); if abs(aim - position) > 1.6 { pull = nil } }
    /// The scrolling of a mouse that knows no fingers, in days; it comes to rest a moment after the wheel does.
    func push(_ days: Double) { coasting = false; pull = nil; aim = inside(aim + days); pushed = Date(); run() }
    func hold(at value: Double) { held = true; pushed = nil; pull = nil; aim = inside(value); run() }
    func release() { held = false; go(to: Int(aim.rounded())) }
    func stop() { beat.stop(); preparing?.cancel() }

    // MARK: Fingers on a trackpad

    func touch(_ touch: LeafingScroll.Touch) {
        switch touch {
        case .began: held = true; pushed = nil; coasting = false; pull = nil; moves = []; finger = Self.unfelt(position, last: last)
        case .moved(let days, let time):
            guard let from = finger else { return }
            let to = min(Double(last) + 2, max(-2, from + days))
            finger = to; moves.append((time, days)); moves.removeAll { time - $0.time > 0.09 }
            aim = Self.felt(to, last: last); run()
        case .ended(let time):
            guard let from = finger else { return }
            let recent = moves.filter { time - $0.time < 0.09 }, speed = recent.reduce(0) { $0 + $1.days } / 0.09
            finger = nil; held = false; coasting = true
            aim = inside(Double(Self.landing(from: from, speed: speed))); setOff(); run()
        }
    }
    /// Each day holds on a little: slow near one, quicker between two, as when leafing through records in a box. Past the first and the last it gives way only so far.
    nonisolated static func felt(_ finger: Double, last: Int) -> Double {
        let end = Double(last)
        if finger < 0 { return -0.16 * (1 - exp(finger / 0.4)) }
        if finger > end { return end + 0.16 * (1 - exp((end - finger) / 0.4)) }
        return finger - grip * sin(2 * .pi * finger) / (2 * .pi)
    }
    nonisolated private static let grip = 0.6
    /// The way back: where the fingers would be for it to stand at `position`.
    nonisolated static func unfelt(_ position: Double, last: Int) -> Double {
        var low = min(0, position), high = max(Double(last), position)
        for _ in 0..<40 { let middle = (low + high) / 2; if felt(middle, last: last) < position { low = middle } else { high = middle } }
        return (low + high) / 2
    }
    /// The day it comes to rest on when the fingers leave at so many days a second: a little further, and a flick is always at least one.
    nonisolated static func landing(from finger: Double, speed: Double) -> Int {
        let free = Int((finger + speed * carry).rounded())
        guard abs(speed) > 1.2 else { return free }
        return speed > 0 ? max(free, Int(finger.rounded(.down)) + 1) : min(free, Int(finger.rounded(.up)) - 1)
    }

    nonisolated static func next(_ position: Double, aim: Double, seconds: Double, over time: Double = follow) -> Double {
        let value = position + (aim - position) * (1 - exp(-seconds / time))
        return abs(aim - value) < 0.0008 ? aim : value
    }
    /// One day in some 0.6 seconds, further ones in up to one. At the pace of the fingers' own following, all of it had passed in six frames and was a flash.
    nonisolated static func pull(over days: Double) -> Double { 9.5 / pow(min(4, max(1, days)), 0.35) }
    /// On from where it is and as fast as it is, drawn to `aim` as closely as can be without going past it.
    nonisolated static func drawn(_ position: Double, speed: Double, to aim: Double, pull: Double, seconds: Double) -> (position: Double, speed: Double) {
        let off = position - aim, push = speed + pull * off, fades = exp(-pull * seconds), now = (off + push * seconds) * fades
        if abs(now) < 0.0008, abs(speed) < 0.05 { return (aim, 0) }
        return (aim + now, (push - pull * (off + push * seconds)) * fades)
    }
    private func show(_ value: Double) {
        if value != position { position = value }
        let near = min(last, max(0, Int(value.rounded())))
        if near != place.index { place.index = near }
        if value == aim, !held, pushed == nil { settle() }
        else if goal == nil || held {
            // Under the hand it is not known where it will end: a day passed slowly has its words, and one it stays on all the rest.
            if abs(speed) < 0.5, abs(near - settled.index) > 1 { settle() } else if abs(speed) < 6 { tell(near) }
        }
    }
    private func run() {
        guard !still else { if !held { aim = aim.rounded(); pushed = nil }; show(aim.rounded()); return }
        let started = beat.start { [weak self] seconds in
            guard let self else { return false }
            if let pushed = self.pushed, Date().timeIntervalSince(pushed) > Self.rest { self.aim = self.inside(self.aim.rounded()); self.pushed = nil }
            let before = self.position
            if let pull = self.pull, !self.held {
                let now = Self.drawn(before, speed: self.speed, to: self.aim, pull: pull, seconds: seconds); self.speed = now.speed; self.show(now.position)
            } else {
                self.show(Self.next(before, aim: self.aim, seconds: seconds, over: self.held ? Self.hand : self.coasting ? Self.coast : Self.follow))
                self.speed = seconds > 0 ? (self.position - before) / seconds : 0
            }
            return self.position != self.aim || self.pushed != nil || self.held
        }
        if !started { aim = aim.rounded(); pushed = nil; show(aim) }
    }
}

/// Takes the wheel and the trackpad over a page that is leafed through, not scrolled.
struct LeafingScroll: NSViewRepresentable {
    let active: Bool
    /// In days: fingers on a trackpad from when they come down to when they leave, a notch of a wheel, and a wheel without notches.
    enum Touch { case began, moved(Double, at: TimeInterval), ended(at: TimeInterval) }
    let touch: (Touch) -> Void
    let push: (Double) -> Void
    let notch: (Int) -> Void
    /// So far do the fingers go for a day.
    static let day: CGFloat = 120
    final class Catcher: NSView {
        var touch: (Touch) -> Void = { _ in }, push: (Double) -> Void = { _ in }, notch: (Int) -> Void = { _ in }
        /// Something opened over the page while the fingers were down: they are not heard any more.
        var active = true { didSet { if !active, touching { touching = false; let touch = touch, now = ProcessInfo.processInfo.systemUptime; DispatchQueue.main.async { touch(.ended(at: now)) } } } }
        private var monitor: Any?
        private var touching = false
        /// The way the fingers first went counts until they leave.
        private var across: Bool?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.active, event.window === self.window, self.window?.attachedSheet == nil, self.touching || self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                self.take(event)
                return nil
            }
        }
        func take(_ event: NSEvent) {
            if event.phase == .began { touching = true; across = nil; touch(.began) }
            // What the system lets it run on is not used: where a flick leads was settled as the fingers left.
            guard event.momentumPhase.isEmpty else { return }
            if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                let across = touching ? self.across ?? (abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)) : abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                if touching { self.across = across }
                let way = across ? -event.scrollingDeltaX : event.scrollingDeltaY
                if touching { touch(.moved(way / LeafingScroll.day, at: event.timestamp)) } else if way != 0 { if event.hasPreciseScrollingDeltas { push(way / LeafingScroll.day) } else { notch(way > 0 ? 1 : -1) } }
            }
            if touching, event.phase == .ended || event.phase == .cancelled { touching = false; touch(.ended(at: event.timestamp)) }
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.touch = touch; view.push = push; view.notch = notch; view.active = active }
}
