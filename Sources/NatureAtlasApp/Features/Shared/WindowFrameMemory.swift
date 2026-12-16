import AppKit

/// The window's size and place, kept from one launch to the next. SwiftUI keeps them as well, but the native toolbar going
/// in makes it start again from the default size and save that over the last one, so the app keeps its own.
/// What full screen and the setup assistant's small window measure is not kept.
@MainActor final class WindowFrameMemory: NSObject {
    private static let key = "workspace.windowFrame"
    /// The window the last size went to; another one opened beside it stays where SwiftUI puts it.
    private static weak var first: NSWindow?
    private weak var window: NSWindow?
    private var fullScreen = false

    /// `held`: the opening shows the window itself, once it is ready to play.
    init(_ window: NSWindow, held: Bool = false) {
        self.window = window
        super.init()
        // Once SwiftUI has finished placing the window, which is not seen before: it would show a frame at the default size.
        window.alphaValue = 0
        DispatchQueue.main.async { [weak self, weak window] in
            self?.start()
            if !held { window?.alphaValue = 1 }
        }
    }

    private func start() {
        guard let window else { return }
        fullScreen = window.styleMask.contains(.fullScreen)
        if Self.first == nil || Self.first?.isVisible == false {
            Self.first = window
            if keeps(window), let last = UserDefaults.standard.string(forKey: Self.key) { window.setFrame(from: last) }
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(save), name: NSWindow.didMoveNotification, object: window)
        center.addObserver(self, selector: #selector(save), name: NSWindow.didResizeNotification, object: window)
        center.addObserver(self, selector: #selector(enterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(exitFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
        save()
    }
    private func keeps(_ window: NSWindow) -> Bool { !fullScreen && window.styleMask.contains(.resizable) }

    @objc private func save() {
        guard let window, keeps(window) else { return }
        UserDefaults.standard.set(window.frameDescriptor, forKey: Self.key)
    }
    @objc private func enterFullScreen() { fullScreen = true }
    @objc private func exitFullScreen() { fullScreen = false; save() }
}
