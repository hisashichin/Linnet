import AppKit
import QuartzCore
import SwiftUI

/// The opening of one launch: which one plays, and what of the page shows meanwhile. Only the first window plays it, once;
/// a window opened later shows its page at once.
///
/// The first time (a library nobody is in yet) the welcome page's parts come in after the icon has taken its place. At every
/// other launch it covers the window until its short run has ended and the home page is ready, however long that takes, then
/// the page comes in once, complete: before, the window went through six different pictures in its first second and a half.
@MainActor final class OpeningModel: ObservableObject {
    enum Phase: Equatable {
        /// The library is being opened; the window is not shown yet.
        case waiting
        case playing(OpeningTimeline.Kind)
        case over
    }
    @Published private(set) var phase: Phase
    /// The first opening: the welcome page's words may come in. The daily one: the page may show.
    @Published private(set) var showsPage: Bool
    /// The drawn icon has come to rest and the page's own picture of it stands beneath.
    @Published private(set) var iconRests: Bool
    /// When the drawing began, in `CACurrentMediaTime`; nil until the window is there to be seen.
    @Published private(set) var began: Double?
    private(set) var reducesMotion: Bool
    private weak var window: NSWindow?
    private var pageReady = false, ran = false
    private var monitor: Any?

    /// `plays` is off where nothing is launched: tests, and models made for a library of their own.
    init(plays: Bool = false, reducesMotion: Bool? = nil) {
        self.reducesMotion = reducesMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        phase = plays ? .waiting : .over
        showsPage = !plays; iconRests = !plays
    }

    /// The whole window is covered: the toolbar's buttons and the page wait beneath.
    var covers: Bool { phase == .waiting || (phase == .playing(.daily) && !showsPage) }
    var kind: OpeningTimeline.Kind? { if case .playing(let kind) = phase { kind } else { nil } }

    /// Kept out of sight until it is known what it opens with, or its size would be seen changing to the assistant's.
    func hold(_ window: NSWindow) -> Bool {
        guard phase == .waiting, self.window == nil else { return false }
        self.window = window; window.alphaValue = 0
        // A library that is slow to open: the daily opening covers for it.
        Task { try? await Task.sleep(for: .milliseconds(450)); if phase == .waiting { decide(.daily) } }
        return true
    }

    func decide(_ kind: OpeningTimeline.Kind) {
        guard phase == .waiting else { return }
        phase = .playing(kind)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            // The window's own buttons and the menus' shortcuts work as ever; anything else only skips.
            let skips = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.window === self.window, let window = event.window else { return false }
                if event.type == .keyDown { if event.modifierFlags.contains(.command) { return false } } else if !window.contentLayoutRect.contains(event.locationInWindow) { return false }
                // Once the welcome page stands there, it is the page that is clicked.
                if self.kind == .first, self.ran { return false }
                self.skip(); return true
            }
            return skips ? nil : event
        }
        Task {
            let drawn = await OpeningPainter.prepare() != nil
            if !drawn { reducesMotion = true }
            // The window has its size by now; a moment for the page beneath to be laid out in it.
            try? await Task.sleep(for: .milliseconds(60))
            begin()
        }
    }
    private func begin() {
        guard let kind, began == nil else { return }
        began = CACurrentMediaTime() + 0.05
        show()
        let timeline = OpeningTimeline.of(kind)
        Task {
            try? await Task.sleep(for: .seconds(0.05 + (reducesMotion ? 0.3 : timeline.content)))
            endRun()
        }
    }
    private func show() { window?.alphaValue = 1 }

    /// A click or a key: straight to how it ends.
    func skip() {
        guard let kind, let began, !ran else { return }
        let timeline = OpeningTimeline.of(kind)
        self.began = min(began, CACurrentMediaTime() - max(timeline.content, timeline.up?.upperBound ?? 0))
        endRun()
    }
    /// The drawing is done: the first time the words come in, else the page if it is ready.
    private func endRun() {
        guard !ran else { return }
        ran = true
        guard kind == .first else { reveal(); return }
        showsPage = true
        Task {
            try? await Task.sleep(for: .milliseconds(950)); iconRests = true
            try? await Task.sleep(for: .milliseconds(60)); end()
        }
    }
    /// The home page has everything it shows first, its cover too.
    func pageIsReady() {
        guard !pageReady else { return }
        pageReady = true; reveal()
    }
    /// The library is read; a page that never says it is ready is shown all the same.
    func libraryIsRead() { Task { try? await Task.sleep(for: .seconds(5)); pageIsReady() } }
    private func reveal() {
        guard phase == .playing(.daily), ran, pageReady, !showsPage else { return }
        showsPage = true
        Task { try? await Task.sleep(for: .milliseconds(450)); end() }
    }
    /// No library could be opened, or one that has a page of its own to say so: nothing to wait for.
    func giveUp() {
        if phase == .waiting { decide(.daily) }
        pageIsReady()
    }
    private func end() {
        phase = .over; showsPage = true; iconRests = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; show(); window = nil
    }
}

