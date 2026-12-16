import AppKit
import NatureAtlasCore
import SwiftUI

/// The photo viewer, over the page in the content panel: the photo on a dark stage, as large as it fits; arrows at its
/// sides while the pointer is there; the day's other photos along the foot. The toolbar holds the way back, the day and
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
    /// Near black whatever the app's appearance, so the photo's own colours are what is seen.
    static let stage = Color(white: 0.055)

    var body: some View {
        VStack(spacing: 0) {
            if let id = model.photoBrowserID {
                ZoomablePhoto(id: id, photo: model.viewerPhoto, scale: $scale, offset: $offset, zoomRequest: zoomRequest)
                    .id(id)
                    .overlay(alignment: .leading) { arrow(-1) }
                    .overlay(alignment: .trailing) { arrow(1) }
                    // An AppKit tracking area: SwiftUI's hover on the stage reported the pointer gone as soon as it reached
                    // an arrow, and the arrow vanished under it.
                    .atlasTrackingHover { stageHovered = $0 }
                PhotoViewerStrip()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.stage)
        .environment(\.colorScheme, .dark)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress { press in
            // The inbox still sorts with its keys while looking; the works wall has no stars or picks.
            if model.usesInboxPhotos, !press.modifiers.contains(.command), !press.modifiers.contains(.control), !press.modifiers.contains(.option),
               let command = PhotoQuickCommand(characters: press.characters), let id = model.photoBrowserID {
                Task { await model.performPhotoQuickCommand(command, ids: [id]) }; return .handled
            }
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
        .accessibilityIdentifier("photo.browser")
    }

    /// A round arrow in the margin beside the photo, shown while the pointer is on the stage and there is a photo that way.
    @ViewBuilder private func arrow(_ step: Int) -> some View {
        let possible = model.viewerCanMove(step) && scale <= 1
        ViewerArrow(symbol: step < 0 ? "chevron.left" : "chevron.right", label: step < 0 ? "上一张" : "下一张") { model.moveViewer(step) }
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
private struct ZoomablePhoto: View {
    @EnvironmentObject private var model: AppModel
    let id: UUID
    let photo: Photo?
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    let zoomRequest: Int
    @State private var full: NSImage?
    @State private var dragBase: CGSize?
    @State private var pinchBase: (scale: CGFloat, offset: CGSize)?
    @State private var pointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Room left around the fitted photo: the arrows sit in the side margins.
    private static let top: CGFloat = 24, bottom: CGFloat = 14, side: CGFloat = 76

    private var aspect: CGFloat {
        guard let w = photo?.fields.pixelWidth, let h = photo?.fields.pixelHeight, w > 0, h > 0 else { return 1.5 }
        return CGFloat(w) / CGFloat(h)
    }
    private func fitted(_ box: CGSize) -> CGSize {
        let room = CGSize(width: max(1, box.width - Self.side * 2), height: max(1, box.height - Self.top - Self.bottom))
        return room.width / room.height > aspect ? CGSize(width: room.height * aspect, height: room.height) : CGSize(width: room.width, height: room.width / aspect)
    }
    private func center(_ box: CGSize) -> CGPoint { CGPoint(x: box.width / 2, y: Self.top + (box.height - Self.top - Self.bottom) / 2) }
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
                    else {
                        StoredPhotoImage(photoID: id, large: true,
                                         targetPixelSize: Int(max(fit.width, fit.height) * (NSScreen.main?.backingScaleFactor ?? 2)))
                    }
                }
                .frame(width: fit.width * scale, height: fit.height * scale)
                // The pointer belongs to the photo itself, held by the system for as long as it rests there: a
                // magnifier when fitted, a hand when closer (closed while dragging). Set by hand on each move, it fell back
                // to the arrow whenever the pointer stopped.
                .modifier(ViewerPointer(kind: scale > 1 ? (dragBase != nil ? .grabbing : .grab) : .zoom))
                .position(x: c.x + offset.width, y: c.y + offset.height)
                if scale > 1 {
                    // How close, as Lightroom shows it.
                    Text("\(Int((scale / actualSize(fit) * 100).rounded()))%").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 9).frame(height: 24).atlasPhotoGlass(.capsule)
                        .padding(12).frame(maxWidth: .infinity, alignment: .trailing).allowsHitTesting(false)
                }
            }
            .frame(width: box.width, height: box.height).clipped()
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
        }
        .task(id: scale > 1) {
            guard scale > 1, full == nil else { return }
            full = await Self.stored(id, model: model)
        }
    }

    /// The library's stored photo, decoded (upright) at its own size up to 8192 pixels on its long side.
    static func stored(_ id: UUID, model: AppModel) async -> NSImage? {
        guard let url = try? await model.workspace.library().originalPhotoURL(id: id) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 8192, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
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
    static let side: CGFloat = 52, gap: CGFloat = 4, inset: CGFloat = 16
    var body: some View {
        let photos = model.viewerDayPhotos
        if photos.count > 1 {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    // The system's own scroll bar, shown while it scrolls, under the squares rather than over them.
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: Self.gap) {
                            ForEach(photos) { photo in
                                StripSquare(names: names, photo: photo, current: photo.id == model.photoBrowserID) { model.photoBrowserID = photo.id }.id(photo.id)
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
    @State private var hovered = false
    var body: some View {
        Button(action: show) {
            StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 140)
                .frame(width: PhotoViewerStrip.side, height: PhotoViewerStrip.side).clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
                .opacity(current ? 1 : hovered ? 0.9 : 0.55)
                .overlay { if current { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 3) } }
                .contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .choose)).onHover { hovered = $0 }
        .onChange(of: voiceOver, initial: true) { _, on in if on { names.request(photo.id, model: model) } }
        .accessibilityLabel(PhotoSpokenName.text(photo, name: names.names[photo.id])).accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// The viewer's place in the toolbar: only the way back, named for where it goes. When and where the photo was taken is in
/// the inspector, and which of the day's photos it is shows in the strip, so neither is repeated here.
struct PhotoViewerTitle: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        AtlasBackButton(title: model.photoBrowserContext?.backTitle ?? (model.selection ?? .photos).page.title) { model.closePhotoViewer() }
            .accessibilityIdentifier("browser.back")
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension AppModel {
    /// The photo the viewer shows, from what its opener handed over or the wall.
    var viewerPhoto: Photo? {
        guard let id = photoBrowserID else { return nil }
        return photoBrowserContext?.photos[id] ?? activePhotos.first { $0.id == id }
    }
    var viewerDay: String? { (viewerPhoto?.fields.correctedCaptureLocal ?? viewerPhoto?.fields.captureLocal).map { String($0.prefix(10)) } }
    /// The photos of the shown one's day, in the order they were opened in.
    var viewerDayPhotos: [Photo] {
        guard let context = photoBrowserContext, let day = viewerDay else { return viewerPhoto.map { [$0] } ?? [] }
        return context.photoIDs.compactMap { context.photos[$0] }
            .filter { ($0.fields.correctedCaptureLocal ?? $0.fields.captureLocal).map { String($0.prefix(10)) } == day }
    }
    func viewerCanMove(_ offset: Int) -> Bool {
        guard let context = photoBrowserContext, let id = photoBrowserID, let index = context.photoIDs.firstIndex(of: id) else { return false }
        return context.photoIDs.indices.contains(index + offset)
    }
    /// The arrows go on across days; the strip follows.
    func moveViewer(_ offset: Int) {
        guard let context = photoBrowserContext, let id = photoBrowserID, let index = context.photoIDs.firstIndex(of: id),
              context.photoIDs.indices.contains(index + offset) else { return }
        photoBrowserID = context.photoIDs[index + offset]
    }
}

struct PhotoAssociationPicker: View {
    var onClose: (() -> Void)? = nil
    var inheritedUndoManager: UndoManager? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var targets = Set<UUID>()
    @State private var search = ""
    @State private var taxa: [Taxon] = []
    @State private var selectedID: UUID?
    @State private var confirmed = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("关联物种 · \(targets.count) 张").font(.headline)
            TextField("搜索名称或学名", text: $search).textFieldStyle(.roundedBorder).accessibilityIdentifier("association.search")
            List(selection: $selectedID) {
                ForEach(taxa.filter { search.isEmpty || ($0.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]) + " " + $0.fields.scientificName).localizedCaseInsensitiveContains(search) }) { taxon in
                    Button { selectedID = taxon.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.xxs) {
                                Text(taxon.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]))
                                Text(taxon.fields.scientificName).italic().font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedID == taxon.id { AtlasIcon(symbol: "checkmark") }
                        }.padding(AtlasStyle.Spacing.xs).contentShape(Rectangle())
                    }.buttonStyle(AtlasButtonStyle(selected: selectedID == taxon.id, kind: .row)).accessibilityAddTraits(selectedID == taxon.id ? .isSelected : [])
                        .accessibilityIdentifier("association.taxon." + taxon.id.uuidString)
                }
            }.frame(height: 190)
            Toggle("我已核对照片，确认鉴定", isOn: $confirmed)
            Text("已有此物种的标注保持原样。候选不计入确认拍摄物种。").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(AtlasStyle.Palette.amberText) }
            HStack {
                Button("取消") { close() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(confirmed ? "确认关联" : "添加候选") {
                    guard let selectedID else { return }
                    Task {
                        do { try await model.associateSelectedPhotos(taxonID: selectedID, status: confirmed ? .confirmed : .candidate, undoManager: inheritedUndoManager ?? undoManager, ids: targets); close() }
                        catch { self.error = model.describe(error) }
                    }
                }.keyboardShortcut(.defaultAction).disabled(selectedID == nil || model.isBusy)
                    .accessibilityIdentifier("association.save")
            }
        }.padding(AtlasPopoverStyle.contentInset).frame(maxWidth: .infinity)
        .task {
            targets = model.activeSelectedPhotoIDs
            do { taxa = try await model.workspace.library().taxa(limit: 10_000) }
            catch { self.error = model.describe(error) }
        }
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }
}

