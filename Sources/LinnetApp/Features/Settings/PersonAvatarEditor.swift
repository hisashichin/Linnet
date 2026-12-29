import AppKit
import ImageIO
import LinnetCore
import SwiftUI
import UniformTypeIdentifiers

/// A member's avatar: one of the twenty-five feathers, or a picture of their own. A picture is dropped in or chosen, then set by hand in the
/// frame: dragged to move it, pinched or scrolled to zoom (one slider under it does the same). The circle is what the avatar shows; outside
/// it is dimmed.
struct PersonAvatarEditor: View {
    /// The member whose avatar is set at once; none while they are still being named in the setup assistant, which takes the choice instead.
    private let person: Person?
    private let name: String
    private let given: (feather: Int, picture: NSImage?)?
    private let picked: ((AvatarChoice, NSImage?) -> Void)?
    init(person: Person) { self.person = person; name = person.displayName; given = nil; picked = nil }
    init(name: String, feather: Int, picture: NSImage?, picked: @escaping (AvatarChoice, NSImage?) -> Void) { person = nil; self.name = name; given = (feather, picture); self.picked = picked }
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var source: Data?
    @State private var image: CGImage?
    @State private var crop = PersonAvatarCrop()
    /// Clicked here; until then the avatar is as it was.
    @State private var feather: Int?
    @State private var saving = false
    @State private var error: String?
    @State private var dragStart: PersonAvatarCrop?
    @State private var zoomStart: Double?
    @State private var dropTargeted = false
    @State private var cursorPushed = false

    static let frameSize = CGSize(width: 392, height: 250)
    static let circle: CGFloat = 190

    var body: some View {
        SettingsSheet(title: name.isEmpty ? L("头像") : L("\(name) 的头像"), subtitle: L("选一根羽毛，或拖入自己的图片")) {
            VStack(spacing: 0) {
                if image == nil { choices } else { picture }
                if let error { SettingsError(text: error).padding(.top, 12) }
            }
            .frame(maxWidth: .infinity)
            .disabled(saving)
            .contentShape(.rect)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in await load(url) }
                }
                return true
            }
        } footer: {
            SettingsSaveFooter(saving: saving, canSave: image != nil || feather != nil && (feather != current || currentPicture != nil), cancel: { dismiss() }, save: save)
        }
        .interactiveDismissDisabled(saving)
        .accessibilityElement(children: .contain).accessibilityIdentifier("person.avatar.editor")
    }

    // MARK: The feathers

    private var current: Int { given?.feather ?? person.flatMap { model.memberFeathers[$0.id] } ?? 0 }
    private var currentPicture: NSImage? { given.map(\.picture) ?? person.flatMap { model.memberAvatars[$0.id] } }
    /// The one that is on: none while their picture is.
    private var shown: Int? { feather ?? (currentPicture == nil ? current : nil) }

    /// The avatar as it will be, and beside it all there are to choose from, both equally high.
    private var choices: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                Group {
                    if let shown { FeatherAvatar(index: shown, size: 140) } else if let currentPicture { AvatarPicture(image: currentPicture, size: 140) }
                }
                .overlay { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: dropTargeted ? 2 : 0).padding(-4) }
                Spacer(minLength: 0)
                Text(shown.map { ReviewPalette.all[$0].name } ?? L("自己的图片")).font(AtlasStyle.Scale.body).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Button { Task { await chooseImage() } } label: { SettingsIconLabel(title: L("选择图片…"), symbol: "photo") }
                    .buttonStyle(SettingsButtonStyle()).fixedSize().accessibilityIdentifier("person.avatar.choose")
            }
            .frame(width: 140)
            Spacer(minLength: 0)
            VStack(spacing: Self.gap) {
                ForEach(0..<5, id: \.self) { row in HStack(spacing: Self.gap) { ForEach(0..<5, id: \.self) { feather(at: row * 5 + $0) } } }
            }
        }
        .frame(height: Self.dot * 5 + Self.gap * 4).padding(.vertical, 6)
    }
    private static let dot: CGFloat = 34, gap: CGFloat = 10
    private func feather(at index: Int) -> some View {
        let name = ReviewPalette.all[index].name
        return Button { feather = index; error = nil } label: {
            FeatherAvatar(index: index, size: Self.dot).overlay { if shown == index { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2).padding(-4) } }.contentShape(.circle)
        }
        .buttonStyle(.plain).atlasHover(radius: Self.dot / 2).atlasTooltip(name)
        .accessibilityLabel(name).accessibilityAddTraits(shown == index ? .isSelected : []).accessibilityIdentifier("person.avatar.feather." + ReviewPalette.all[index].bird)
    }

    /// A picture of their own, being set in the frame.
    private var picture: some View {
        VStack(spacing: 0) {
            cropFrame
            Text(L("拖动图片调整位置 · 双指捏合或滚动缩放")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 10)
            HStack(spacing: 12) {
                AtlasIcon(symbol: "photo", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                CropZoomSlider(value: Binding(get: { crop.zoom }, set: { setZoom($0) }))
                AtlasIcon(symbol: "photo", size: 15).foregroundStyle(AtlasStyle.Palette.faint)
            }
            .frame(width: 300).padding(.top, 14)
            HStack(spacing: 8) {
                Button { source = nil; image = nil; crop = PersonAvatarCrop(); error = nil } label: { SettingsIconLabel(title: L("选羽毛"), symbol: "arrow.uturn.backward") }
                    .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("person.avatar.feathers")
                Button { Task { await chooseImage() } } label: { SettingsIconLabel(title: L("更换图片…"), symbol: "photo") }
                    .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("person.avatar.change")
            }
            .padding(.top, 18)
        }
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
            source = data; image = picture; crop = PersonAvatarCrop(); feather = nil; error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        guard !saving, let choice = image != nil ? source.map({ AvatarChoice.picture($0, crop) }) : feather.map(AvatarChoice.feather) else { return }
        saving = true; error = nil
        Task {
            do {
                if let person { try await model.setMemberAvatar(person.id, to: choice) }
                else if case .picture(let data, let crop) = choice { picked?(choice, NSImage(data: try PersonAvatarRenderer.render(data, crop: crop))) }
                else { picked?(choice, nil) }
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
