import AppKit
import LinnetCore
import SwiftUI

/// 封面和裁切: which picture stands for a species or an outing, and what part of it is shown. The picture is dragged and
/// zoomed in a frame as an avatar is; beside it are the pictures there are to choose from and what it will look like.
struct CoverEditor: View {
    /// An original there is to choose, by its key in a `CoverChoice`.
    struct Original: Identifiable, Equatable { let key: String; let url: URL; var id: String { key } }
    /// What the window is opened for.
    struct Subject: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        /// The shape cut to: 1 for cards, wider for a banner; and the shapes shown as previews.
        var shape: CGFloat = 1
        var previews: [CGSize] = [CGSize(width: 112, height: 112)]
        let works: [UUID]
        let originals: [Original]
        /// What is shown now, which the window starts with, and whether a person chose it.
        let current: CoverChoice?
        let isChosen: Bool
        /// The picture the app itself shows.
        let automatic: CoverChoice.Picture?
        /// Where the app itself cuts an original for this shape, as fractions of the picture, when that is known better than
        /// by looking for a bird in it.
        var ownCut: @MainActor (String) async -> CGRect? = { _ in nil }
        /// A second place that can take the same picture, with a tick under the previews.
        var also: Also?
        /// Nil goes back to the app's own choice; with whether `also` was ticked.
        let save: (CoverChoice?, Bool) async -> Void
    }
    struct Also { let title: String; let isOn: Bool }
    let subject: Subject
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picked: CoverChoice.Picture?
    /// The app's own choice is wanted back.
    @State private var automatic = false
    @State private var image: CGImage?
    @State private var shown: CoverChoice.Picture?
    @State private var failed = false
    @State private var zoom: CGFloat = 1
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStart: CGPoint?
    @State private var zoomStart: CGFloat?
    @State private var cursorPushed = false
    @State private var saving = false
    @State private var also = false

    static let area = CGSize(width: 470, height: 314)
    /// A distant bird fills a twelfth of a full-size picture where the app cuts closest itself.
    static let zooms: ClosedRange<Double> = 1...12
    /// The cut's frame inside the area.
    private var window: CGSize { subject.shape > 1.5 ? CGSize(width: 430, height: 430 / subject.shape) : CGSize(width: 250 * subject.shape, height: 250) }
    private var size: CGSize? { image.map { CGSize(width: $0.width, height: $0.height) } }
    private var crop: CoverCrop? { size.map { CoverCrop.framed($0, box: subject.shape, zoom: zoom, center: center) } }

    var body: some View {
        SettingsSheet(title: subject.title, subtitle: subject.subtitle, width: 860) {
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 0) {
                    frame
                    Text(L("拖动图片调整位置 · 双指捏合或滚动缩放")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 10)
                    HStack(spacing: 12) {
                        AtlasIcon(symbol: "photo", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                        CropZoomSlider(value: Binding(get: { Double(zoom) }, set: { set(zoom: CGFloat($0)) }), range: Self.zooms, byTimes: true)
                        AtlasIcon(symbol: "photo", size: 15).foregroundStyle(AtlasStyle.Palette.faint)
                    }
                    .frame(width: 300).padding(.top, 14).disabled(image == nil)
                    Button { restore() } label: { SettingsIconLabel(title: L("恢复自动"), symbol: "arrow.counterclockwise") }
                        .buttonStyle(SettingsButtonStyle()).disabled(automatic || (!subject.isChosen && picked == (subject.current?.picture ?? subject.automatic) && !moved))
                        .padding(.top, 18).accessibilityIdentifier("cover.automatic")
                }
                .frame(width: Self.area.width)
                VStack(alignment: .leading, spacing: 0) {
                    choices.frame(height: Self.area.height - 8)
                    Text(L("预览")).font(AtlasStyle.Scale.body.weight(.semibold)).padding(.top, 14).padding(.bottom, 8)
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(subject.previews, id: \.width) { box in
                            ZStack { AtlasStyle.Palette.raised; if let image, let crop { ChosenCutImage(image: image, crop: crop) } }
                                .frame(width: box.width, height: box.height).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                        }
                        if let second = subject.also {
                            Toggle(second.title, isOn: $also).toggleStyle(.checkbox).font(AtlasStyle.Scale.body).padding(.leading, 8).accessibilityIdentifier("cover.also")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(saving)
        } footer: {
            SettingsSaveFooter(saving: saving, canSave: automatic || (image != nil && shown == picked), cancel: { dismiss() }, save: save)
        }
        .interactiveDismissDisabled(saving)
        .onAppear { also = subject.also?.isOn ?? false }
        .onAppear { if picked == nil { picked = subject.current?.picture ?? subject.automatic ?? subject.works.first.map { .work($0) } ?? subject.originals.first.map { .original($0.key) } } }
        .task(id: picked) { await load() }
        // Closer than its first copy has pixels for, the picture is read in full, so it looks here as it will on the card.
        .task(id: zoom > 2 ? shown : nil) { await sharpen() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("cover.editor")
    }

    // MARK: The frame

    private var frame: some View {
        let area = Self.area, window = window
        return ZStack {
            Color.black.opacity(0.35)
            if let image, let size, let crop {
                // As large as makes the chosen part fill the window.
                let scale = window.width / (crop.width * size.width)
                EnlargedImage(image: image) { box in
                    CGRect(x: box.width / 2 - crop.rect.midX * size.width * scale, y: box.height / 2 - crop.rect.midY * size.height * scale, width: size.width * scale, height: size.height * scale)
                }
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: area))
                    path.addRoundedRect(in: CGRect(x: (area.width - window.width) / 2, y: (area.height - window.height) / 2, width: window.width, height: window.height), cornerSize: CGSize(width: 8, height: 8))
                }
                .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true)).frame(width: area.width, height: area.height).allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5).frame(width: window.width, height: window.height).allowsHitTesting(false)
            } else if failed { Text(L("照片无法读取")).font(AtlasStyle.Scale.body).foregroundStyle(.white.opacity(0.8)) } else { ProgressView().controlSize(.small) }
        }
        .frame(width: area.width, height: area.height)
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect)
        .gesture(image == nil ? nil : drag).simultaneousGesture(image == nil ? nil : magnify)
        .onHover { inside in
            if inside, image != nil, !cursorPushed { NSCursor.openHand.push(); cursorPushed = true }
            if !inside, cursorPushed { NSCursor.pop(); cursorPushed = false }
        }
        .onDisappear { if cursorPushed { NSCursor.pop(); cursorPushed = false } }
        .background(CropScrollZoom(active: image != nil) { factor in set(zoom: zoom * CGFloat(factor)) })
        .accessibilityLabel(L("封面裁切区域"))
    }
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let crop else { return }
                let start = dragStart ?? CGPoint(x: crop.rect.midX, y: crop.rect.midY); dragStart = start
                move(to: CGPoint(x: start.x - value.translation.width * crop.width / window.width, y: start.y - value.translation.height * crop.height / window.height))
            }
            .onEnded { _ in dragStart = nil }
    }
    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in let start = zoomStart ?? zoom; zoomStart = start; set(zoom: start * value.magnification) }
            .onEnded { _ in zoomStart = nil }
    }
    /// Kept to what the picture allows, so dragging back answers at once after reaching its edge.
    private func move(to point: CGPoint) {
        guard let size else { return }
        let held = CoverCrop.framed(size, box: subject.shape, zoom: zoom, center: point).rect
        center = CGPoint(x: held.midX, y: held.midY); automatic = false; moved = true
    }
    private func set(zoom value: CGFloat) {
        zoom = min(CGFloat(Self.zooms.upperBound), max(CGFloat(Self.zooms.lowerBound), value)); move(to: center)
    }
    @State private var moved = false

    // MARK: What there is to choose

    private var choices: some View {
        ScrollViewReader { reader in
        AtlasScrollingList(unit: L("张"), hiddenUnder: { Self.hidden(under: $0, width: $1, sections: [subject.works.count, subject.originals.count]) }) {
            VStack(alignment: .leading, spacing: 0) {
                if !subject.works.isEmpty { heading(L("成片"), subject.works.count); grid { ForEach(subject.works, id: \.self) { id in tile(.work(id)) { StoredPhotoImage(photoID: id, fill: true, targetPixelSize: 256).allowsHitTesting(false) } } } }
                if !subject.originals.isEmpty {
                    heading(L("原片"), subject.originals.count).padding(.top, subject.works.isEmpty ? 0 : Self.sectionGap)
                    grid { ForEach(subject.originals) { original in tile(.original(original.key)) { FileThumbnail(url: original.url).allowsHitTesting(false) } } }
                }
            }
            .padding(Self.margin)
        }
        // The one chosen may be far down a long list.
        .onAppear { switch picked ?? subject.current?.picture ?? subject.automatic { case .work(let id): reader.scrollTo(id, anchor: .center); case .original(let key): reader.scrollTo(key, anchor: .center); case nil: break } }
        }
    }
    nonisolated static let tile: CGFloat = 72, gap: CGFloat = 6, headingHeight: CGFloat = 26, sectionGap: CGFloat = 16, margin: CGFloat = 3
    /// How many of the pictures are not fully above `edge` of the list, their squares standing several to a row.
    nonisolated static func hidden(under edge: CGFloat, width: CGFloat, sections: [Int]) -> Int {
        let room = width - margin * 2, columns = max(1, Int((room + gap) / (tile + gap))), side = (room - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var y = margin, count = 0, first = true
        for number in sections where number > 0 {
            if !first { y += sectionGap }
            first = false; y += headingHeight
            for row in 0..<((number + columns - 1) / columns) { if y + CGFloat(row) * (side + gap) + side > edge + 1 { count += min(columns, number - row * columns) } }
            let rows = CGFloat((number + columns - 1) / columns); y += rows * side + (rows - 1) * gap
        }
        return count
    }
    private func heading(_ title: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
            Text("\(count)").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
        }.frame(height: Self.headingHeight, alignment: .topLeading)
    }
    private func grid(@ViewBuilder _ tiles: () -> some View) -> some View { LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile), spacing: Self.gap)], alignment: .leading, spacing: Self.gap) { tiles() } }
    private func tile(_ picture: CoverChoice.Picture, @ViewBuilder _ content: () -> some View) -> some View {
        Button { if picked != picture { picked = picture; automatic = false } } label: {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay { content() }.clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).contentShape(.rect)
                .overlay { if picked == picture { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 3) } }
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .choose)).accessibilityAddTraits(picked == picture ? .isSelected : [])
    }

    // MARK: Loading and saving

    private func load() async {
        guard let picture = picked else { failed = true; return }
        image = nil; shown = nil; failed = false; moved = false
        var found: CGImage?
        switch picture {
        case .work(let id):
            if let data = try? await model.imageData(for: id, maxPixelSize: 2400) {
                found = await Task.detached(priority: .userInitiated) { CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
            }
        case .original(let key):
            if let url = subject.originals.first(where: { $0.key == key })?.url { found = await OriginalThumbnails.shared.image(url, region: nil, side: 2400)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        }
        guard !Task.isCancelled, picked == picture else { return }
        guard let found else { failed = true; return }
        let size = CGSize(width: found.width, height: found.height)
        if !automatic, let current = subject.current, current.picture == picture, let crop = current.crop, crop.fits(size) { start(crop.rect, in: size) }
        else {
            // Where the app itself would cut it: around the bird.
            var part: CGRect?
            if case .original(let key) = picture { part = await subject.ownCut(key) }
            if part == nil {
                let bird: CGRect?
                if case .work(let id) = picture { bird = await StoredPhotoImage.subject(id, in: found, model: model) }
                else { bird = await Task.detached(priority: .userInitiated) { BirdIdentifier.mainSubject(in: found) }.value.map { CoverCrop($0, in: size).rect } }
                part = bird.map { CoverCrop(PhotoSubjectCache.crop($0, size: size, aspect: subject.shape, focus: subject.shape > 1.5 ? .banner : .card), in: size).rect }
            }
            guard !Task.isCancelled, picked == picture else { return }
            start(part ?? CoverCrop.framed(size, box: subject.shape, zoom: 1, center: CGPoint(x: 0.5, y: 0.5)).rect, in: size)
        }
        image = found; shown = picture
    }
    private func sharpen() async {
        guard zoom > 2, let picture = shown, let first = image, max(first.width, first.height) >= 2400 else { return }
        var full: CGImage?
        switch picture {
        case .work(let id):
            if let data = try? await model.imageData(for: id, maxPixelSize: 6000) {
                full = await Task.detached(priority: .userInitiated) { CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
            }
        case .original(let key):
            if let url = subject.originals.first(where: { $0.key == key })?.url { full = await Task.detached(priority: .userInitiated) { BirdIdentifier.thumbnail(url, region: nil, side: 6000) }.value }
        }
        // Places in it are fractions, so only the pixels change; a picture of another shape is not the same one.
        guard let full, !Task.isCancelled, shown == picture, full.width > first.width, CoverCrop(x: 0, y: 0, width: 1, height: 1, aspect: Double(first.width) / Double(first.height)).fits(CGSize(width: full.width, height: full.height)) else { return }
        image = full
    }
    private func start(_ rect: CGRect, in size: CGSize) {
        let most = min(size.width, size.height * subject.shape)
        zoom = min(CGFloat(Self.zooms.upperBound), max(1, most / max(1, rect.width * size.width))); center = CGPoint(x: rect.midX, y: rect.midY)
    }
    /// Shows what the app would choose; 保存 makes it so.
    private func restore() {
        automatic = true
        let own = subject.automatic ?? picked
        if picked == own { Task { await load() } } else { picked = own }
    }
    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            await subject.save(automatic ? nil : picked.map { CoverChoice(picture: $0, crop: crop) }, also)
            saving = false; dismiss()
        }
    }
}

