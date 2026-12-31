import MapKit
import LinnetCore
import SwiftUI

/// The works wall's inspector: the chosen photo, or how many are chosen and what for when there are several. It slides in at the page's right
/// with the choice and out with it, and the wall makes room (`PhotoWallPlan`): the one just clicked stays at its height and none is covered.
struct PhotoInspectorDrawer: View {
    private enum Shown { case one(Photo), several(Int) }
    /// Its place on the way, given anew with every frame: a plain offset is worked out within what it moves, which does not animate.
    private struct Slide: ViewModifier, @MainActor Animatable {
        var away: CGFloat
        var animatableData: CGFloat { get { away } set { away = newValue } }
        func body(content: Content) -> some View { content.offset(x: away) }
    }
    static let width = AtlasShellStyle.inspectorIdealWidth
    static func motion(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .smooth(duration: 0.28) }
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isOut: Bool
    /// What it showed last, which it still shows on its way out.
    @State private var last: Shown?
    /// The second click of a double-click is the photo's, though the inspector may be over it by then.
    @State private var takesClicks = false
    private var chosen: Shown? {
        if model.selectedPhotoIDs.count > 1 { return .several(model.selectedPhotoIDs.count) }
        return model.selectedPhotoID.flatMap { id in model.photoLibrary.first { $0.id == id } }.map { .one($0) }
    }
    var body: some View {
        ScrollView {
            switch chosen ?? last {
            case .one(let photo)?: PhotoWorkInspector(photo: photo, offersCover: true)
            case .several(let count)?:
                AtlasInspectorEmpty(icon: "photo.on.rectangle", title: L("已选 \(count) 张照片"), message: L("拖到 Finder 或其他 App 中\n即可复制一份，原文件不变"))
                    .containerRelativeFrame(.vertical)
            case nil: EmptyView()
            }
        }
        .frame(width: Self.width).frame(maxHeight: .infinity)
        .background(AtlasStyle.Palette.content)
        .overlay(alignment: .leading) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(width: 1) }
        // What it holds, laid out for the first time as it comes, had grown to its width on the way: it only slides.
        .transaction(value: isOut) { $0.animation = nil }
        .modifier(Slide(away: isOut ? 0 : Self.width + 2))
        .animation(Self.motion(reduceMotion: reduceMotion), value: isOut)
        .frame(maxWidth: .infinity, alignment: .trailing).clipped()
        .allowsHitTesting(isOut && takesClicks).accessibilityHidden(!isOut)
        .onChange(of: model.selectedPhotoIDs, initial: true) { _, _ in if let chosen { last = chosen } }
        .task(id: isOut) {
            takesClicks = false
            guard isOut else { return }
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval)); if !Task.isCancelled { takesClicks = true }
        }
    }
}

/// The viewer's inspector: the wall's, for the photo shown, without its small copy of the photo and with the way to make
/// it the species' cover.
struct PhotoViewerInspector: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        ScrollView {
            if let photo = model.viewerPhoto { PhotoWorkInspector(photo: photo, showsPhoto: false, offersCover: true) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The works wall's inspector for the one photo chosen: the photo, what bird it is, when and where (with a small map and
/// the way back to that day's outing), how it was taken, and, quietly at the foot, changing (or assigning) its species, 编辑照片 and showing it
/// in Finder. What is rarely changed (its time, its title, taking it out) is in that window, not here.
struct PhotoWorkInspector: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.undoManager) private var undoManager
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let photo: Photo
    /// Off beside the viewer, where the photo is the one looked at rather than the wall's choice.
    var showsPhoto = true
    var offersCover = false
    @State private var detail: PhotoDetail?
    @State private var settingCover = false
    @State private var picking = false
    @State private var adding = false

