import AppKit
import LinnetCore
import ImageIO
import SwiftUI

/// A few pixel-size tiers keep continuous layout changes independent of image decoding.
enum PhotoThumbnailResolution {
    static let tiers = [640, 1024, 1536, 2400]
    static func bucket(for pixels: Int) -> Int {
        tiers.first { $0 >= pixels } ?? tiers.last!
    }
}

/// Which photos' files were replaced since the app opened (a work exported again under its name): their pictures on screen
/// are read anew. A photo's ID, name and place stay the same then; its content does not.
@MainActor final class PhotoContents: ObservableObject {
    static let shared = PhotoContents()
    @Published private(set) var revisions: [UUID: Int] = [:]
    /// Counts disks connected and taken away: a picture that could not be read is tried again then.
    @Published private(set) var disks = 0
    func disksChanged() { disks += 1 }
    func changed(_ ids: [UUID]) { for id in ids { revisions[id, default: 0] += 1 } }
    /// The photo ID as part of a key in memory: another one after its content changed.
    func key(_ id: UUID) -> String { id.uuidString + (revisions[id].map { "~\($0)" } ?? "") }
}

@MainActor enum PhotoImageCache {
    static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 128 * 1024 * 1024; cache.countLimit = 180
        return cache
    }()
    private static var pending: [String: Task<CGImage?, Error>] = [:]
    /// The content each source was read with, by the source's key.
    private static var contents: [String: String] = [:]
    private static var tidied = Set<UUID>()

    /// The photo's content as the library knows it; the picture found of it and its subject are kept under it.
    static func content(source: String, model: AppModel, id: UUID) async -> String {
        if let known = contents[source] { return known }
        let read = (try? await model.workspace.library().photoContentKey(id: id)) ?? ""
        contents[source] = read; return read
    }

    static func cached(source: String, pixels: Int) -> NSImage? {
        for tier in PhotoThumbnailResolution.tiers where tier >= pixels {
            if let image = images.object(forKey: "\(source)/\(tier)" as NSString) { return image }
        }
        return nil
    }

    /// Only Caches is written; the library and its backups are untouched.
    private static func folder(_ libraryID: UUID) -> URL {
        AtlasCaches.root.appendingPathComponent((Bundle.main.bundleIdentifier ?? "org.natureatlasstudio.mac") + "/PhotoThumbnails/" + libraryID.uuidString, isDirectory: true)
    }
    /// "ID-content-pixels.jpg": the ID alone showed a work's first export for good after it was exported again.
    nonisolated static func name(id: UUID, content: String, pixels: Int) -> String { "\(id.uuidString)-\(content)-\(pixels).jpg" }
    /// Of the files kept, those no longer read: named without their content (before 1.2.4), or an earlier content of a photo
    /// whose picture was made again since. `files`: name and when it was written.
    nonisolated static func outdated(_ files: [(name: String, written: Date)]) -> [String] {
        var newest: [String: (name: String, written: Date)] = [:], gone: [String] = []
        for file in files where file.name.hasSuffix(".jpg") && file.name.count > 37 {
            let parts = file.name.dropFirst(37).dropLast(4).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 else { gone.append(file.name); continue }
            let key = String(file.name.prefix(36)) + "-" + String(parts[1])
            if let other = newest[key] { gone.append(other.written > file.written ? file.name : other.name); if other.written > file.written { continue } }
            newest[key] = file
        }
        return gone
    }
    /// Once for each library opened.
    private static func tidy(_ libraryID: UUID) {
        guard tidied.insert(libraryID).inserted else { return }
        let folder = folder(libraryID)
        Task.detached(priority: .background) {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for name in outdated(files.map { ($0.lastPathComponent, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }
    nonisolated private static func decode(contentsOf file: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func load(source: String, pixels: Int, model: AppModel, id: UUID, libraryID: UUID) async throws -> NSImage? {
        if let image = cached(source: source, pixels: pixels) { return image }
        let key = "\(source)/\(pixels)"
        let task: Task<CGImage?, Error>
        if let existing = pending[key] { task = existing }
        else {
            task = Task {
                // Above 640 pixels the library keeps no copy, and each one was made again from the full photo whenever
                // the memory cache had let it go (the atlas' cards scroll through many): kept in the app's cache instead.
                let content = await content(source: source, model: model, id: id)
                let file = pixels > 640 && !content.isEmpty ? folder(libraryID).appendingPathComponent(name(id: id, content: content, pixels: pixels)) : nil
                tidy(libraryID)
                if let file, let kept = await Task.detached(priority: .userInitiated, operation: { Self.decode(contentsOf: file) }).value { return kept }
                let data = try await model.imageData(for: id, maxPixelSize: pixels, expectedLibraryID: libraryID)
                return await Task.detached(priority: .userInitiated) {
                    if let file {
                        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: file, options: .atomic)
                    }
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                }.value
            }
            pending[key] = task
        }
        defer { pending[key] = nil }
        let decoded = try await task.value
        if let image = cached(source: source, pixels: pixels) { return image }
        guard let decoded else { return nil }
        let image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
        images.setObject(image, forKey: key as NSString, cost: decoded.bytesPerRow * decoded.height)
        return image
    }
}

/// How a filled photo is cut when its subject is known: square cards keep room around the bird, a wide banner keeps
/// the whole bird where it can.
enum PhotoFocus {
    /// `cover` is the home page's wide photo: like a banner, with the bird right of centre so text fits on the left.
    /// `original` is a square card cut on an original, around the bird found near where the identification desk read it:
    /// the bird takes about half of the card.
    /// `whole` is a large photo shown as it was taken, cut only where its frame has another shape, and then around the bird.
    case card, banner, cover, original, whole
    /// How much larger than the subject the cut is, before the photo's own edges limit it.
    var margin: CGFloat { switch self { case .card: 2.2; case .banner: 1.3; case .cover: 1.6; case .original: 2; case .whole: 100 } }
    /// Where across the cut the bird's middle sits.
    var across: CGFloat { self == .cover ? 0.62 : 0.5 }
    var wide: Bool { self != .card && self != .original }
}

/// Where the main subject of each finished photo is, as a fraction of the picture, found once and kept on disk.
/// Keys are "library folder/library ID/photo ID-content". The file belongs to the app that wrote it (the test build keeps its own),
/// holds at most `limit` photos (the least recently used go first) and forgets libraries whose folder is gone. Writes are
/// gathered for a moment and made off the main actor, so a page of new photos is one write, not one per photo.
@MainActor enum PhotoSubjectCache {
    struct Entry: Equatable, Sendable {
        var rect: CGRect?
        /// Seconds since 1970 when it was found or last used.
        var used: Double
    }
    nonisolated static let limit = 5000
    private static var memory: [String: Entry] = [:]
    private static var pending: [String: Task<CGRect?, Never>] = [:]
    private static var loaded = false
    private static var saving: Task<Void, Never>?
    /// In a folder named after the app, so the test build and test runs never fill the everyday app's file. (Earlier builds
    /// all shared Caches/NatureAtlasStudio/PhotoSubjects.json; it is no longer read, and subjects are found again as needed.)
    nonisolated static func url(bundle: String? = Bundle.main.bundleIdentifier) -> URL {
        AtlasCaches.root.appendingPathComponent((bundle ?? "org.natureatlasstudio.mac") + "/PhotoSubjects.json")
    }
    struct Saved: Codable, Equatable, Sendable {
        let rect: [Double]?
        /// Absent in files written before the limit; such entries count as the oldest.
        var used: Double?
    }

    static func subject(_ key: String, image: CGImage) async -> CGRect? {
        if !loaded { load() }
        if let known = memory[key] { memory[key]?.used = Date().timeIntervalSince1970; return known.rect }
        if let task = pending[key] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> CGRect? in
            guard let found = BirdIdentifier.mainSubject(in: image) else { return nil }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            return CGRect(x: found.minX / w, y: found.minY / h, width: found.width / w, height: found.height / h)
        }
        pending[key] = task
        let value = await task.value
        pending[key] = nil; memory[key] = Entry(rect: value, used: Date().timeIntervalSince1970)
        scheduleSave()
        return value
    }

    /// What is kept: entries of libraries whose folder still exists, the most recently used `limit` of them.
    nonisolated static func kept(_ entries: [String: Entry], limit: Int = limit, exists: (String) -> Bool) -> [String: Entry] {
        var alive: [String: Bool] = [:]
        let present = entries.filter { key, _ in
            let root = library(of: key)
            if let known = alive[root] { return known }
            let found = exists(root); alive[root] = found; return found
        }
        guard present.count > limit else { return present }
        return Dictionary(uniqueKeysWithValues: present.sorted { ($0.value.used, $0.key) > ($1.value.used, $1.key) }.prefix(limit).map { ($0.key, $0.value) })
    }
    /// The library folder in a key: everything before its last two parts (the library ID and the photo ID).
    nonisolated static func library(of key: String) -> String {
        var parts = key.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count > 2 { parts.removeLast(2) }
        return parts.joined(separator: "/")
    }
    nonisolated static func decode(_ data: Data) -> [String: Entry] {
        guard let saved = try? JSONDecoder().decode([String: Saved].self, from: data) else { return [:] }
        return saved.mapValues { value in
            Entry(rect: value.rect.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }, used: value.used ?? 0)
        }
    }
    nonisolated static func encode(_ entries: [String: Entry]) -> Data? {
        try? JSONEncoder().encode(entries.mapValues { Saved(rect: $0.rect.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }, used: $0.used) })
    }

    private static func load() {
        loaded = true
        guard let data = try? Data(contentsOf: url()) else { return }
        let read = decode(data)
        memory = kept(read) { FileManager.default.fileExists(atPath: $0) }
        if memory.count != read.count { scheduleSave() }
    }
    private static func scheduleSave() {
        guard saving == nil else { return }
        saving = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let entries = kept(memory) { FileManager.default.fileExists(atPath: $0) }
            memory = entries; saving = nil
            let file = url()
            await Task.detached(priority: .utility) {
                guard let data = encode(entries) else { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }.value
        }
    }
    /// The cut of a picture of `size` with the given aspect that frames `subject` (fractions), clamped to the picture.
    /// It never zooms past a third of the plain fill cut, so a distant bird stays sharp enough.
    nonisolated static func crop(_ subject: CGRect, size: CGSize, aspect: CGFloat, focus: PhotoFocus) -> CGRect {
        let s = CGRect(x: subject.minX * size.width, y: subject.minY * size.height, width: subject.width * size.width, height: subject.height * size.height)
        let fillWidth = min(size.width, size.height * aspect)
        var width = s.width * focus.margin, height = s.height * focus.margin
        if width / max(height, 1) < aspect { width = height * aspect } else { height = width / aspect }
        // Wide cuts zoom less: a strip of a photo enlarged three times across a whole page turns soft.
        width = min(max(width, fillWidth / (focus.wide ? 1.6 : 3)), fillWidth); height = width / aspect
        // A bird's head is usually in the upper part of its outline; when a tall bird cannot fit a wide banner,
        // the cut starts just above it so the head stays and the legs give way.
        var top = (focus.wide ? s.minY + s.height * 0.42 : s.midY) - height / 2
        if focus.wide, s.height > height { top = s.minY - height * 0.08 }
        let x = min(max(s.midX - width * focus.across, 0), size.width - width), y = min(max(top, 0), size.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

struct StoredPhotoImage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var contents = PhotoContents.shared
    let photoID: UUID
    var large = false
    var fill = false
    var targetPixelSize: Int? = nil
    /// With `fill`, cut around the photo's main subject instead of its centre.
    var focus: PhotoFocus? = nil
    /// With `fill`, the part a person chose, in place of `focus`; not used once the photo has another shape.
    var crop: CoverCrop? = nil
    /// The photo is on screen as it will stay, or could not be read.
    var shown: (() -> Void)? = nil
    /// Its file cannot be read now, most often because its disk is not connected.
    var unreadable: (() -> Void)? = nil
    /// A smaller copy at hand, for until the picture is read: the viewer was black meanwhile.
    var before: NSImage? = nil
    /// What stands where a filling picture will be until it is read, everywhere the same quiet plate.
    var plate = AtlasStyle.Palette.raised
    @State private var subject: CGRect?
    @State private var subjectSource: String?
    /// The bitmap itself, not an NSImage: drawn from an NSImage, every redraw asked it for a bitmap again (about a tenth
    /// of the main thread's time while a page of photos scrolled).
    @State private var image: CGImage?
    @State private var failed = false
    @State private var displayedSource: String?
    private static func library(_ model: AppModel) -> String { "\(model.snapshot?.root.path ?? "")/\(model.snapshot?.manifest.libraryID.uuidString ?? "unavailable")" }
    private var sourceKey: String { "\(Self.library(model))/\(contents.key(photoID))" }
    private func subjectKey(_ content: String) -> String { "\(Self.library(model))/\(photoID)-\(content)" }
    private var pixelSize: Int { PhotoThumbnailResolution.bucket(for: Int(Double(targetPixelSize ?? (large ? 2400 : 640)) / (crop.map { min(1, max(0.3, max($0.width, $0.height) * 1.5)) } ?? 1))) }
    /// Where the main subject of a photo is, as on its cards: looked for once and kept.
    static func subject(_ id: UUID, in image: CGImage, model: AppModel) async -> CGRect? {
        let source = "\(library(model))/\(PhotoContents.shared.key(id))"
        return await PhotoSubjectCache.subject("\(library(model))/\(id)-\(await PhotoImageCache.content(source: source, model: model, id: id))", image: image)
    }
    /// A photo's picture for something that draws it itself, from the same caches; nil when its file cannot be read now.
    static func picture(_ id: UUID, pixels: Int, model: AppModel) async -> CGImage? {
        guard let libraryID = model.snapshot?.manifest.libraryID else { return nil }
        let source = "\(library(model))/\(PhotoContents.shared.key(id))"
        return try? await PhotoImageCache.load(source: source, pixels: PhotoThumbnailResolution.bucket(for: pixels), model: model, id: id, libraryID: libraryID)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    /// The picture a square shows of a photo, while it is still in memory.
    static func kept(_ id: UUID, side: Int, model: AppModel) -> NSImage? {
        PhotoImageCache.cached(source: "\(library(model))/\(PhotoContents.shared.key(id))", pixels: PhotoThumbnailResolution.bucket(for: side))
    }
    /// Counts the tries: one more when a disk was connected and the picture is still missing.
    @State private var tries = 0
    private var requestKey: String { "\(sourceKey)/\(pixelSize)/\(tries)" }
    private func keptKey(_ pixels: Int) -> String { "\(sourceKey)/\(pixels)/\(focus.map { "\($0)" } ?? "")" }
    /// What was shown of the photo before, else the same in another size until this one is read: on a card's way to its page there was a bare plate.
    private var atHand: ShownPictures.Picture? {
        if let own = ShownPictures.picture(keptKey(pixelSize)) { return own }
        return fill ? PhotoThumbnailResolution.tiers.reversed().lazy.compactMap { ShownPictures.picture(keptKey($0)) }.first : nil
    }
    /// Only what fills a frame: cards and banners come and go with their page, the viewer's picture does not.
    private func keep() { if fill, let image, displayedSource == sourceKey { ShownPictures.keep(image, subject: subjectSource == sourceKey ? subject : nil, as: keptKey(pixelSize)) } }

    var body: some View {
        let kept = displayedSource == sourceKey ? nil : atHand
        return Group {
            if let image = kept?.image ?? (displayedSource == sourceKey ? image : nil) {
                if fill, let crop, crop.fits(CGSize(width: image.width, height: image.height)) {
                    ChosenCutImage(image: image, crop: crop)
                } else if fill, let focus, let subject = kept?.subject ?? (subjectSource == sourceKey ? subject : nil) {
                    SubjectCutImage(image: image, subject: subject, focus: focus)
                } else if fill {
                    GeometryReader { geometry in
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    }
                } else { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            } else if fill {
                // It keeps its place: with words in it instead, a banner shrank to one line and lost what stood on it.
                plate.overlay { if failed { AtlasIcon(symbol: "photo.badge.exclamationmark", size: 18).foregroundStyle(AtlasStyle.Palette.faint) } }
            } else if failed {
                VStack(spacing: 10) {
                    AtlasIcon(symbol: "photo.badge.exclamationmark", size: 28).foregroundStyle(AtlasStyle.Palette.faint)
                    Text(L("照片无法读取，所在磁盘可能未连接。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let before { Image(nsImage: before).resizable().scaledToFit()
            } else { ProgressView().controlSize(.small) }
        }
        .onChange(of: contents.disks) { _, _ in if failed { tries += 1 } }
        .task(id: requestKey) {
            defer { if !Task.isCancelled { keep(); shown?() } }
            guard let libraryID = model.snapshot?.manifest.libraryID else { return }
            let source = sourceKey, pixels = pixelSize
            if let cached = PhotoImageCache.cached(source: source, pixels: pixels), let cg = cached.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                image = cg; displayedSource = source; failed = false
                if focus != nil, subjectSource != source {
                    let found = await PhotoSubjectCache.subject(subjectKey(await PhotoImageCache.content(source: source, model: model, id: photoID)), image: cg)
                    if source == sourceKey { subject = found; subjectSource = source }
                }
                return
            }
            if displayedSource != source { image = nil }
            do {
                // Keep the existing bitmap during a pinch; only upgrade after movement settles briefly.
                if image != nil { try await Task.sleep(for: .milliseconds(100)) }
                try Task.checkCancellation()
                let decoded = try await PhotoImageCache.load(source: source, pixels: pixels, model: model, id: photoID, libraryID: libraryID)
                guard !Task.isCancelled, source == sourceKey else { return }
                guard let decoded, let cg = decoded.cgImage(forProposedRect: nil, context: nil, hints: nil) else { failed = true; unreadable?(); return }
                image = cg; displayedSource = source; failed = false
                if focus != nil, subjectSource != source {
                    let found = await PhotoSubjectCache.subject(subjectKey(await PhotoImageCache.content(source: source, model: model, id: photoID)), image: cg)
                    guard source == sourceKey else { return }
                    subject = found; subjectSource = source
                }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { failed = true; unreadable?() } }
        }
        .accessibilityHidden(true)
    }
}

/// A picture filling its frame, cut around its subject (fractions of the picture) as `PhotoSubjectCache.crop` says.
struct SubjectCutImage: View {
    let image: CGImage
    let subject: CGRect
    let focus: PhotoFocus
    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: image.width, height: image.height), box = geometry.size
            let cut = PhotoSubjectCache.crop(subject, size: size, aspect: box.width / max(box.height, 1), focus: focus)
            let scale = box.width / max(cut.width, 1)
            Image(decorative: image, scale: 1).resizable()
                .frame(width: size.width * scale, height: size.height * scale)
                .offset(x: -cut.minX * scale, y: -cut.minY * scale)
                // What is clipped away would still take the clicks of what lies beside the box.
                .frame(width: box.width, height: box.height, alignment: .topLeading).clipped().allowsHitTesting(false)
        }
    }
}

/// A picture cut as a person chose it. `part`: which part of the whole picture `image` is (all of it, unless only the
/// surroundings of the choice were decoded).
struct ChosenCutImage: View {
    let image: CGImage
    let crop: CoverCrop
    var part = CGRect(x: 0, y: 0, width: 1, height: 1)
    var body: some View {
        EnlargedImage(image: image) { box in
            let whole = CGSize(width: 1000 * crop.aspect, height: 1000)
            let cut = crop.cut(whole, aspect: box.width / max(box.height, 1)), scale = box.width / max(cut.width, 1)
            return CGRect(x: (part.minX * whole.width - cut.minX) * scale, y: (part.minY * whole.height - cut.minY) * scale, width: part.width * whole.width * scale, height: part.height * whole.height * scale)
        }
    }
}

/// A picture drawn larger than the box it is seen in. Drawn, not laid out: a view twelve times as large as its box, though
/// clipped, took every click and scroll of the window around it (封面和裁切 answered to nothing but 取消 and 保存), and its
/// layer took hundreds of megabytes.
struct EnlargedImage: View {
    let image: CGImage
    /// Where the whole picture lies, given the box.
    let place: (CGSize) -> CGRect
    var body: some View {
        Canvas { context, size in context.draw(Image(decorative: image, scale: 1).interpolation(.high), in: place(size)) }.allowsHitTesting(false)
    }
}
extension CoverCrop {
    /// The choice with room around it for a box that many times wider or higher, for decoding only that much of a large picture.
    func surroundings(_ room: Double = 1.8) -> CGRect {
        let wide = min(1, width * room), high = min(1, height * room)
        return CGRect(x: min(max(x + width / 2 - wide / 2, 0), 1 - wide), y: min(max(y + height / 2 - high / 2, 0), 1 - high), width: wide, height: high)
    }
}

/// A species' confirmed original standing in for a photo it has no finished one of: the preview inside the RAW, cut
/// around the bird like a work, kept in Caches by `OriginalThumbnails`. Quiet grey until it is read, and when the file
/// cannot be read (its drive away). Says 原片 (`OriginalMark`) at its lower left.
struct OriginalCoverImage: View {
    @EnvironmentObject private var model: AppModel
    let cover: OriginalCover
    var pixels = 1024
    var focus: PhotoFocus = .original
    /// Says 原片 on it; a page that says so in words goes without.
    var isMarked = true
    @State private var image: CGImage?
    @State private var subject: CGRect?
    @State private var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var key: String { "\(cover.url.path)|\(pixels)|\(cover.crop.map { "\($0)" } ?? cover.around.map { "\($0)" } ?? "")" }
    private var keptKey: String { "original|\(key)|\(focus)" }
    var body: some View {
        // What another view showed of it just now stands there at once: a card faded in anew as it set off for its page, and again on the way back.
        let now = shown == key ? image.map { (image: $0, subject: subject) } : ShownPictures.picture(keptKey).map { (image: $0.image, subject: $0.subject) }
        AtlasStyle.Palette.raised
            .overlay {
                if let (image, subject) = now {
                    Group {
                        if let crop = cover.crop { ChosenCutImage(image: image, crop: crop, part: crop.surroundings()) }
                        else if let subject { SubjectCutImage(image: image, subject: subject, focus: focus) }
                        else { GeometryReader { box in Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: box.size.width, height: box.size.height).clipped() } }
                    }
                    .transition(.opacity)
                }
            }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: now != nil)
            .overlay(alignment: .bottomLeading) { if isMarked { OriginalMark() } }
            .task(id: key) {
                let wanted = key
                if let crop = cover.crop {
                    guard let found = await OriginalThumbnails.shared.image(cover.url, region: nil, part: crop.surroundings(), side: pixels), let cg = found.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          !Task.isCancelled, wanted == key else { return }
                    image = cg; subject = nil; shown = wanted; ShownPictures.keep(cg, as: keptKey); return
                }
                guard let found = await OriginalThumbnails.shared.image(cover.url, region: cover.around, side: pixels),
                      let cg = found.cgImage(forProposedRect: nil, context: nil, hints: nil), !Task.isCancelled else { return }
                // The bird the identification desk found; without one, the picture's main subject as for works.
                let library = "\(model.snapshot?.root.path ?? "")/\(model.snapshot?.manifest.libraryID.uuidString ?? "unavailable")"
                let rect: CGRect?
                if let known = cover.subjectInside { rect = known } else { rect = await PhotoSubjectCache.subject(library + "/original-\(cover.originalID.uuidString)", image: cg) }
                guard !Task.isCancelled, wanted == key else { return }
                image = cg; subject = rect; shown = wanted; ShownPictures.keep(cg, subject: rect, as: keptKey)
            }
            .accessibilityHidden(true)
    }
}

/// The mark on a picture that is an original, not a finished photo. In a word: a strip of film stood for it, which is a
/// video's sign everywhere else.
struct OriginalMark: View {
    var body: some View {
        AtlasPhotoTag { Text(L("原片", as: "tag")) }.accessibilityElement(children: .ignore).accessibilityLabel(L("只有原片，尚无成片"))
    }
}
