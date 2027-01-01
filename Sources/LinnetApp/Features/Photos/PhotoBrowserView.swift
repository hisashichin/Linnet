import AppKit
import LinnetCore
import SwiftUI

/// The photo viewer, over the page in the content panel: the photo on a dark stage, in the same frame as the identification
/// desk's whether fitted or closer; arrows at its sides while the pointer is there; the day's other photos along the foot. The toolbar holds the way back, the day and
/// where in it; the inspector beside it is the wall's own. Stars and picks are not here: they belong to Lightroom and the
/// outing's selection desk.
struct PhotoViewer: View {
    @EnvironmentObject private var model: AppModel
    /// 1 is the photo fitted to the stage; larger is closer. Where the photo's centre has moved to, when closer.
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var zoomRequest = 0
    @State private var stageHovered = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Room around the photo's frame, and between it and the strip.
    static let inset: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            if let id = model.photoBrowserID {
                ZoomablePhoto(id: id, photo: model.viewerPhoto, scale: $scale, offset: $offset, zoomRequest: zoomRequest, enlarges: stageHovered)
                    .id(id)
                    .overlay(alignment: .leading) { arrow(-1) }
                    .overlay(alignment: .trailing) { arrow(1) }
                    // An AppKit tracking area: SwiftUI's hover on the stage reported the pointer gone as soon as it reached
                    // an arrow, and the arrow vanished under it.
                    .atlasTrackingHover { stageHovered = $0 }
                    .padding(Self.inset)
                PhotoViewerStrip()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AtlasStyle.Palette.viewer)
        .environment(\.colorScheme, .dark)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress { press in
            // Z looks closer and back, as in Lightroom.
            if press.characters.lowercased() == "z", press.modifiers.isEmpty { zoomRequest += 1; return .handled }
            switch press.key {
            case .leftArrow: model.moveViewer(-1); return .handled
            case .rightArrow: model.moveViewer(1); return .handled
            case .space, .escape: model.closePhotoViewer(); return .handled
            default: return .ignored
            }
        }
        .onAppear { focused = true }
        .onChange(of: model.photoBrowserID) { _, _ in scale = 1; offset = .zero; focused = true }
        // Back from the whole screen the keys are the viewer's again.
        .onChange(of: model.isPhotoImmersive) { _, whole in if !whole { focused = true } }
        .accessibilityIdentifier("photo.browser")
    }

    /// A round arrow at the side of the photo, shown while the pointer is on the stage and there is a photo that way.
    @ViewBuilder private func arrow(_ step: Int) -> some View {
        let possible = model.viewerCanMove(step) && scale <= 1
        ViewerArrow(symbol: step < 0 ? "chevron.left" : "chevron.right", label: step < 0 ? L("上一张") : L("下一张")) { model.moveViewer(step) }
            .padding(.horizontal, 16)
            .opacity(stageHovered && possible ? 1 : 0)
            // Clickable even before it shows, so a quick click at the side is never lost.
            .allowsHitTesting(possible)
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: stageHovered)
    }
}

