import AppKit
import NatureAtlasCore
import ImageIO
import SwiftUI

/// A few pixel-size tiers keep continuous layout changes independent of image decoding.
enum PhotoThumbnailResolution {
    static let tiers = [640, 1024, 1536, 2400]
    static func bucket(for pixels: Int) -> Int {
        tiers.first { $0 >= pixels } ?? tiers.last!
    }
}

@MainActor private enum PhotoImageCache {
    static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 128 * 1024 * 1024; cache.countLimit = 180
        return cache
    }()
    static var pending: [String: Task<CGImage?, Error>] = [:]

    static func cached(source: String, pixels: Int) -> NSImage? {
        for tier in PhotoThumbnailResolution.tiers where tier >= pixels {
            if let image = images.object(forKey: "\(source)/\(tier)" as NSString) { return image }
        }
        return nil
    }

    /// Only Caches is written; the library and its backups are untouched. A photo's file never changes under its ID.
    private static func diskFile(libraryID: UUID, id: UUID, pixels: Int) -> URL {
        let bundle = Bundle.main.bundleIdentifier ?? "org.natureatlasstudio.mac"
        return AtlasCaches.root
            .appendingPathComponent(bundle + "/PhotoThumbnails/" + libraryID.uuidString + "/" + id.uuidString + "-\(pixels).jpg")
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
                let file = pixels > 640 ? diskFile(libraryID: libraryID, id: id, pixels: pixels) : nil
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
    case card, banner, cover, original
    /// How much larger than the subject the cut is, before the photo's own edges limit it.
    var margin: CGFloat { switch self { case .card: 2.2; case .banner: 1.3; case .cover: 1.6; case .original: 2 } }
    /// Where across the cut the bird's middle sits.
    var across: CGFloat { self == .cover ? 0.62 : 0.5 }
    var wide: Bool { self != .card && self != .original }
}

/// Where the main subject of each finished photo is, as a fraction of the picture, found once and kept on disk.
/// Keys are "library folder/library ID/photo ID". The file belongs to the app that wrote it (the test build keeps its own),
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
    static func crop(_ subject: CGRect, size: CGSize, aspect: CGFloat, focus: PhotoFocus) -> CGRect {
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
    let photoID: UUID
    var large = false
    var fill = false
    var targetPixelSize: Int? = nil
    /// With `fill`, cut around the photo's main subject instead of its centre.
    var focus: PhotoFocus? = nil
    /// The photo is on screen as it will stay, or could not be read.
    var shown: (() -> Void)? = nil
    @State private var subject: CGRect?
    @State private var subjectSource: String?
    /// The bitmap itself, not an NSImage: drawn from an NSImage, every redraw asked it for a bitmap again (about a tenth
    /// of the main thread's time while a page of photos scrolled).
    @State private var image: CGImage?
    @State private var error: String?
    @State private var displayedSource: String?
    private var sourceKey: String { "\(model.snapshot?.root.path ?? "")/\(model.snapshot?.manifest.libraryID.uuidString ?? "unavailable")/\(photoID)" }
    private var pixelSize: Int { PhotoThumbnailResolution.bucket(for: targetPixelSize ?? (large ? 2400 : 640)) }
    private var requestKey: String { "\(sourceKey)/\(pixelSize)" }

    var body: some View {
        Group {
            if let image, displayedSource == sourceKey {
                if fill, let focus, let subject, subjectSource == sourceKey {
                    SubjectCutImage(image: image, subject: subject, focus: focus)
                } else if fill {
                    GeometryReader { geometry in
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    }
                } else { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            } else if let error {
                Label(error, atlasIcon: "photo.badge.exclamationmark").font(.caption).foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: requestKey) {
            defer { if !Task.isCancelled { shown?() } }
            guard let libraryID = model.snapshot?.manifest.libraryID else { return }
            let source = sourceKey, pixels = pixelSize
            if let cached = PhotoImageCache.cached(source: source, pixels: pixels), let cg = cached.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                image = cg; displayedSource = source; error = nil
                if focus != nil, subjectSource != source {
                    let found = await PhotoSubjectCache.subject(source, image: cg)
                    if source == sourceKey { subject = found; subjectSource = source }
                }
                return
            }
            if displayedSource != source { image = nil; error = nil }
            do {
                // Keep the existing bitmap during a pinch; only upgrade after movement settles briefly.
                if image != nil { try await Task.sleep(for: .milliseconds(100)) }
                try Task.checkCancellation()
                let decoded = try await PhotoImageCache.load(source: source, pixels: pixels, model: model, id: photoID, libraryID: libraryID)
                guard !Task.isCancelled, source == sourceKey else { return }
                guard let decoded, let cg = decoded.cgImage(forProposedRect: nil, context: nil, hints: nil) else { error = "图片无法读取，请检查资料库文件。"; return }
                image = cg; displayedSource = source; error = nil
                if focus != nil, subjectSource != source {
                    let found = await PhotoSubjectCache.subject(source, image: cg)
                    guard source == sourceKey else { return }
                    subject = found; subjectSource = source
                }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = "图片无法读取，请检查资料库文件。" } }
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
                .frame(width: box.width, height: box.height, alignment: .topLeading).clipped()
        }
    }
}

/// A species' confirmed original standing in for a photo it has no finished one of: the preview inside the RAW, cut
/// around the bird like a work, kept in Caches by `OriginalThumbnails`. Quiet grey until it is read, and when the file
/// cannot be read (its drive away). Carries the film mark (`OriginalMark`) bottom left.
struct OriginalCoverImage: View {
    @EnvironmentObject private var model: AppModel
    let cover: OriginalCover
    var pixels = 1024
    var focus: PhotoFocus = .original
    @State private var image: CGImage?
    @State private var subject: CGRect?
    @State private var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var key: String { "\(cover.url.path)|\(pixels)|\(cover.around.map { "\($0)" } ?? "")" }
    var body: some View {
        AtlasStyle.Palette.raised
            .overlay {
                if let image, shown == key {
                    Group {
                        if let subject { SubjectCutImage(image: image, subject: subject, focus: focus) }
                        else { GeometryReader { box in Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: box.size.width, height: box.size.height).clipped() } }
                    }
                    .transition(.opacity)
                }
            }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: shown == key)
            .overlay(alignment: .bottomLeading) { OriginalMark().padding(6) }
            .task(id: key) {
                let wanted = key
                guard let found = await OriginalThumbnails.shared.image(cover.url, region: cover.around, side: pixels),
                      let cg = found.cgImage(forProposedRect: nil, context: nil, hints: nil), !Task.isCancelled else { return }
                // The bird the identification desk found; without one, the picture's main subject as for works.
                let library = "\(model.snapshot?.root.path ?? "")/\(model.snapshot?.manifest.libraryID.uuidString ?? "unavailable")"
                let rect: CGRect?
                if let known = cover.subjectInside { rect = known } else { rect = await PhotoSubjectCache.subject(library + "/original-\(cover.originalID.uuidString)", image: cg) }
                guard !Task.isCancelled, wanted == key else { return }
                image = cg; subject = rect; shown = wanted
            }
            .accessibilityHidden(true)
    }
}

/// The mark on a picture that is an original, not a finished photo: Lucide film (the negative, not yet printed) in a
/// small dark circle; its tooltip says so.
struct OriginalMark: View {
    var body: some View {
        AtlasIcon(symbol: "film", size: 11).foregroundStyle(.white)
            .frame(width: 20, height: 20).background(.black.opacity(0.55), in: .circle)
            .help("只有原片，尚无成片")
            .accessibilityLabel("只有原片，尚无成片")
    }
}
