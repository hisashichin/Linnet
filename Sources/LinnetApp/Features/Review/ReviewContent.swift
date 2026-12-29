import AppKit
import LinnetCore
import SwiftUI

/// Everything the pages of one review show: its figures, the names in the language chosen, and the photos.
@MainActor final class ReviewContent: ObservableObject {
    enum Picture: Hashable {
        case work(UUID), original(UUID)
    }
    struct Loaded { let image: CGImage; /// Where the bird is, as fractions of it.
        let bird: CGRect?
        var aspect: CGFloat { CGFloat(image.width) / CGFloat(max(1, image.height)) }
    }

    let review: YearReview, palette: ReviewPalette, person: String
    private let works: [ReviewWork], model: AppModel, browser: LifeDexBrowserModel, preference: SpeciesNamePreference
    private let cards: [UUID: LifeDexCardRecord]
    private let worksOf: [UUID: [ReviewWork]]
    private var originals: [UUID: OriginalCover] = [:]
    private var loading: [String: Task<Loaded?, Never>] = [:]
    private(set) var loaded: [Picture: Loaded] = [:]
    /// Small round pictures of the birds, for the page of species; they come in by and by.
    private(set) var discs: [UUID: CGImage] = [:]
    @Published private(set) var discRevision = 0
    private var lights: [Picture: CGImage] = [:]

    init(_ review: YearReview, person: String, works: [ReviewWork], model: AppModel, browser: LifeDexBrowserModel, preference: SpeciesNamePreference) {
        self.review = review; self.person = person; self.works = works; self.model = model; self.browser = browser; self.preference = preference
        worksOf = works.reduce(into: [:]) { table, work in for taxon in Set(work.taxonIDs) { table[taxon, default: []].append(work) } }
        palette = .of(year: review.year); cards = Dictionary(browser.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    /// Alike for the same year with the same photos and names; then nothing needs to be read again.
    private(set) lazy var signature: Int = {
        var h = Hasher(); h.combine(review.year); h.combine(review.through); h.combine(review.lifeCount); h.combine(person); h.combine("\(preference)"); h.combine("\(review.totals)"); h.combine("\(InterfaceLanguage.current)")
        for w in works { h.combine(w.id); h.combine(w.rating); h.combine(w.isFeatured); h.combine(w.taxonIDs) }
        for place in review.places { h.combine(place.name); h.combine(place.days); h.combine(place.species) }
        for seen in review.seen { h.combine(seen.taxonID); h.combine(seen.number); if let p = picture(seen.taxonID) { h.combine(p) } }
        return h.finalize()
    }()
    func name(_ taxon: UUID) -> String { cards[taxon].map { browser.names($0.taxon, preference: preference).primary } ?? "" }

    /// The photo that stands for a species: one taken that very day, else the best of the year, else what its card in the atlas shows.
    func picture(_ taxon: UUID, on day: String? = nil) -> Picture? {
        let own = worksOf[taxon] ?? []
        func best(_ list: [ReviewWork]) -> ReviewWork? { list.max { ($0.isFeatured ? 1 : 0, $0.rating, $0.day) < ($1.isFeatured ? 1 : 0, $1.rating, $1.day) } }
        if let day, let found = best(own.filter { $0.day == day }) { return .work(found.id) }
        guard let card = cards[taxon] else { return nil }
        // A cover chosen by hand comes before the App's own choice.
        if browser.coverChoice(card) == nil, let found = best(own.filter { $0.day.hasPrefix(String(review.year)) }) { return .work(found.id) }
        switch browser.picture(card) {
        case .work(let id, _): return .work(id)
        case .original(let cover): originals[cover.originalID] = cover; return .original(cover.originalID)
        case nil: return nil
        }
    }

    /// Once the review is closed nothing of it is kept but its figures: the small pictures of a year's birds alone can take hundreds of megabytes.
    func forget() { loaded = [:]; discs = [:]; lights = [:] }

    /// Decoded, with the bird found in it; nil when its file cannot be read now. `keeps` is off where only a small part is taken of it.
    func load(_ picture: Picture, pixels: Int, keeps: Bool = true) async -> Loaded? {
        if let known = loaded[picture], max(known.image.width, known.image.height) >= pixels * 9 / 10 || pixels <= 1024 { return known }
        let key = "\(picture)|\(pixels)"
        if let task = loading[key] { return await task.value }
        let task = Task { () -> Loaded? in
            switch picture {
            case .work(let id):
                guard let image = await StoredPhotoImage.picture(id, pixels: pixels, model: model) else { return nil }
                let bird = await StoredPhotoImage.subject(id, in: image, model: model)
                return Loaded(image: await Self.ready(image), bird: bird)
            case .original(let id):
                guard let cover = originals[id], let image = await OriginalThumbnails.shared.image(cover.url, region: nil, side: pixels)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                return Loaded(image: await Self.ready(image), bird: cover.subject)
            }
        }
        loading[key] = task
        let value = await task.value
        loading[key] = nil
        if keeps, let value, max(value.image.width, value.image.height) > (loaded[picture].map { max($0.image.width, $0.image.height) } ?? 0) { loaded[picture] = value }
        // The disk with the file is away: the small picture kept of it is still there.
        if value == nil, pixels > 640 { if let small = loaded[picture] { return small }; return await load(picture, pixels: 640, keeps: keeps) }
        return value
    }
    /// Decoded beforehand, off the main thread: left to the first time it is drawn, a large photo held up a page that was moving.
    nonisolated private static func ready(_ image: CGImage) async -> CGImage {
        await Task.detached(priority: .userInitiated) {
            let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return context.makeImage() ?? image
        }.value
    }
    /// The photo's light over a page, in the year's colours.
    func light(_ picture: Picture) async -> CGImage? {
        if let known = lights[picture] { return known }
        guard let photo = await load(picture, pixels: 640) else { return nil }
        let image = photo.image, palette = palette
        let made = await Task.detached(priority: .userInitiated) { ReviewLight.make(image, palette: palette) }.value
        lights[picture] = made; return made
    }
    /// Round pictures of these species, cut about the bird. A few at a time; the page draws what is there.
    func makeDiscs(_ taxa: [UUID], side: Int, calm: @escaping @MainActor () async -> Void) async {
        let wanted = taxa.compactMap { taxon in discs[taxon] == nil ? picture(taxon).map { (taxon, $0) } : nil }
        var waiting = wanted[...]
        await withTaskGroup(of: (UUID, CGImage?).self) { group in
            func next() {
                guard let (taxon, picture) = waiting.popFirst() else { return }
                group.addTask { [weak self] in
                    guard let photo = await self?.load(picture, pixels: 640, keeps: false) else { return (taxon, nil) }
                    return (taxon, await Task.detached(priority: .utility) { Self.disc(photo.image, bird: photo.bird, side: side) }.value)
                }
            }
            for _ in 0..<6 { next() }
            var fresh = 0
            for await (taxon, image) in group {
                if let image { discs[taxon] = image; fresh += 1 }
                if fresh >= 24 { fresh = 0; await calm(); discRevision += 1 }
                if Task.isCancelled { break }
                next()
            }
            if fresh > 0 { discRevision += 1 }
        }
    }
    nonisolated static func disc(_ image: CGImage, bird: CGRect?, side: Int) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height), short = min(size.width, size.height)
        let cut = bird.map { PhotoSubjectCache.crop($0, size: size, aspect: 1, focus: .card) } ?? CGRect(x: (size.width - short) / 2, y: (size.height - short) / 2, width: short, height: short)
        guard let part = image.cropping(to: cut.integral), let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        context.addEllipse(in: box); context.clip(); context.interpolationQuality = .high; context.draw(part, in: box)
        return context.makeImage()
    }
}