/// The photo on the stage, looked at as in Lightroom's loupe: fitted, a click goes to 100 % (one pixel of the photo to one
/// of the screen) with the point clicked kept under the pointer, and a click goes back; closer, it is dragged about. A
/// pinch zooms around the fingers. Over the photo the pointer is a magnifier when fitted and a hand when closer. Close up
/// it shows the stored photo itself rather than the 2400-pixel preview.
struct ZoomablePhoto: View {
    @EnvironmentObject private var model: AppModel
    let id: UUID
    let photo: Photo?
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    let zoomRequest: Int
    /// Over the whole screen (`PhotoFullScreen`): to its edges, and as sharp as the screen is where that is more than the preview.
    var wholeScreen = false
    /// Shows the way to the whole screen in the photo's upper right corner, where every photo has its button.
    var enlarges = false
    @State private var full: NSImage?
    @State private var sharp: NSImage?
    private var radius: CGFloat { wholeScreen ? 0 : AtlasStyle.Radius.photo }
    @State private var dragBase: CGSize?
    @State private var pinchBase: (scale: CGFloat, offset: CGSize)?
    @State private var pointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var aspect: CGFloat {
        guard let w = photo?.fields.pixelWidth, let h = photo?.fields.pixelHeight, w > 0, h > 0 else { return 1.5 }
        return CGFloat(w) / CGFloat(h)
    }
    private func fitted(_ box: CGSize) -> CGSize {
        let room = CGSize(width: max(1, box.width), height: max(1, box.height))
        return room.width / room.height > aspect ? CGSize(width: room.height * aspect, height: room.height) : CGSize(width: room.width, height: room.width / aspect)
    }
    private func center(_ box: CGSize) -> CGPoint { CGPoint(x: box.width / 2, y: box.height / 2) }
    /// The scale at which one pixel of the photo is one pixel of the screen.
    private func actualSize(_ fit: CGSize) -> CGFloat {
        guard let w = photo?.fields.pixelWidth, w > 0 else { return 2.5 }
        return CGFloat(w) / (fit.width * (NSScreen.main?.backingScaleFactor ?? 2))
    }
    private func closeUp(_ fit: CGSize) -> CGFloat { let one = actualSize(fit); return one > 1.1 ? one : 2 }
    /// Keeps a photo larger than the stage covering it, and one smaller centred.
    private func clamp(_ proposed: CGSize, scale s: CGFloat, box: CGSize) -> CGSize {
        let fit = fitted(box), c = center(box), size = CGSize(width: fit.width * s, height: fit.height * s)
        func axis(_ value: CGFloat, _ length: CGFloat, _ bound: CGFloat, _ mid: CGFloat) -> CGFloat {
            guard length > bound else { return 0 }
            return min(max(value, bound - length / 2 - mid), length / 2 - mid)
        }
        return CGSize(width: axis(proposed.width, size.width, box.width, c.x), height: axis(proposed.height, size.height, box.height, c.y))
    }
    /// The offset that keeps the photo's point under `point` where it was, going from one scale to another.
    private func offset(keeping point: CGPoint, from s1: CGFloat, base: CGSize, to s2: CGFloat, box: CGSize) -> CGSize {
        let c = center(box)
        let q = CGSize(width: point.x - c.x - base.width, height: point.y - c.y - base.height)
        return clamp(CGSize(width: point.x - c.x - q.width * s2 / s1, height: point.y - c.y - q.height * s2 / s1), scale: s2, box: box)
    }
    private func photoFrame(_ box: CGSize) -> CGRect {
        let fit = fitted(box), c = center(box)
        let size = CGSize(width: fit.width * scale, height: fit.height * scale)
        return CGRect(x: c.x + offset.width - size.width / 2, y: c.y + offset.height - size.height / 2, width: size.width, height: size.height)
    }
    private func toggle(at point: CGPoint, box: CGSize) {
        let animation = AtlasStyle.Motion.curve(0.2, reduceMotion: reduceMotion)
        if scale > 1 { withAnimation(animation) { scale = 1; offset = .zero }; return }
        let target = closeUp(fitted(box))
        withAnimation(animation) { offset = self.offset(keeping: point, from: 1, base: .zero, to: target, box: box); scale = target }
    }

