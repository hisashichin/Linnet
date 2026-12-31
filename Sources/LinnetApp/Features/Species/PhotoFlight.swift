import AppKit
import LinnetCore
import SwiftUI

/// The picture in the middle of a species' page on its way to being looked at large, and back. It opens
/// from the square it is cut to on the cover into the whole photo where the viewer has it, while the viewer and its inspector come over the page.
@MainActor final class PhotoFlight: ObservableObject {
    /// The panel the page and the viewer both lie in: every place here is in it.
    nonisolated static let space = "content.panel"
    struct Way {
        let id: UUID
        let image: CGImage
        /// The part of the photo its cover shows, in fractions.
        let part: CGRect
        /// The cover is this very photo. Another of the day comes out of it, and goes back into it, by fading.
        let isCover: Bool
        /// The cover was lit, the pointer being on it.
        let isLit: Bool
        var returns: Bool
        /// Where the viewer shows it, and what of the viewer it can be seen in.
        var large: CGRect, stage: CGRect
    }
    /// Where no photo ever sets off.
    static let never = PhotoFlight()
    @Published private(set) var way: Way?
    @Published private(set) var isLarge = false
    /// Told by the page and by the viewer.
    var cover = CGRect.zero, photo = CGRect.zero, stage = CGRect.zero, isLit = false
    /// The viewer was closed, and is there only until the photo is back.
    private(set) var isClosing = false
    private var turn = UUID()
    nonisolated static let duration = 0.38
    static let motion = Animation.timingCurve(0.65, 0, 0.35, 1, duration: duration)
    private static var isWanted: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func open(_ id: UUID, photos: [Photo], backTitle: String, page: SpeciesPageModel, model: AppModel) {
        func look() { model.openPhotoBrowser(id, photos: photos, backTitle: backTitle) }
        guard Self.isWanted, way == nil, page.side == nil, cover.width > 1 else { look(); return }
        let token = UUID(); turn = token
        Task {
            guard let (image, part, isCover) = await Self.picture(id, day: page.day, model: model) else { if turn == token { look() }; return }
            guard turn == token, !model.isViewingPhoto, model.selection == .species, page.side == nil else { return }
            photo = .zero; isLarge = false
            way = Way(id: id, image: image, part: part, isCover: isCover, isLit: isLit && isCover, returns: false, large: .zero, stage: .zero)
            look()
            // The viewer is made first, unseen.
            await Self.calm()
            for _ in 0..<12 where photo == .zero { try? await Task.sleep(for: .milliseconds(8), tolerance: .zero) }
            guard turn == token, way != nil else { return }
            guard photo != .zero, model.photoBrowserID == id else { stop(); return }
            way?.large = photo; way?.stage = stage
            withAnimation(Self.motion, completionCriteria: .logicallyComplete) { isLarge = true } completion: { self.land(token) { } }
        }
    }
    /// Whether it goes back by itself; the viewer is closed when it is there.
    func closes(page: SpeciesPageModel, model: AppModel) -> Bool {
        guard Self.isWanted, page.side == nil, cover.width > 1, !model.isPhotoImmersive, let id = model.photoBrowserID else { stop(); return false }
        if isClosing { return true }
        let token = UUID()
        if way != nil, way?.large != .zero {
            // Called back on its way there.
            turn = token; isClosing = true; way?.returns = true; goBack(token, model: model); return true
        }
        guard way == nil, photo != .zero, page.days.contains(where: { $0.works.contains { $0.id == id } }) else { stop(); return false }
        turn = token; isClosing = true
        Task {
            // Under the viewer the page goes to the day of the photo last looked at.
            page.turn(to: id)
            guard let (image, part, isCover) = await Self.picture(id, day: page.day, model: model), turn == token else { if turn == token { isClosing = false; model.endPhotoViewer() }; return }
            isLarge = true
            way = Way(id: id, image: image, part: part, isCover: isCover, isLit: false, returns: true, large: photo, stage: stage)
            await Self.calm()
            guard turn == token else { return }
            goBack(token, model: model)
        }
        return true
    }
    private func goBack(_ token: UUID, model: AppModel) {
        withAnimation(Self.motion, completionCriteria: .logicallyComplete) { isLarge = false } completion: { [weak self] in
            self?.land(token) { if model.selection == .species { model.endPhotoViewer() } }
        }
    }
    /// By the clock it is there; drawn there it is a moment later when something else was being done, and given up before that it jumped the last bit.
    private func land(_ token: UUID, then: @escaping () -> Void) {
        Task { await Self.calm(); if turn == token { isClosing = false; then(); way = nil } }
    }
    /// Another photo was asked for, or another page: it is simply there.
    func stop() { turn = UUID(); isClosing = false; if way != nil { way = nil } }

