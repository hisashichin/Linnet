import AppKit
import LinnetCore
import SwiftUI

extension AppModel {
    /// 显示 › 全屏看照片, the viewer's own button in the menu: with a photo open large and no window over it. On the whole screen it is the way back, whatever goes on.
    var canTogglePhotoFullScreen: Bool { isPhotoImmersive || isViewingPhoto && allowsWorkspaceCommands }
    func togglePhotoFullScreen() { if canTogglePhotoFullScreen { isPhotoImmersive.toggle() } }
}

/// A photo over the whole screen: the photo and black, nothing else. ← and → go on to the
/// others the viewer goes through, a click or Z looks closer as in the viewer, Esc or space goes back to it. The pointer
/// moved, the bird and the day stand at the lower left and the way back at the upper right; two seconds later they and
/// the pointer are gone. A window of its own over the screen rather than the app's window made full screen: it is there
/// at once, and the sidebar, the bar and the page under it stay as they are.
struct PhotoFullScreen: NSViewRepresentable {
    let model: AppModel
    let shown: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let model = model, coordinator = context.coordinator
        // After the update: a window made or closed inside it would lay out views that are being updated.
        if shown != coordinator.wanted {
            coordinator.wanted = shown
            DispatchQueue.main.async { [weak view] in if coordinator.wanted { coordinator.open(model, over: view?.window) } else { coordinator.close() } }
        }
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.wanted = false; coordinator.close() }

    @MainActor final class Coordinator {
        var wanted = false
        private var window: PhotoScreenWindow?
        private weak var parent: NSWindow?
        private var left: NSObjectProtocol?
        private var pointer: Any?
        private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

        func open(_ model: AppModel, over parent: NSWindow?) {
            guard window == nil, let screen = parent?.screen ?? NSScreen.main else { return }
            let looking = PhotoScreenLooking(), window = PhotoScreenWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.backgroundColor = .black; window.hasShadow = false; window.animationBehavior = .none
            // Over the menu bar and the Dock, and over the app's own window where that is full screen.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
            window.appearance = NSAppearance(named: .darkAqua); window.acceptsMouseMovedEvents = true
            // Clear of a camera housing: a bird's head is not to be behind it.
            window.contentView = NSHostingView(rootView: PhotoFullScreenView(looking: looking, top: screen.safeAreaInsets.top) { model.isPhotoImmersive = false }
                .environmentObject(model).atlasInterfaceTypesetting())
            window.key = { [weak model] event in model.map { Self.take(event, model: $0, looking: looking) } ?? false }
            window.setFrame(screen.frame, display: false)
            self.window = window; self.parent = parent
            window.alphaValue = reduceMotion ? 1 : 0
            window.makeKeyAndOrderFront(nil)
            if !reduceMotion { NSAnimationContext.runAnimationGroup { $0.duration = AtlasStyle.Motion.zoom; window.animator().alphaValue = 1 } }
            looking.wake()
            pointer = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak window] event in
                if event.window === window { looking.wake() }
                return event
            }
            // Another app brought forward is not to stay behind a black screen.
            left = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.isPhotoImmersive = false }
            }
        }
        func close() {
            guard let window else { return }
            self.window = nil
            if let pointer { NSEvent.removeMonitor(pointer) }; pointer = nil
            if let left { NotificationCenter.default.removeObserver(left) }; left = nil
            NSCursor.setHiddenUntilMouseMoves(false)
            if NSApp.isActive { parent?.makeKeyAndOrderFront(nil) }
            guard NSApp.isActive, !reduceMotion else { window.orderOut(nil); return }
            window.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ $0.duration = AtlasStyle.Motion.change; window.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { window.orderOut(nil) } })
        }
        /// The viewer's keys, but Esc and space go back to the viewer.
        static func take(_ event: NSEvent, model: AppModel, looking: PhotoScreenLooking) -> Bool {
            switch event.keyCode {
            case 123: model.moveViewer(-1)
            case 124: model.moveViewer(1)
            case 53, 49: if !event.isARepeat { model.isPhotoImmersive = false }
            default:
                guard event.charactersIgnoringModifiers?.lowercased() == "z", !event.isARepeat else { return false }
                looking.zoomRequest += 1
            }
            return true
        }
    }
}

/// Keys go to the photo, not to the page behind it; of the menus' only quitting and hiding are let through.
final class PhotoScreenWindow: NSWindow {
    var key: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { _ = key?(event); return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        return !["q", "h"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "")
    }
}

/// What the window tells the photo in it.
@MainActor final class PhotoScreenLooking: ObservableObject {
    @Published var zoomRequest = 0
    /// The pointer has just moved.
    @Published private(set) var awake = false
    /// The pointer rests on the way back, which is not to go from under it.
    var held = false { didSet { if !held { wake() } } }
    private var sleeping: Task<Void, Never>?
    func wake() {
        if !awake { awake = true }
        sleeping?.cancel()
        sleeping = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(2))) != nil, let self, !self.held else { return }
            self.awake = false; NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

private struct PhotoFullScreenView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var looking: PhotoScreenLooking
    let top: CGFloat
    let leave: () -> Void
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @StateObject private var names = PhotoNameCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let inset: CGFloat = 24

    var body: some View {
        ZStack {
            Color.black
            if let id = model.photoBrowserID {
                ZoomablePhoto(id: id, photo: model.viewerPhoto, scale: $scale, offset: $offset, zoomRequest: looking.zoomRequest, wholeScreen: true).id(id)
                    .padding(.top, top)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let caption {
                Text(caption).font(AtlasStyle.Scale.body.weight(.medium)).monospacedDigit().foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 10).frame(height: 28).atlasPhotoGlass(.rect(cornerRadius: AtlasStyle.Radius.tag))
                    .padding(Self.inset).allowsHitTesting(false).opacity(looking.awake ? 1 : 0)
            }
        }
        .overlay(alignment: .topTrailing) {
            // How close stands here while closer, as in the viewer.
            let shown = looking.awake && scale <= 1
            AtlasPhotoPill(symbol: "arrow.down.right.and.arrow.up.left", action: leave).accessibilityLabel(L("退出全屏"))
                .onHover { looking.held = $0 }
                .padding(Self.inset).padding(.top, top).opacity(shown ? 1 : 0).allowsHitTesting(shown)
        }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion), value: looking.awake)
        .ignoresSafeArea()
        .onChange(of: model.photoBrowserID, initial: true) { _, id in
            scale = 1; offset = .zero
            if let id { names.request(id, model: model) }
        }
        .accessibilityIdentifier("photo.fullScreen")
    }
    /// "黑鸢 · 2026年11月30日".
    private var caption: String? {
        guard let id = model.photoBrowserID, let name = names.names[id] else { return nil }
        return [name, model.viewerDay.map { OutingText.full($0) }].compactMap { $0 }.joined(separator: " · ")
    }
}