/// The light of whichever photo a page is about, one passing into the next.
struct ReviewLightView: View {
    let content: ReviewContent
    let picture: ReviewContent.Picture?
    var fade = 0.6
    /// Said once the first is there, for pictures made of the page.
    @State private var shown: [(id: Int, image: CGImage)] = []
    @State private var count = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            ForEach(shown, id: \.id) { Image(decorative: $0.image, scale: 1).resizable().interpolation(.high).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .task(id: picture) {
            guard let picture, let image = await content.light(picture), !Task.isCancelled else { return }
            count += 1; let id = count
            withAnimation(reduceMotion ? nil : .easeOut(duration: fade)) { shown.append((id, image)) }
            // Gone on to another before it has come: the next one takes them all away, for under this one they still show.
            do { try await Task.sleep(for: .seconds(fade + 0.1)) } catch { return }
            if shown.count > 1 { shown.removeAll { $0.id < id } }
        }
    }
}

extension ReviewContent {
    /// The review of a year: on the home page from 1 December to 31 January (see `YearReview.season`), on the statistics page any time for the
    /// years before. Nil for a year with fewer than three weeks with an outing.
    static func make(_ model: AppModel, outings: OutingsModel, browser: LifeDexBrowserModel, year: Int, today: String, preference: SpeciesNamePreference = .automatic) async throws -> ReviewContent? {
        guard let person = browser.numberingPerson, person.id == model.selectedPersonID else { return nil }
        let store = try await model.workspace.library(), works = try await store.reviewWorks(personID: person.id, years: [year - 1, year])
        let entries = browser.cards.compactMap { card in card.number(personID: person.id).map { YearReview.Entry(taxonID: card.id, number: $0, firstDate: card.firstDate) } }, list = outings.outings
        // Which region each outing was in is looked up here, for its table belongs to the main thread.
        let regions = Dictionary(list.map { ($0.id, OutingRegions.province($0) ?? OutingRegions.country($0)) }, uniquingKeysWith: { a, _ in a })
        let review = await Task.detached(priority: .userInitiated) { () -> YearReview? in
            let made = YearReview.make(year: year, outings: list, entries: entries, works: works, today: today, region: { regions[$0.id] ?? nil })
            return made.isWorthShowing ? made : nil
        }.value
        return review.map { ReviewContent($0, person: person.displayName, works: works, model: model, browser: browser, preference: preference) }
    }
}