    /// The photo as large as it is at hand, and the part of it the day's cover shows.
    private static func picture(_ id: UUID, day: SpeciesDay?, model: AppModel) async -> (CGImage, CGRect, Bool)? {
        let kept = StoredPhotoImage.kept(id, side: 1536, model: model) ?? StoredPhotoImage.kept(id, side: 640, model: model)
        var image = kept?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if image == nil { image = await StoredPhotoImage.picture(id, pixels: 1536, model: model) }
        guard let image else { return nil }
        let size = CGSize(width: image.width, height: image.height); var crop: CoverCrop?, isCover = false
        if case .work(let shown, let cut)? = day?.cover, shown == id { isCover = true; crop = cut }
        let part: CGRect
        if let crop, crop.fits(size) { part = crop.cut(size, aspect: 1) }
        else if let subject = await StoredPhotoImage.subject(id, in: image, model: model) { part = PhotoSubjectCache.crop(subject, size: size, aspect: 1, focus: .card) }
        else { let side = min(size.width, size.height); part = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side) }
        return (image, CGRect(x: part.minX / size.width, y: part.minY / size.height, width: part.width / size.width, height: part.height / size.height), isCover)
    }
    /// What was just asked for has been laid out and drawn, the toolbar too: two short waits in a row took no longer than they were to. At most a sixth of a second.
    static func calm() async {
        var calm = 0
        for _ in 0..<14 where calm < 2 {
            let from = ContinuousClock.now
            try? await Task.sleep(for: .milliseconds(8), tolerance: .zero)
            calm = from.duration(to: .now) < .milliseconds(13) ? calm + 1 : 0
        }
    }
    /// Where the whole photo lies when `part` of it fills the cover.
    nonisolated static func whole(of part: CGRect, on cover: CGRect) -> CGRect {
        let size = CGSize(width: cover.width / max(0.001, part.width), height: cover.height / max(0.001, part.height))
        return CGRect(x: cover.minX - part.minX * size.width, y: cover.minY - part.minY * size.height, width: size.width, height: size.height)
    }
}

/// The photo on its way, over the page and the viewer.
struct PhotoFlightLayer: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var flight: PhotoFlight
    var body: some View {
        // Laid over a clear colour, which takes the panel's size: larger than the panel on its way, it made the viewer beside it as wide as itself.
        Color.clear.overlay(alignment: .topLeading) {
            if let way = flight.way {
                let small = PhotoFlight.whole(of: way.part, on: flight.cover), large = way.large == .zero ? small : way.large, isLarge = flight.isLarge
                let place = isLarge ? large : small, seen = isLarge ? large.intersection(way.stage) : flight.cover, light = !way.returns && way.isLit && !isLarge
                Image(decorative: way.image, scale: 1).resizable().interpolation(.high).frame(width: large.width, height: large.height)
                    // It sets off lit, as the cover is under the pointer.
                    .overlay { Color.white.opacity(light ? AtlasPhotoLight.brightness : 0) }
                    .scaleEffect(place.width / max(1, large.width), anchor: .topLeading).offset(x: place.minX, y: place.minY)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipShape(FlightCut(rect: seen, radius: isLarge ? AtlasStyle.Radius.photo : AtlasStyle.Radius.card))
                    .animation(PhotoFlight.motion, value: isLarge)
                    .opacity(way.isCover || isLarge ? 1 : 0)
                    .animation(way.isCover ? nil : isLarge ? .easeOut(duration: 0.14) : .easeIn(duration: 0.16).delay(PhotoFlight.duration - 0.18), value: way.isCover || isLarge)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        // Gone on to another photo before it was there.
        .onChange(of: model.photoBrowserID) { _, id in if let way = flight.way, id != nil, id != way.id { flight.stop() } }
        .onDisappear { flight.stop() }
    }
}
private struct FlightCut: Shape {
    var rect: CGRect
    var radius: CGFloat
    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(rect.animatableData, radius) }
        set { rect.animatableData = newValue.first; radius = newValue.second }
    }
    func path(in _: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: max(0, radius)) }
}

/// The viewer and its inspector, coming over the page as the photo grows and going as it goes back. Without a photo on its way they are simply there.
struct ComesWithFlight: ViewModifier {
    @ObservedObject var flight: PhotoFlight
    func body(content: Content) -> some View {
        let isSeen = flight.way == nil || flight.isLarge
        content.opacity(isSeen ? 1 : 0.002).animation(flight.way == nil ? nil : .easeInOut(duration: isSeen ? 0.28 : 0.3), value: isSeen)
            .environment(\.photoFlight, flight)
    }
}
private struct PhotoFlightKey: EnvironmentKey { static let defaultValue: PhotoFlight? = nil }
extension EnvironmentValues { var photoFlight: PhotoFlight? { get { self[PhotoFlightKey.self] } set { self[PhotoFlightKey.self] = newValue } } }

/// The viewer's own photo: it tells where it is, and is not there while it is on its way.
struct LandsInViewer: ViewModifier {
    let photo: CGRect
    @Environment(\.photoFlight) private var flight
    func body(content: Content) -> some View {
        if let flight { content.modifier(Landing(flight: flight, photo: photo)) } else { content }
    }
    private struct Landing: ViewModifier {
        @ObservedObject var flight: PhotoFlight
        let photo: CGRect
        func body(content: Content) -> some View {
            content.opacity(flight.way == nil ? 1 : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PhotoFlight.space)) } action: { flight.stage = $0; tell() }
                .onChange(of: photo, initial: true) { tell() }
        }
        private func tell() { if flight.stage != .zero { flight.photo = photo.offsetBy(dx: flight.stage.minX, dy: flight.stage.minY) } }
    }
}
