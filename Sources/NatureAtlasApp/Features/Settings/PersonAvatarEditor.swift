import AppKit
import ImageIO
import NatureAtlasCore
import SwiftUI
import UniformTypeIdentifiers

/// A member's avatar. A picture is dropped in or chosen, then set by hand in the frame: dragged to move it, pinched or
/// scrolled to zoom (one slider under it does the same). The circle is what the avatar shows; outside it is dimmed.
struct PersonAvatarEditor: View {
    /// The member whose avatar is set at once; none while they are still being named in the setup assistant, which takes
    /// the picture and its crop instead.
    private let person: Person?
    private let id: UUID
    private let name: String
    private let code: String
    private let picked: ((Data?, PersonAvatarCrop, NSImage?) -> Void)?
    init(person: Person) { self.person = person; id = person.id; name = person.displayName; code = person.avatarInitials; picked = nil }
    init(id: UUID, name: String, code: String, picked: @escaping (Data?, PersonAvatarCrop, NSImage?) -> Void) { person = nil; self.id = id; self.name = name; self.code = code; self.picked = picked }
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var source: Data?
    @State private var image: CGImage?
    @State private var crop = PersonAvatarCrop()
    @State private var useDefault = false
    @State private var saving = false
    @State private var error: String?
    @State private var dragStart: PersonAvatarCrop?
    @State private var zoomStart: Double?
    @State private var dropTargeted = false
    @State private var cursorPushed = false

    static let frameSize = CGSize(width: 392, height: 250)
    static let circle: CGFloat = 190

    var body: some View {
        SettingsSheet(title: name.isEmpty ? L("头像") : L("\(name) 的头像"), subtitle: L("拖入或选择一张图片，在框内调整")) {
            VStack(spacing: 0) {
                cropFrame
                Text(image == nil ? L("将图片拖到框内，或选择一张图片") : L("拖动图片调整位置 · 双指捏合或滚动缩放"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 10)
                if image != nil {
                    HStack(spacing: 12) {
                        AtlasIcon(symbol: "photo", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                        CropZoomSlider(value: Binding(get: { crop.zoom }, set: { setZoom($0) }))
                        AtlasIcon(symbol: "photo", size: 15).foregroundStyle(AtlasStyle.Palette.faint)
                    }
                    .frame(width: 300).padding(.top, 14)
                }
                HStack(spacing: 8) {
                    Button { Task { await chooseImage() } } label: { SettingsIconLabel(title: image == nil ? L("选择图片…") : L("更换图片…"), symbol: "photo") }
                        .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("person.avatar.choose")
                    Button {
                        source = nil; image = nil; crop = PersonAvatarCrop(); useDefault = true; error = nil
                    } label: { SettingsIconLabel(title: L("恢复默认"), symbol: "arrow.counterclockwise") }
                        .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("person.avatar.default")
                }
                .padding(.top, 18)
                if let error { SettingsError(text: error).padding(.top, 12) }
            }
            .frame(maxWidth: .infinity)
            .disabled(saving)
        } footer: {
            SettingsSaveFooter(saving: saving, canSave: useDefault || image != nil, cancel: { dismiss() }, save: save)
        }
        .interactiveDismissDisabled(saving)
        .accessibilityElement(children: .contain).accessibilityIdentifier("person.avatar.editor")
    }

    // MARK: The frame

    private var cropFrame: some View {
        let size = Self.frameSize
        return ZStack {
            Color.black.opacity(0.35)
            if let image {
                let w = CGFloat(image.width), h = CGFloat(image.height)
                let scale = Self.circle * CGFloat(crop.zoom) / min(w, h)
                // Drawn in the frame rather than laid out larger than it, which would widen the stack and slide the mask off
                // the circle, and take the clicks of the slider and buttons around it.
                EnlargedImage(image: image) { box in
                    CGRect(x: box.width / 2 - CGFloat(crop.centerX) * w * scale, y: box.height / 2 - CGFloat(crop.centerY) * h * scale, width: w * scale, height: h * scale)
                }
                // Outside the circle is what the avatar leaves out.
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addEllipse(in: CGRect(x: (size.width - Self.circle) / 2, y: (size.height - Self.circle) / 2, width: Self.circle, height: Self.circle))
                }
                .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true))
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
            } else {
                if let person { PersonAvatarView(person: person, image: useDefault ? nil : model.memberAvatars[person.id].map(Image.init(nsImage:)), size: Self.circle) }
                else { SetupAvatar(id: id, code: code, picture: nil, size: Self.circle) }
            }
            Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5).frame(width: Self.circle, height: Self.circle).allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: AtlasStyle.Radius.card)
                .strokeBorder(AtlasStyle.Palette.blue, lineWidth: dropTargeted ? 2 : 0).allowsHitTesting(false)
        }
        .contentShape(.rect)
        .gesture(image == nil ? nil : drag)
        .simultaneousGesture(image == nil ? nil : magnify)
        .background(CropScrollZoom(active: image != nil) { factor in setZoom(crop.zoom * factor) })
        .onHover { inside in
            if inside, image != nil, !cursorPushed { NSCursor.openHand.push(); cursorPushed = true }
            if !inside, cursorPushed { NSCursor.pop(); cursorPushed = false }
        }
        .onDisappear { if cursorPushed { NSCursor.pop(); cursorPushed = false } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in await load(url) }
            }
            return true
        }
        .accessibilityLabel(L("头像裁切区域"))
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let image else { return }
                let start = dragStart ?? crop; dragStart = start
                let scale = Self.circle * CGFloat(start.zoom) / CGFloat(min(image.width, image.height))
                var next = start
                next.centerX = start.centerX - Double(value.translation.width / (CGFloat(image.width) * scale))
                next.centerY = start.centerY - Double(value.translation.height / (CGFloat(image.height) * scale))
                crop = Self.clamped(next, image: image)
            }
            .onEnded { _ in dragStart = nil }
    }
    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = zoomStart ?? crop.zoom; zoomStart = start
                setZoom(start * Double(value.magnification))
            }
            .onEnded { _ in zoomStart = nil }
    }
    private func setZoom(_ zoom: Double) {
        guard let image else { return }
        var next = crop; next.zoom = min(4, max(1, zoom))
        crop = Self.clamped(next, image: image)
    }

    /// The square the avatar takes stays inside the picture, as the renderer requires.
    static func clamped(_ crop: PersonAvatarCrop, image: CGImage) -> PersonAvatarCrop {
        let w = Double(image.width), h = Double(image.height), half = min(w, h) / crop.zoom / 2
        var next = crop
        next.centerX = min(max(crop.centerX, half / w), 1 - half / w)
        next.centerY = min(max(crop.centerY, half / h), 1 - half / h)
        return next
    }

    // MARK: Loading and saving

    private func chooseImage() async {
        let panel = NSOpenPanel(); panel.title = L("选择头像图片")
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff]; panel.allowsMultipleSelection = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        await load(url)
    }
    private func load(_ url: URL) async {
        do {
            let (data, picture) = try await Task.detached(priority: .userInitiated) { () throws -> (Data, CGImage) in
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= PersonAvatarRenderer.maximumSourceBytes else { throw PersonAvatarError.tooLarge }
                let data = try Data(contentsOf: url)
                // The same oriented, 1536-pixel picture the renderer crops from, so what is shown is what is saved.
                guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1536] as CFDictionary) else { throw PersonAvatarError.invalidImage }
                return (data, image)
            }.value
            source = data; image = picture; crop = PersonAvatarCrop(); useDefault = false; error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        guard !saving else { return }
        saving = true; error = nil
        Task {
            do {
                let data = useDefault ? nil : source
                if let person { try await model.setMemberAvatar(person.id, data: data, crop: crop) }
                else { picked?(data, crop, try data.flatMap { NSImage(data: try PersonAvatarRenderer.render($0, crop: crop)) }) }
                dismiss()
            }
            catch { self.error = error.localizedDescription }
            saving = false
        }
    }
}