    var body: some View {
        GeometryReader { geometry in
            let box = geometry.size, fit = fitted(box), c = center(box)
            ZStack(alignment: .topLeading) {
                Group {
                    if scale > 1, let full { Image(nsImage: full).resizable().interpolation(.high) }
                    else if let sharp { Image(nsImage: sharp).resizable().interpolation(.high) }
                    else {
                        StoredPhotoImage(photoID: id, large: true,
                                         targetPixelSize: Int(max(fit.width, fit.height) * (NSScreen.main?.backingScaleFactor ?? 2)), before: StoredPhotoImage.kept(id, side: 640, model: model))
                    }
                }
                .frame(width: fit.width * scale, height: fit.height * scale)
                .clipShape(.rect(cornerRadius: radius))
                // The pointer belongs to the photo itself, held by the system for as long as it rests there: a
                // magnifier when fitted, a hand when closer (closed while dragging). Set by hand on each move, it fell back
                // to the arrow whenever the pointer stopped.
                .modifier(ViewerPointer(kind: scale > 1 ? (dragBase != nil ? .grabbing : .grab) : .zoom))
                .position(x: c.x + offset.width, y: c.y + offset.height)
                if !wholeScreen {
                    let corner = photoFrame(box), shown = enlarges && scale <= 1
                    AtlasPhotoPill(symbol: "arrow.up.left.and.arrow.down.right") { model.isPhotoImmersive = true }
                        .atlasTooltip(L("全屏")).accessibilityLabel(L("全屏")).accessibilityIdentifier("photo.fullScreen.open")
                        .position(x: corner.maxX - 24, y: corner.minY + 24).opacity(shown ? 1 : 0).allowsHitTesting(scale <= 1)
                        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: shown)
                }
                if scale > 1 {
                    // How close, as Lightroom shows it.
                    Text("\(Int((scale / actualSize(fit) * 100).rounded()))%").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 9).frame(height: 24).atlasPhotoGlass(.capsule)
                        .padding(wholeScreen ? 24 : 12).frame(maxWidth: .infinity, alignment: .trailing).allowsHitTesting(false)
                }
            }
            .frame(width: box.width, height: box.height).clipShape(.rect(cornerRadius: radius))
            .modifier(LandsInViewer(photo: photoFrame(box)))
            .contentShape(.rect)
            .onTapGesture(coordinateSpace: .local) { point in
                if scale > 1 || photoFrame(box).contains(point) { toggle(at: point, box: box) }
            }
            .gesture(DragGesture(minimumDistance: 4).onChanged { value in
                guard scale > 1 else { return }
                let base = dragBase ?? offset; dragBase = base
                offset = clamp(CGSize(width: base.width + value.translation.width, height: base.height + value.translation.height), scale: scale, box: box)
            }.onEnded { _ in dragBase = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let base = pinchBase ?? (scale, offset); pinchBase = base
                let anchor = CGPoint(x: value.startAnchor.x * box.width, y: value.startAnchor.y * box.height)
                let target = min(max(base.scale * value.magnification, 1), max(closeUp(fit) * 2, 2))
                offset = self.offset(keeping: anchor, from: base.scale, base: base.offset, to: target, box: box); scale = target
            }.onEnded { _ in
                pinchBase = nil
                if scale < 1.03 { withAnimation(AtlasStyle.Motion.curve(0.15, reduceMotion: reduceMotion)) { scale = 1; offset = .zero } }
            })
            // Where the pointer is, for Z to look closer there.
            .onContinuousHover { phase in
                if case .active(let point) = phase { pointer = point } else { pointer = nil }
            }
            .onChange(of: zoomRequest) { _, _ in
                let point = pointer.flatMap { photoFrame(box).contains($0) ? $0 : nil } ?? c
                toggle(at: point, box: box)
            }
            .task {
                let pixels = Int(max(fit.width, fit.height) * (NSScreen.main?.backingScaleFactor ?? 2))
                guard wholeScreen, pixels > PhotoThumbnailResolution.tiers.last! else { return }
                // Photos gone past with the arrow keys are not read whole.
                guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
                let read = await Self.stored(id, model: model, side: pixels)
                if !Task.isCancelled { sharp = read }
            }
        }
        .task(id: scale > 1) {
            guard scale > 1, full == nil else { return }
            full = await Self.stored(id, model: model)
        }
    }

    /// The library's stored photo, decoded (upright) at its own size up to 8192 pixels on its long side.
    static func stored(_ id: UUID, model: AppModel, side: Int = 8192) async -> NSImage? {
        guard let url = try? await model.workspace.library().originalPhotoURL(id: id) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }
}

