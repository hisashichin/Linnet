import AppKit

/// Whether the person is scrolling, read from the app's own scroll events (trackpad, wheel and the glide after a
/// flick). An outing's background processing waits while they scroll: the bird model runs on the graphics processor,
/// and sharing it with the window made scrolling drop frames even while the main thread was idle.
@MainActor enum ScrollActivity {
    private static var last = Date.distantPast
    private static var monitor: Any?

    /// Starts listening; calling it again does nothing.
    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { last = Date() }
            return event
        }
    }

    /// Returns once nothing has scrolled for `quiet` seconds, or at once when nothing is scrolling.
    static func waitUntilStill(quiet: TimeInterval = 1) async {
        while !Task.isCancelled {
            let since = Date().timeIntervalSince(last)
            if since >= quiet { return }
            try? await Task.sleep(for: .milliseconds(Int((quiet - since) * 1000) + 50))
        }
    }
}