/// How a part of the page comes in while it opens: it fades up from a little lower, each a moment after the one before.
private struct OpeningPart: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let delay: Double
    let rise: CGFloat
    let scale: CGFloat
    let duration: Double
    func body(content: Content) -> some View { Watching(opening: model.opening, part: self) { content } }
    private struct Watching<Content: View>: View {
        @ObservedObject var opening: OpeningModel
        let part: OpeningPart
        @ViewBuilder var content: Content
        var body: some View {
            let hidden = opening.kind == .first && !opening.showsPage, moves = hidden && !opening.reducesMotion
            content.scaleEffect(moves ? part.scale : 1).offset(y: moves ? part.rise : 0).opacity(hidden ? 0 : 1)
                .animation(opening.kind == .first ? .easeOut(duration: part.duration).delay(opening.reducesMotion ? 0 : part.delay) : nil, value: hidden)
        }
    }
}

/// Hidden while the opening covers the window, then in with the page: the toolbar's own buttons stand outside the page.
private struct OpeningChrome: ViewModifier {
    @ObservedObject var opening: OpeningModel
    func body(content: Content) -> some View {
        content.opacity(opening.covers ? 0 : 1).animation(opening.kind == .daily ? OpeningCover.fade : nil, value: opening.covers)
    }
}

extension View {
    func openingPart(after delay: Double, rise: CGFloat = 8, scale: CGFloat = 1, lasting duration: Double = 0.45) -> some View {
        modifier(OpeningPart(delay: delay, rise: rise, scale: scale, duration: duration))
    }
    func openingChrome(_ opening: OpeningModel) -> some View { modifier(OpeningChrome(opening: opening)) }
}

/// The daily opening over the window: the app's frame and an empty page, the icon in its middle.
struct OpeningCover: View {
    static let fade = Animation.timingCurve(0.37, 0, 0.63, 1, duration: 0.38)
    @ObservedObject var opening: OpeningModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            if opening.covers {
                AtlasContentSurface {
                    OpeningPicture(opening: opening)
                }
                .padding([.horizontal, .bottom], AtlasShellStyle.panelInset)
                .background(Color(nsColor: AtlasShellStyle.frameColor(scheme)))
                .contentShape(.rect).accessibilityHidden(true).transition(.opacity)
            }
        }
        .animation(opening.kind == .daily ? Self.fade : nil, value: opening.covers)
    }
}

/// The drawing, or with less motion the icon alone, faded in.
struct OpeningPicture: View {
    @ObservedObject var opening: OpeningModel
    /// The middle of the icon's place on the welcome page.
    var rest: CGPoint? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if opening.reducesMotion {
            if opening.kind == .daily {
                Image("AppPlate").resizable().interpolation(.high).frame(width: 168 * OpeningTimeline.daily.scale, height: 168 * OpeningTimeline.daily.scale)
                    .opacity(opening.began == nil ? 0 : 1).animation(.easeOut(duration: 0.25), value: opening.began == nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let kind = opening.kind {
            OpeningSky(kind: kind, began: opening.began, rest: rest, light: scheme == .light).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The welcome page's icon. While the app opens for the first time it is the drawing that comes to rest there.
struct OpeningIcon: View {
    @ObservedObject var opening: OpeningModel
    var body: some View {
        // Its own picture rather than NSApp's icon, which follows the Mac's icon style: a black plate on a white page.
        Image("AppPlate").resizable().interpolation(.high).frame(width: OpeningTimeline.rest, height: OpeningTimeline.rest)
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1).accessibilityHidden(true)
            .opacity(opening.reducesMotion || opening.kind != .first ? 1 : opening.iconRests ? 1 : 0)
    }
}

/// Over the welcome page, the first opening's drawing; it leaves once the page's own icon stands beneath it.
struct OpeningOverWelcome: View {
    @ObservedObject var opening: OpeningModel
    let rest: CGPoint?
    var body: some View {
        ZStack {
            if opening.kind == .first { OpeningPicture(opening: opening, rest: rest).transition(.asymmetric(insertion: .identity, removal: .opacity)) }
        }
        .animation(opening.phase == .over ? .easeInOut(duration: 0.2) : nil, value: opening.kind)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