/// The button to 封面和裁切 on a picture, shown under the pointer: its icon alone, named when the pointer rests on it.
struct CoverButton: View {
    let action: () -> Void
    var body: some View {
        AtlasPhotoPill(symbol: "crop", action: action).atlasTooltip(L("封面和裁切"))
            .accessibilityLabel(L("封面和裁切")).accessibilityIdentifier("cover.edit")
    }
}

/// The buttons in a picture's upper corners, there while the pointer is over the picture: what a click on it does at the
/// left (a banner has its checklist there, always), 封面和裁切 at the right. They and the picture answer as one thing: on a
/// button the picture stays lit and the other button stays.
struct CoverButtonOverlay: ViewModifier {
    /// What a click on the picture does, for one that can be clicked; it is lit under the pointer too.
    var opens: (text: String, hint: String, action: () -> Void)? = nil
    var lights = false
    var inset = AtlasPhotoTag<EmptyView>.inset(on: AtlasStyle.Radius.card)
    let action: (() -> Void)?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .modifier(AtlasPhotoLit(on: hovered && (lights || opens != nil), radius: AtlasStyle.Radius.card))
            .overlay(alignment: .topLeading) {
                if hovered, let opens { AtlasPhotoPill(title: opens.text, leads: true, action: opens.action).padding(inset).accessibilityHidden(true).transition(.opacity) }
            }
            .overlay(alignment: .topTrailing) { if hovered, let action { CoverButton(action: action).padding(inset).transition(.opacity) } }
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
            .accessibilityHint(opens?.hint ?? "")
    }
}
extension View {
    /// On a picture that can be clicked give `opens`, or `lights` where nothing needs saying.
    func coverButton(opens: (text: String, hint: String, action: () -> Void)? = nil, lights: Bool = false, _ action: (() -> Void)?) -> some View {
        modifier(CoverButtonOverlay(opens: opens, lights: lights, action: action))
    }
}