/// The viewer's pointers over the photo, kept by the system while the pointer rests there.
private struct ViewerPointer: ViewModifier {
    enum Kind { case zoom, grab, grabbing }
    let kind: Kind
    func body(content: Content) -> some View {
        content.pointerStyle(kind == .zoom ? .zoomIn : kind == .grab ? .grabIdle : .grabActive)
    }
}

private struct ViewerArrow: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            AtlasIcon(symbol: symbol, size: 18).foregroundStyle(.white.opacity(hovered ? 1 : 0.85))
                .frame(width: 44, height: 44).atlasPhotoGlass(.circle, hovered: hovered).contentShape(.circle)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).onHover { hovered = $0 }
        .accessibilityLabel(label)
    }
}

/// The day's photos along the foot of the viewer, the one shown ringed in blue; a click shows another. Hidden when the day
/// has only the one.
private struct PhotoViewerStrip: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovered = false
    @State private var wheel: Any?
    /// The species of the day's photos, read only for VoiceOver.
    @StateObject private var names = PhotoNameCache()
    static let side: CGFloat = 52, gap: CGFloat = 4, inset = PhotoViewer.inset
    var body: some View {
        let photos = model.viewerDayPhotos
        if photos.count > 1 {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    // The system's own scroll bar, shown while it scrolls, under the squares rather than over them.
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: Self.gap) {
                            ForEach(photos) { photo in
                                StripSquare(names: names, photo: photo, current: photo.id == model.photoBrowserID) { model.photoBrowserID = photo.id; model.readViewerOn() }.id(photo.id)
                            }
                        }
                        .padding(.horizontal, Self.inset).padding(.bottom, 12)
                        .frame(minWidth: geometry.size.width)
                    }
                    .onAppear { proxy.scrollTo(model.photoBrowserID, anchor: .center) }
                    .onChange(of: model.photoBrowserID) { _, id in proxy.scrollTo(id, anchor: .center) }
                }
            }
            .frame(height: Self.side + 12).padding(.bottom, 8)
            .onHover { hovered = $0 }
            // A mouse wheel turns up and down; over the strip it scrolls along it (a trackpad already goes sideways).
            .onAppear {
                wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                    guard hovered, event.phase.isEmpty, event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                          let copy = event.cgEvent?.copy() else { return event }
                    copy.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: copy.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
                    copy.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
                    copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: copy.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
                    copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
                    copy.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: copy.getIntegerValueField(.scrollWheelEventDeltaAxis1))
                    copy.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
                    return NSEvent(cgEvent: copy) ?? event
                }
            }
            .onDisappear { if let wheel { NSEvent.removeMonitor(wheel) }; wheel = nil }
        }
    }
}

private struct StripSquare: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ObservedObject var names: PhotoNameCache
    let photo: Photo
    let current: Bool
    let show: () -> Void
    var body: some View {
        Button(action: show) {
            StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 140)
                .frame(width: PhotoViewerStrip.side, height: PhotoViewerStrip.side).clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
                .overlay { if current { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 3) } }
                .atlasPhotoHover(radius: AtlasStyle.Radius.photo)
                .contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .choose))
        .onChange(of: voiceOver, initial: true) { _, on in if on { names.request(photo.id, model: model) } }
        .accessibilityLabel(PhotoSpokenName.text(photo, name: names.names[photo.id])).accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// The viewer's place in the toolbar: only the way back, named for where it goes. When and where the photo was taken is in
/// the inspector, and which of the day's photos it is shows in the strip, so neither is repeated here.
struct PhotoViewerTitle: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        // Opened on a page behind 添加, it closes onto that page.
        let behind = model.selection == .inbox ? model.organizeSection.flatMap { $0.isPage ? $0.backTitle : nil } : nil
        let title = model.photoBrowserContext?.backTitle ?? behind ?? (model.selection ?? .photos).page.title
        AtlasBackButton(title: title, shortens: true) { model.closePhotoViewer() }
            .keyboardShortcut("[", modifiers: .command).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(L("返回\(title)")).accessibilityIdentifier("browser.back")
    }
}

extension Photo {
    /// The day it was taken, "2026-11-19".
    var capturedDay: String? { (fields.correctedCaptureLocal ?? fields.captureLocal).map { String($0.prefix(10)) } }
}