/// The zoom slider in the app's own look: a thin track filled in blue to a white knob.
struct CropZoomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 1...4
    /// For a long range: each part of the way closer by as many times, not by as much.
    var byTimes = false
    var body: some View {
        GeometryReader { proxy in
            let fraction = byTimes ? log(value / range.lowerBound) / log(range.upperBound / range.lowerBound) : (value - range.lowerBound) / (range.upperBound - range.lowerBound), x = proxy.size.width * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 4)
                Capsule().fill(AtlasStyle.Palette.blue).frame(width: max(4, x), height: 4)
                Circle().fill(.white).frame(width: 18, height: 18).shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .offset(x: min(max(0, x - 9), proxy.size.width - 18))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let t = min(max(0, drag.location.x / max(1, proxy.size.width)), 1)
                value = byTimes ? range.lowerBound * pow(range.upperBound / range.lowerBound, t) : range.lowerBound + t * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: 20)
        .accessibilityElement().accessibilityLabel(L("缩放"))
        .accessibilityValue(String(format: L("%.1f 倍"), value))
        .accessibilityAdjustableAction { direction in
            value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? 0.25 : -0.25)))
        }
    }
}

/// Scrolling over the frame zooms: a trackpad's fine deltas a little at a time, a mouse wheel's lines by a step each.
struct CropScrollZoom: NSViewRepresentable {
    let active: Bool
    let zoom: (Double) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(), coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view, weak coordinator] event in
            // Only over the picture itself: a list beside it scrolls as ever.
            guard let coordinator, coordinator.active, let view, let window = view.window, event.window === window, view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
            // A flick's momentum would carry the picture to its largest by itself.
            guard event.momentumPhase.isEmpty else { return nil }
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            coordinator.zoom?(exp(Double(delta)))
            return nil
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.active = active; context.coordinator.zoom = zoom }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
    final class Coordinator {
        var monitor: Any?
        var active = false
        var zoom: ((Double) -> Void)?
    }
}