    private var capture: PhotoCaptureSummary { PhotoCaptureSummary(json: photo.fields.exifJSON) }
    private var aspect: CGFloat {
        guard let w = photo.fields.pixelWidth, let h = photo.fields.pixelHeight, w > 0, h > 0 else { return 1.5 }
        return CGFloat(w) / CGFloat(h)
    }
    private var captured: String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }
    private var belongs: PhotoOuting { model.outingsModel.outing(of: photo) }
    /// The outing it was taken on, when that is clear; with several possible, none (the place line names them all).
    private var outing: Outing? { belongs.outing }

    var body: some View {
        // Scrolled by the pane around it.
        VStack(alignment: .leading, spacing: 20) {
            // Framed to the photo's own shape, so a tall photo keeps its rounded corners instead of sitting in a
            // wider box.
            if showsPhoto {
                StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 900)
                    .aspectRatio(aspect, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .frame(maxWidth: .infinity, maxHeight: 300)
            }
            species
            whenAndWhere
            cameraCard
            actions
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AtlasStyle.Palette.ink)
        .task(id: photo.id.uuidString + ":" + String(photo.metadata.revision)) {
            detail = try? await model.workspace.library().photoDetail(id: photo.id)
        }
        .accessibilityIdentifier("photos.inspector")
    }

    // MARK: What

    /// On 照片, and over the home page, the name opens the species' page.
    private var species: some View {
        PhotoSpeciesTitle(detail: detail, hints: true, open: [.photos, .dashboard].contains(model.selection) ? { model.openSpecies($0, photo: photo.id) } : nil)
    }

    // MARK: When and where

    private var whenAndWhere: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                let date = Text(Self.longDate(captured)).monospacedDigit()
                // Beside a photo looked at large the date opens its outing. On the wall the day's own heading does.
                if !showsPhoto, let outing, [.dashboard, .photos, .species].contains(model.selection) {
                    InspectorLink(name: date, font: AtlasStyle.Scale.body, arrow: 11) { model.openOuting(outing.id) }
                        .accessibilityHint(L("打开本次出行")).accessibilityIdentifier("photos.inspector.outing")
                } else { date.font(AtlasStyle.Scale.body) }
                if let outing {
                    // The place as eBird names it; the name already holds the city, so no province follows.
                    AtlasTypesetting.text(locationNameParts(outing.placeName).primary, region: outing.regionCode)
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2)
                } else if case .several(let list) = belongs {
                    // Two outings that day and nothing to tell them apart: both places, not the first of them.
                    Text.run(list.map { AtlasTypesetting.text(locationNameParts($0.placeName).primary, region: $0.regionCode) }, separator: L(" 或 "))
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2)
                        .atlasTooltip(L("当天有 \(list.count) 次出行，无法根据拍摄时间和位置判断所属出行。"))
                }
            }
            if let coordinate {
                // The day's header on the wall already opens the outing; the map here opens the outings map at its place.
                InspectorMap(coordinate: coordinate, opens: outing != nil) {
                    guard let outing else { return }
                    model.outingRequest = .place(outing.id.place); model.navigate(to: .outings)
                }
                .id(photo.id)
            }
        }
    }
    /// The photo's own GPS, else the outing's place.
    private var coordinate: CLLocationCoordinate2D? {
        if let latitude = capture.latitude, let longitude = capture.longitude { return CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
        if let latitude = outing?.latitude, let longitude = outing?.longitude { return CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
        return nil
    }
    /// "2026年11月19日 · 周四 · 16:01".
    static func longDate(_ captured: String?) -> String {
        guard let captured, captured.count >= 10 else { return L("拍摄时间不明") }
        let day = PhotoTimeline.fullDayTitle(String(captured.prefix(10)))
        return captured.count >= 16 ? day + " · " + String(captured.dropFirst(11).prefix(5)) : day
    }

    // MARK: How

    private var cameraCard: some View { PhotoCameraCard(photo: photo) }

    // MARK: Rarely needed

    private var actions: some View {
        VStack(spacing: 8) {
            if offersCover { cover }
            // "Change" when the photo has a species, which the new one replaces; "assign" when it has none yet.
            let named = detail?.taxa.isEmpty == false, change = named ? L("更改物种") : L("指定物种")
            HStack(spacing: 8) {
                quiet(named ? L("更改物种…") : L("指定物种…"), symbol: "bird") { picking.toggle() }
                    .atlasFloatingMenu(isPresented: $picking, width: 390) {
                        PhotoAssociationPicker(title: change, viewed: showsPhoto ? nil : photo, onClose: { picking = false }, inheritedUndoManager: undoManager).environmentObject(model)
                    }
                    .accessibilityIdentifier("photos.inspector.species")
                if named {
                    quiet(L("添加物种…"), symbol: "plus") { adding.toggle() }
                        .atlasFloatingMenu(isPresented: $adding, width: 390) {
                            PhotoAssociationPicker(title: L("添加物种"), viewed: showsPhoto ? nil : photo, keepsOthers: true, onClose: { adding = false }, inheritedUndoManager: undoManager).environmentObject(model)
                        }
                        .accessibilityIdentifier("photos.inspector.species.add")
                }
            }
            HStack(spacing: 8) {
                quiet(L("编辑照片…"), symbol: "pencil") { Task { await model.editSelectedPhotos(ids: [photo.id]) } }.disabled(model.isBusy).accessibilityIdentifier("photos.inspector.edit")
                quiet(L("在 Finder 中显示"), symbol: "folder") { Task { await model.revealPhoto(photo.id) } }
            }
        }
    }
    /// "设为物种封面" for a personal photo confirmed as a species; once it is, "已是物种封面". The atlas card and the
    /// species page then show it. Only the library's link between photo and species changes; the file is not touched.
    @ViewBuilder private var cover: some View {
        if photo.fields.mediaRole == .personal, let identified = detail?.taxa.first(where: { $0.link.fields.status == .confirmed }) {
            let isCover = model.personalLifeDex.cards.first { $0.taxon.id == identified.taxon.id }.flatMap(model.personalLifeDex.picture).map { if case .work(let shown, _) = $0 { shown == photo.id } else { false } } ?? false
            Button {
                settingCover = true
                Task { await model.setSpeciesCover(taxonID: identified.taxon.id, photoID: photo.id); settingCover = false }
            } label: {
                HStack(spacing: 6) {
                    AtlasIcon(symbol: isCover ? "checkmark.circle.fill" : "photo.badge.checkmark", size: 12)
                    // The species is named just above; the button keeps to what it does.
                    Text(isCover ? L("已是物种封面") : L("设为物种封面")).lineLimit(1)
                }
                .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue.opacity(isCover ? 0.7 : 1))
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(AtlasStyle.Palette.blue.opacity(isCover ? 0.08 : 0.16), in: .rect(cornerRadius: AtlasStyle.Radius.control)).contentShape(.rect)
            }
            .buttonStyle(.plain).atlasHover().disabled(isCover || settingCover || model.isBusy)
            .accessibilityIdentifier("photos.inspector.cover")
        }
    }
    private func quiet(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { AtlasIcon(symbol: symbol, size: 12); Text(title).lineLimit(1) }
                .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft)
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover()
    }
}