struct PhotoObservationPicker: View {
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
            Text("关联观察 · \(targets.count) 张").font(.headline)
            TextField("搜索物种、地点或来源编号", text: $search).textFieldStyle(.roundedBorder).accessibilityIdentifier("observationAssociation.search")
            Text("请核对拍摄日期与地点。此操作建立关联，不会补写照片 GPS。").font(.caption).foregroundStyle(.secondary)
            List(selection: $selectedID) {
                ForEach(entries) { entry in
                    Button { selectedID = entry.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.xxs) {
                                Text(entry.observation.fields.observedOn + " · " + (entry.observation.fields.originalCommonName ?? entry.observation.fields.originalScientificName ?? "未鉴定"))
                                Text(entry.location?.fields.name ?? "地点未记录").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if selectedID == entry.id { AtlasIcon(symbol: "checkmark") }
                        }.padding(AtlasStyle.Spacing.xs).contentShape(Rectangle())
                    }.buttonStyle(AtlasButtonStyle(selected: selectedID == entry.id, kind: .row)).accessibilityAddTraits(selectedID == entry.id ? .isSelected : [])
                        .accessibilityIdentifier("observationAssociation.record." + entry.id.uuidString)
                }
                if entries.count < total { Button("载入更多观察") { Task { await load(more: true) } }.disabled(loading) }
            }.frame(height: 240)
            if loading { ProgressView().controlSize(.small) }
            if let error { Text(error).font(.caption).foregroundStyle(AtlasStyle.Palette.amberText) }
            HStack {
                Button("取消") { close() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("关联所选照片") {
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
