import AppKit
import Metal
import LinnetCore
import QuartzCore

/// A photo's colours from top to foot, which is what a strip shows of it while it is closed. Worked out once for each photo and kept on
/// disk, for there may be hundreds in a year. The file belongs to the app that wrote it, like the subjects of `PhotoSubjectCache`.
@MainActor enum HomeStripColors {
    nonisolated static let rows = 24, limit = 3000
    private static var memory: [String: [UInt8]] = [:], loaded = false, saving: Task<Void, Never>?
    nonisolated static func url(bundle: String? = Bundle.main.bundleIdentifier) -> URL { AtlasCaches.root.appendingPathComponent((bundle ?? "org.natureatlasstudio.mac") + "/HomeStripColors.json") }

    /// `rows` colours of three bytes.
    nonisolated static func read(_ image: CGImage) -> [UInt8]? {
        let across = 8; var data = [UInt8](repeating: 0, count: across * rows * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: &data, width: across, height: rows, bitsPerComponent: 8, bytesPerRow: across * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .medium; c.draw(image, in: CGRect(x: 0, y: 0, width: across, height: rows))
        return (0..<rows).flatMap { y in (0..<3).map { k in UInt8((0..<across).reduce(0) { $0 + Int(data[(y * across + $1) * 4 + k]) } / across) } }
    }
    static func open() async {
        guard !loaded else { return }
        let file = url(); let read = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:] }.value
        guard !loaded else { return }
        loaded = true; memory = read.compactMapValues { $0.count == rows * 3 ? [UInt8]($0) : nil }
    }
    static func known(_ key: String) -> [UInt8]? { memory[key] }
    static func keep(_ colors: [UInt8], as key: String) {
        if memory.count >= limit { memory = [:] }
        memory[key] = colors
        guard saving == nil else { return }
        saving = Task {
            try? await Task.sleep(for: .seconds(2)); saving = nil
            let entries = memory.mapValues { Data($0) }, file = url()
            await Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
            }.value
        }
    }
}

/// What the cover draws: the colours of all its strips and the photos of those that are open, pointed at or about to be.
@MainActor final class HomeStripPictures: ObservableObject {
    @Published private(set) var colors: MTLTexture?
    @Published private(set) var pictures: [UUID: HomeStripPicture] = [:]
    /// The colours of these photos.
    private(set) var colored: [UUID] = []
    /// Of the last cover, for coming back to the page.
    private static var kept: (key: String, colors: MTLTexture, ids: [UUID])?, recent: [(key: String, picture: HomeStripPicture)] = []
    private static let bytes = 160 * 1024 * 1024
    private var reading: Set<UUID> = []

    func colors(of strips: [HomeStrip], model: AppModel) async {
        guard let painter = HomeStripsPainter.shared, !strips.isEmpty else { return }
        let ids = strips.map(\.photo.id), key = strips.map { Self.key($0.photo) }.joined()
        if let kept = Self.kept, kept.key == key { colors = kept.colors; colored = ids; return }
        await HomeStripColors.open()
        var columns = strips.map { HomeStripColors.known(Self.key($0.photo)) }
        let plate = Self.plate
        func show() { guard let made = painter.texture(columns: columns.map { $0 ?? plate }) else { return }; colors = made; colored = ids; if columns.allSatisfy({ $0 != nil }) { Self.kept = (key, made, ids) } }
        // A cover whose photos were never read before waits a moment for them rather than change under one's eyes.
        let began = CACurrentMediaTime(); var said = columns.allSatisfy { $0 != nil }; if said { show(); return }
        for (i, strip) in strips.enumerated() where columns[i] == nil {
            guard let image = await StoredPhotoImage.picture(strip.photo.id, pixels: 160, model: model), !Task.isCancelled else { if Task.isCancelled { return }; continue }
            if let read = await Task.detached(priority: .userInitiated, operation: { HomeStripColors.read(image) }).value { columns[i] = read; HomeStripColors.keep(read, as: Self.key(strip.photo)) }
            if !said, CACurrentMediaTime() - began > 1.5 { said = true; show() }
        }
        if !Task.isCancelled { show() }
    }
    private static let plate = [UInt8](repeating: 0xC4, count: HomeStripColors.rows * 3)
    private static func key(_ photo: Photo) -> String { "\(photo.id.uuidString)-\(photo.metadata.revision)-\(PhotoContents.shared.revisions[photo.id] ?? 0)" }

    /// Reads a strip's photo at the size it opens to; false when its file cannot be read now.
    @discardableResult func read(_ strip: HomeStrip, open width: CGFloat, height: CGFloat, ratio: CGFloat, scale: CGFloat, model: AppModel) async -> Bool {
        let id = strip.photo.id, whole = height * ratio, zoom = max(1, width / max(1, whole)), pixels = CGSize(width: whole * zoom * scale, height: height * zoom * scale)
        let key = "\(Self.key(strip.photo))|\(Int(pixels.width))|\(Int(pixels.height))"
        if let at = Self.recent.firstIndex(where: { $0.key == key }) {
            let found = Self.recent.remove(at: at); Self.recent.append(found)
            if pictures[id]?.texture !== found.picture.texture { pictures[id] = HomeStripPicture(texture: found.picture.texture, blurred: found.picture.blurred, focus: found.picture.focus, since: pictures[id]?.since ?? 0) }
            return true
        }
        guard let painter = HomeStripsPainter.shared, reading.insert(id).inserted else { return true }
        defer { reading.remove(id) }
        guard let image = await StoredPhotoImage.picture(id, pixels: Int(max(pixels.width, pixels.height)), model: model) else { return false }
        let subject = await StoredPhotoImage.subject(id, in: image, model: model)
        let made = await Task.detached(priority: .userInitiated, operation: { Made(texture: painter.texture(image, pixels: pixels), blurred: painter.blurred(image, pixels: pixels)) }).value
        guard let texture = made.texture, let blurred = made.blurred else { return false }
        let picture = HomeStripPicture(texture: texture, blurred: blurred, focus: subject.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 0.5, y: 0.46), since: pictures[id]?.since ?? CACurrentMediaTime())
        Self.recent.append((key, picture))
        var sum = Self.recent.reduce(0) { $0 + $1.picture.texture.allocatedSize }
        while sum > Self.bytes, Self.recent.count > 6 { sum -= Self.recent.removeFirst().picture.texture.allocatedSize }
        pictures[id] = picture; return true
    }
    private struct Made: @unchecked Sendable { let texture, blurred: MTLTexture? }
    /// Lets go of what neither stands open nor soon will.
    func keep(_ ids: Set<UUID>) { if pictures.keys.contains(where: { !ids.contains($0) }) { pictures = pictures.filter { ids.contains($0.key) } } }
}