extension AppModel {
    /// The photo the viewer shows, from what its opener handed over or the wall.
    var viewerPhoto: Photo? {
        guard let id = photoBrowserID else { return nil }
        return photoBrowserContext?.photos[id] ?? activePhotos.first { $0.id == id }
    }
    var viewerDay: String? { viewerPhoto?.capturedDay }
    /// The photos of the shown one's day, in the order they were opened in.
    var viewerDayPhotos: [Photo] {
        guard let context = photoBrowserContext, let day = viewerDay else { return viewerPhoto.map { [$0] } ?? [] }
        return context.photoIDs.compactMap { id in context.photos[id].flatMap { ($0.fields.correctedCaptureLocal ?? $0.fields.captureLocal)?.hasPrefix(day) == true ? $0 : nil } }
    }
    func viewerCanMove(_ offset: Int) -> Bool {
        guard let context = photoBrowserContext, let id = photoBrowserID, let index = context.photoIDs.firstIndex(of: id) else { return false }
        return context.photoIDs.indices.contains(index + offset)
    }
    /// The arrows go on across days; the strip follows, and so does what is read of the wall.
    func moveViewer(_ offset: Int) {
        guard let context = photoBrowserContext, let id = photoBrowserID, let index = context.photoIDs.firstIndex(of: id) else { return }
        if context.photoIDs.indices.contains(index + offset) { photoBrowserID = context.photoIDs[index + offset] }
        readViewerOn()
    }
}

/// 更改物种, 添加物种 and 指定物种 of the photo page: what 整理's inspector offers, in a panel — the model's suggestions for a single
/// photo, a search over every species, and the checklist of the day. One click names the photos and closes; ⌘Z takes it back.
/// `keepsOthers` is 添加物种: the photo has more than one bird in it.
struct PhotoAssociationPicker: View {
    var title = L("指定物种")
    /// The photo looked at large; nil for the photos chosen on the wall. The two part as soon as ← → moves on, and a viewer
    /// opened from another page has nothing to do with the wall: taking the wall's named a photo nobody was looking at.
    var viewed: Photo? = nil
    var keepsOthers = false
    var onClose: (() -> Void)? = nil
    var inheritedUndoManager: UndoManager? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var targets = Set<UUID>()
    @State private var search = ""
    @State private var taxa: [Taxon] = []
    @State private var day: [OrganizeDaySpecies] = []
    @State private var hasOuting = false
    @State private var reading: OrganizeReading = .reading
    @State private var current: Set<UUID> = []
    @State private var working = false
    @State private var error: String?
    /// eBird's table is being fetched before the first species can be named.
    @State private var fetching = false
    @FocusState private var searching: Bool
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic.rawValue
    /// eBird's species and their names, read as the picker opens: 出行 and 整理, which use them too, may not have been opened yet.
    @State private var labels: [BirdSpeciesLabel] = []
    @State private var common: [String: String] = [:]
    private var names: OutingNames { OutingNames(preference: SpeciesNamePreference(rawValue: namePreference) ?? .automatic, common: common) }
    private static let listHeight: CGFloat = 236