/// A small map of where the photo was taken. When it belongs to an outing, a click opens the outings map there: under the
/// pointer it lightens, takes a thin white edge and says so at its upper right.
private struct InspectorMap: View {
    let coordinate: CLLocationCoordinate2D
    let opens: Bool
    let open: () -> Void
    @State private var hovered = false
    /// The heaviest thing here by far: made once the inspector stands still and the photo has been looked at for a moment.
    @State private var isDue = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.photoFlight) private var flight
    var body: some View {
        ZStack {
            AtlasStyle.Palette.card
            if isDue {
                Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1800, longitudinalMeters: 1800))) {
                    Marker("", coordinate: coordinate).tint(AtlasStyle.Palette.blue)
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .mapControlVisibility(.hidden)
                .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            // Nor while the photo is on its way out of its cover: it stopped just short of its place.
            while !Task.isCancelled, flight?.way != nil { try? await Task.sleep(for: .milliseconds(60)) }
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { isDue = true } }
        }
        .allowsHitTesting(false)
        .overlay(alignment: .topTrailing) {
            if opens && hovered {
                AtlasPhotoPill(title: L("在出行地图中查看"), leads: true, action: open).padding(AtlasPhotoTag<EmptyView>.inset(on: AtlasStyle.Radius.card)).transition(.opacity)
            }
        }
        .brightness(opens && hovered ? AtlasPhotoLight.brightness : 0)
        .frame(height: 140).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: AtlasStyle.Radius.card)
                .strokeBorder(Color.white.opacity(opens && hovered ? AtlasPhotoLight.edge : 0), lineWidth: AtlasPhotoLight.width).allowsHitTesting(false)
        }
        .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .onTapGesture { if opens { open() } }
        .modifier(MapPress(enabled: opens))
        .onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .accessibilityElement().accessibilityLabel(L("拍摄地点地图")).accessibilityAddTraits(opens ? .isButton : [])
        .accessibilityAction { if opens { open() } }
        .accessibilityIdentifier("photos.inspector.map")
    }
}

/// The map darkens a little while pressed when a click opens the outings map.
private struct MapPress: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.atlasPhotoPress() } else { content }
    }
}

/// How a work was taken: camera, lens, size and format, then the exposure in one row. Shared by the works inspector and
/// 整理's.
struct PhotoCameraCard: View {
    @EnvironmentObject private var model: AppModel
    let photo: Photo
    private var capture: PhotoCaptureSummary { PhotoCaptureSummary(json: photo.fields.exifJSON) }

