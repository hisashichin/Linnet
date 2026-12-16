import AppKit
import SwiftUI

/// Keeps one full-screen controller attached while a photo is shown immersively.
struct NativeFullScreenPresentation: NSViewRepresentable {
    var enabled: Bool
    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) { view.request(enabled) }
    static func dismantleNSView(_ view: View, coordinator: ()) { view.stop() }
    final class View: NSView {
        private var wanted = false
        private var ownsFullScreen = false
        private var sheetObserver: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver); self.sheetObserver = nil }
            if let window {
                sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.apply() }
                }
            }
            apply()
        }
        func stop() {
            request(false)
            if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver); self.sheetObserver = nil }
        }
        func request(_ enabled: Bool) { guard wanted != enabled else { return }; wanted = enabled; apply() }
        private func apply() {
            guard let window else { return }
            if wanted && !window.styleMask.contains(.fullScreen) && !ownsFullScreen {
                // A photo preview sheet must finish dismissing before AppKit accepts full screen.
                guard window.attachedSheet == nil else { return }
                ownsFullScreen = true
                DispatchQueue.main.async { [weak window] in window?.toggleFullScreen(nil) }
            } else if !wanted && ownsFullScreen {
                ownsFullScreen = false
                if window.styleMask.contains(.fullScreen) { DispatchQueue.main.async { [weak window] in window?.toggleFullScreen(nil) } }
            }
        }
    }
}