    /// A species to choose: one the library has, or any other of eBird's, which joins the library when it is chosen.
    enum Choice: Identifiable, Equatable {
        case taxon(Taxon), label(BirdSpeciesLabel)
        var id: String { switch self { case .taxon(let taxon): taxon.id.uuidString; case .label(let label): label.ebirdCode } }
        var scientificName: String { switch self { case .taxon(let taxon): taxon.fields.scientificName; case .label(let label): label.scientificName } }
    }
    /// The species any of whose names the search finds, the library's own where it has them, then the rest of eBird's list —
    /// a bird seen on no checklist yet is found here as in 整理 and at the desk.
    static func choices(_ taxa: [Taxon], labels: [BirdSpeciesLabel], names: OutingNames, search: String) -> [Choice] {
        guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let known = Dictionary(taxa.map { ($0.fields.scientificName.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let found = names.search(search, labels: labels).map { label in known[label.scientificName.lowercased()].map(Choice.taxon) ?? .label(label) }
        return found + TaxonSearch.matches(taxa, search).map(Choice.taxon).filter { !found.contains($0) }
    }
    private func name(_ choice: Choice) -> String { Self.name(choice, names: names, labels: labels) }
    static func name(_ choice: Choice, names: OutingNames, labels: [BirdSpeciesLabel]) -> String {
        switch choice {
        case .taxon(let taxon):
            let name = names.taxon(taxon.fields)
            // One the library has only in English, as it was confirmed off every checklist: eBird's own name, as elsewhere.
            guard name == taxon.fields.englishName, let label = labels.first(where: { $0.scientificName == taxon.fields.scientificName }) else { return name }
            return names.taxon(taxon.fields, code: label.ebirdCode)
        case .label(let label): return names.label(label)
        }
    }
    /// A class of the model as a species to choose, with the library's or the checklist's own identity where it has one.
    private func choice(_ label: BirdSpeciesLabel) -> Choice {
        let id = day.first { $0.ebirdCode == label.ebirdCode }?.taxonID
        return taxa.first { $0.id == id || $0.fields.scientificName.caseInsensitiveCompare(label.scientificName) == .orderedSame }.map(Choice.taxon) ?? .label(label)
    }
    private func isCurrent(_ choice: Choice) -> Bool { if case .taxon(let taxon) = choice { current.contains(taxon.id) } else { false } }
    private var suggestions: [BirdCandidate] {
        guard targets.count == 1, case .done(let value) = reading, !OrganizeIdentifyInspector.doubtsBird(value) else { return [] }
        return Array(value.candidates.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(targets.count > 1 ? title + L(" · \(targets.count) 张") : title).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                AtlasCloseButton(title: L("关闭")) { close() }
            }
            .padding(.trailing, -6)
            if targets.count == 1 {
                VStack(alignment: .leading, spacing: 6) {
                    SpeciesSectionTitle(text: L("识别建议"))
                    suggestionRows
                }
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1)
            }
            SpeciesSearchField(text: $search) { if let first = found.first { choose(first) } }
                .focused($searching).accessibilityIdentifier("association.search")
            if fetching { Text(L("正在取得 eBird 分类表…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            if let error { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).fixedSize(horizontal: false, vertical: true) }
            if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { checklist } else { results }
        }
        .padding(AtlasPopoverStyle.contentInset).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(AtlasStyle.Palette.ink)
        .disabled(working || model.isBusy)
        .background(SpeciesDigitKeys(whileSearching: true) { digit in
            guard digit > 0, digit <= suggestions.count else { return false }
            choose(choice(suggestions[digit - 1].label)); return true
        })
        .onAppear { searching = true }
        .task { await load() }
    }

    @ViewBuilder private var suggestionRows: some View {
        switch reading {
        case .reading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在识别…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .frame(height: 36)
        case .noModel: note(model.usesEBird ? L("未安装识鸟模型，请搜索物种或从当天清单中选择。") : L("未安装识鸟模型，请搜索物种。"))
        case .failed: note(model.usesEBird ? L("无法读取此照片，请搜索物种或从当天清单中选择。") : L("无法读取此照片，请搜索物种。"))
        case .done(let value):
            if suggestions.isEmpty {
                note(OrganizeIdentifyInspector.doubtsBird(value) ? L("画面中可能没有鸟，可搜索物种。") : (model.usesEBird ? L("无可用的建议，请搜索物种或从当天清单中选择。") : L("无可用的建议，请搜索物种。")))
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, candidate in
                        let choice = choice(candidate.label)
                        SpeciesSuggestionRow(number: index + 1, candidate: candidate, title: name(choice), current: isCurrent(choice)) { choose(choice) }
                            .accessibilityIdentifier("association.suggestion.\(index + 1)")
                    }
                }
                .padding(.horizontal, -8)
            }
        }
    }

    private var found: [Choice] { Self.choices(taxa, labels: labels, names: names, search: search) }
    @ViewBuilder private var results: some View {
        let choices = found
        if choices.isEmpty { note(L("无匹配的物种。")).frame(height: Self.listHeight, alignment: .top) }
        else {
            list(choices.count, height: Self.listHeight) {
                ForEach(choices) { choice in
                    SpeciesChoiceRow(title: name(choice), subtitle: choice.scientificName, current: isCurrent(choice)) { choose(choice) }
                        .accessibilityIdentifier("association.taxon." + choice.id)
                }
            }
        }
    }
    @ViewBuilder private var checklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            SpeciesSectionTitle(text: model.usesEBird ? L("当天清单") : L("当天出行"), count: day.isEmpty ? nil : L("\(day.count) 种"))
            if day.isEmpty { note(hasOuting ? (model.usesEBird ? L("当天清单无物种记录，请搜索物种。") : L("当天尚无已确认的物种，请搜索物种。")) : L("当天无出行记录，请搜索物种。")) }
            else {
                list(day.count, height: min(Self.listHeight - 22, CGFloat(day.count) * 34)) {
                    ForEach(day) { item in
                        let label = item.ebirdCode.flatMap { code in labels.first { $0.ebirdCode == code } }
                        let choice = item.taxonID.flatMap { id in taxa.first { $0.id == id } }.map(Choice.taxon) ?? label.map(Choice.label)
                        SpeciesChoiceRow(title: item.name, current: choice.map(isCurrent) ?? false) { if let choice { choose(choice) } }
                            .disabled(choice == nil).opacity(choice == nil ? 0.45 : 1)
                            .atlasTooltip(choice == nil ? L("此名称尚未对照到物种，请先在“名称待对照”中确认") : "")
                            .accessibilityIdentifier("association.day." + item.id)
                    }
                }
            }
        }
    }
    private func list(_ count: Int, height: CGFloat, @ViewBuilder _ rows: @escaping () -> some View) -> some View {
        AtlasScrollingList(count: count, unit: L("种")) { VStack(spacing: 2) { rows() } }.frame(height: height).padding(.horizontal, -8)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
    }