    var body: some View {
        let camera = model.snapshot?.cameras.first { $0.id == photo.fields.cameraDeviceID }?.displayName ?? capture.camera
        let size = [photo.fields.pixelWidth.flatMap { w in photo.fields.pixelHeight.map { "\(w) × \($0)" } },
                    photo.fields.fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }].compactMap { $0 }
        let format = (photo.fields.originalFilename as NSString).pathExtension.uppercased()
        let stem = (photo.fields.originalFilename as NSString).deletingPathExtension
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(camera ?? L("相机未记录")).font(AtlasStyle.Scale.body.weight(.semibold))
                if let lens = capture.lens { Text(lens).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                // The camera's own file name, which matches the RAW's; the format is the tag on the line under it.
                if !stem.isEmpty {
                    Text(stem).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                        .lineLimit(1).truncationMode(.middle).help(photo.fields.originalFilename)
                }
                HStack(spacing: 6) {
                    Text(size.joined(separator: " · ")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    Spacer(minLength: 4)
                    if !format.isEmpty {
                        Text(["JPG": "JPEG", "TIF": "TIFF", "JXL": "JPEG XL", "HEIF": "HEIC"][format] ?? format).font(AtlasStyle.Scale.badge).foregroundStyle(AtlasStyle.Palette.soft)
                            .padding(.horizontal, 5).frame(height: 16).background(AtlasStyle.Palette.ink.opacity(0.1), in: .rect(cornerRadius: AtlasStyle.Radius.photo))
                            .fixedSize()
                    }
                }
            }
            .padding(14)
            if !capture.exposure.isEmpty {
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1)
                // From the card's own margins, spread between them: equal cells centred each value, so the row stood
                // 10 points in on the left and 7 on the right under lines that stand 14 in.
                HStack(spacing: 0) {
                    ForEach(Array(capture.exposure.enumerated()), id: \.offset) { index, value in
                        if index > 0 { Spacer(minLength: 6) }
                        Text(value).font(AtlasStyle.Scale.supporting.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .padding(.horizontal, 14).frame(height: 36)
            }
        }
        .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
}

/// What a work shows: its species (the name, the second name when one is chosen in 设置, the scientific name unless
/// turned off, as on the species page), 非鸟类, or 未标物种 in amber. Shared by the photo inspector and 整理's, so a work
/// named on 整理 reads the same there as on the wall.
struct PhotoSpeciesTitle: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondPreference = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    let detail: PhotoDetail?
    /// A line under 非鸟类 and 未标物种 on what to do about it (the photo inspector's own buttons are below).
    var hints: Bool
    /// Shows 未标物种 while the work is still being read, rather than nothing.
    var unreadAsUnnamed = false
    /// Opens the page of a species the atlas has.
    var open: ((UUID) -> Void)?

    var body: some View {
        if let taxa = detail?.taxa.map(\.taxon), !taxa.isEmpty {
            // Every species the photo has, so none is there unseen.
            VStack(alignment: .leading, spacing: 10) { ForEach(taxa) { title($0) } }
        } else if detail?.isNonBird == true {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("非鸟类")).font(AtlasStyle.Scale.section).foregroundStyle(AtlasStyle.Palette.soft)
                if hints { Text(L("指定物种后将取消此标记")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            }
        } else if detail != nil || unreadAsUnnamed {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("未鉴定")).font(AtlasStyle.Scale.section).foregroundStyle(AtlasStyle.Palette.amberText)
            }
        }
    }
    private func title(_ taxon: Taxon) -> some View {
        let names = model.personalLifeDex.names(taxon, preference: preference)
        let second = secondPreference.name(taxon.fields, primary: names.primary) { model.personalLifeDex.localName(taxon.id, language: $0) }
        return VStack(alignment: .leading, spacing: 4) {
            if let open, model.personalLifeDex.cards.isEmpty || model.personalLifeDex.cards.contains(where: { $0.id == taxon.id }) {
                InspectorLink(name: AtlasTypesetting.text(names.primary), font: AtlasStyle.Scale.section, arrow: 12) { open(taxon.id) }
                    .accessibilityHint(L("打开物种页")).accessibilityIdentifier("photos.inspector.speciesPage")
            } else { AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.section) }
            if let second { AtlasTypesetting.text(second).font(AtlasStyle.Scale.body) }
            if showScientific, !names.primaryIsScientific {
                AtlasTypesetting.text(taxon.fields.scientificName).font(AtlasStyle.Scale.body.italic()).foregroundStyle(AtlasStyle.Palette.soft)
            }
        }
    }
}

/// A name or a date that opens its page: a quiet arrow after it, both blue under the pointer.
private struct InspectorLink: View {
    let name: Text
    let font: Font
    let arrow: CGFloat
    let open: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 3) {
                name.font(font).multilineTextAlignment(.leading)
                AtlasIcon(symbol: "chevron.right", size: arrow).foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.faint)
            }
            .foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}