    static func targets(viewed: Photo?, chosen: Set<UUID>) -> Set<UUID> { viewed.map { [$0.id] } ?? chosen }
    private func load() async {
        targets = Self.targets(viewed: viewed, chosen: model.activeSelectedPhotoIDs)
        let outings = model.outingsModel, photos = viewed.map { [$0] } ?? model.activePhotos.filter { targets.contains($0.id) }
        _ = outings.installedModel(); labels = outings.labels; common = outings.commonNames
        var seen = Set<OutingKey>()
        let days = photos.flatMap { outings.outing(of: $0).candidates }.filter { seen.insert($0.id).inserted }
        hasOuting = !days.isEmpty; day = OrganizeDaySpecies.merge(days) { names.species($0) }
        do { taxa = try await model.workspace.library().taxa(limit: 10_000) } catch { self.error = model.describe(error) }
        async let read: Void = recognise(photos)
        await outings.loadNames(names.preference.language()); common = outings.commonNames
        day = OrganizeDaySpecies.merge(days) { names.species($0) }
        await read
    }
    /// What the model sees in a single photo, and which species it has now.
    private func recognise(_ photos: [Photo]) async {
        guard targets.count == 1, let photo = photos.first, let library = try? await model.workspace.library() else { return }
        current = Set(((try? await library.photoDetail(id: photo.id))?.taxa ?? []).filter { $0.link.fields.status == .confirmed }.map(\.taxon.id))
        guard let url = try? await library.originalPhotoURL(id: photo.id) else { reading = .failed; return }
        let belongs = model.outingsModel.outing(of: photo)
        let result = await model.outingsModel.identifyWork(url, outing: belongs.outing ?? belongs.candidates.first, recorded: Set(day.compactMap(\.ebirdCode)))
        guard !Task.isCancelled else { return }
        reading = result.map { .done($0) } ?? (model.outingsModel.canIdentify ? .failed : .noModel)
    }

    private func choose(_ choice: Choice) {
        guard !working, !targets.isEmpty else { return }
        working = true; error = nil
        Task {
            defer { working = false; fetching = false }
            do {
                let taxonID: UUID
                switch choice {
                case .taxon(let taxon): taxonID = taxon.id
                case .label(let label): taxonID = try await model.withEBirdReference(fetching: { fetching = true }) { try await model.workspace.library().birdTaxon(for: label) }
                }
                try await model.associateSelectedPhotos(taxonID: taxonID, status: .confirmed, keepingOthers: keepsOthers, undoManager: inheritedUndoManager ?? undoManager, ids: targets); close()
            } catch { self.error = model.describe(error) }
        }
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }
}

struct PhotoObservationPicker: View {
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    var onClose: (() -> Void)? = nil
    var inheritedUndoManager: UndoManager? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var targets = Set<UUID>()
    @State private var search = ""
    @State private var entries: [ObservationJournalEntry] = []
    @State private var selectedID: UUID?
    @State private var total = 0
    @State private var error: String?
    @State private var loading = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("关联观察记录 · \(targets.count) 张")).font(AtlasStyle.Scale.section)
            TextField(L("搜索物种或地点"), text: $search).textFieldStyle(.roundedBorder).accessibilityIdentifier("observationAssociation.search")
            List(selection: $selectedID) {
                ForEach(entries) { entry in
                    let f = entry.observation.fields, name = model.speciesName(scientific: f.originalScientificName, fileName: f.originalCommonName, preference: preference)
                    Button { selectedID = entry.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.xxs) {
                                Text(f.observedOn + " · " + (name.isEmpty ? L("未鉴定") : name))
                                Text(entry.location?.fields.name ?? L("地点未记录")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                            }
                            Spacer()
                            if selectedID == entry.id { AtlasIcon(symbol: "checkmark") }
                        }.padding(AtlasStyle.Spacing.xs).contentShape(Rectangle())
                    }.buttonStyle(AtlasButtonStyle(selected: selectedID == entry.id, kind: .row)).accessibilityAddTraits(selectedID == entry.id ? .isSelected : [])
                        .accessibilityIdentifier("observationAssociation.record." + entry.id.uuidString)
                }
                if entries.count < total { Button(L("载入更多")) { Task { await load(more: true) } }.disabled(loading) }
            }.frame(height: 240)
            if loading { ProgressView().controlSize(.small) }
            if let error { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red) }
            HStack {
                Button(L("取消")) { close() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("关联")) {
                    guard let selectedID else { return }
                    Task {
                        do { try await model.associateSelectedPhotos(observationID: selectedID, undoManager: inheritedUndoManager ?? undoManager, ids: targets); close() }
                        catch { self.error = model.describe(error) }
                    }
                }.keyboardShortcut(.defaultAction).disabled(selectedID == nil || model.isBusy || loading)
                    .accessibilityIdentifier("observationAssociation.save")
            }
        }.padding(AtlasPopoverStyle.contentInset).frame(maxWidth: .infinity)
        .onAppear { targets = model.activeSelectedPhotoIDs }
        .task(id: preference) { await model.prepareSpeciesNames(preference) }
        .task(id: search) {
            do { if !search.isEmpty { try await Task.sleep(for: .milliseconds(180)) }; try Task.checkCancellation(); await load() }
            catch { }
        }
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }
    private func load(more: Bool = false) async {
        loading = true; defer { if !Task.isCancelled { loading = false } }
        do {
            var filter = ObservationJournalFilter(); filter.personID = model.selectedPersonID; filter.search = search
            let result = try await model.workspace.library().observationJournal(filter, limit: 200, offset: more ? entries.count : 0)
            guard !Task.isCancelled else { return }
            entries = more ? entries + result.entries : result.entries; total = result.total
            if !entries.contains(where: { $0.id == selectedID }) { selectedID = nil }; error = nil
        } catch { if !Task.isCancelled { self.error = model.describe(error) } }
    }
}
