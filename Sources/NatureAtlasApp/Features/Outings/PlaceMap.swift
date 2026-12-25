import CryptoKit
import MapKit
import NatureAtlasCore
import SwiftUI

/// The banner of an outing without a photo: Apple's map around the place, its colours brought down to three tenths, so
/// that the blue dot and the white title are what stands out (the user's choice, 2026-12-25). Fetching it takes a second
/// or two the first time; until it is there, without a network, for a place out at sea, or for an outing without
/// coordinates, the drawn map (`PlaceBackdrop`) stands in its place.
struct PlaceMapBanner: View {
    let outing: Outing
    let drawn: PlaceBackdrop
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The map fetched while this banner was on show; one kept from before is there from the first frame.
    @State private var fetched: (key: PlaceMapKey, picture: CGImage)?

    var body: some View {
        let key = PlaceMapKey(outing, dark: scheme == .dark)
        let picture = key.flatMap { key in fetched?.key == key ? fetched?.picture : PlaceMaps.shared.kept(key) }
        ZStack {
            // Stays under a map that has just come, which fades in over it.
            if picture == nil || fetched?.key == key { drawn }
            if let picture { PlaceMapPicture(picture: picture).transition(.opacity) }
        }
        .task(id: key) {
            guard let key, PlaceMaps.shared.kept(key) == nil else { return }
            // Outings gone past with the arrow keys ask for nothing.
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil, let picture = await PlaceMaps.shared.fetch(key), !Task.isCancelled else { return }
            withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) { fetched = (key, picture) }
        }
        // For the banner's white words. A light map is dark enough by the date line, half way down with a long title.
        .overlay {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(scheme == .dark ? 0.36 : 0.62), location: 0.5), .init(color: .black.opacity(scheme == .dark ? 0.72 : 0.8), location: 1)],
                           startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }
}

/// The fetched map at its own size in a banner of any size, so its words stay as large: the place keeps to the same spot,
/// right of the title, and a wider or taller banner shows more around it.
struct PlaceMapPicture: View {
    let picture: CGImage
    var body: some View {
        GeometryReader { proxy in
            let banner = proxy.size, frame = PlaceMapFrame.frame(in: banner)
            Image(decorative: picture, scale: 1).resizable().interpolation(.high).frame(width: frame.width, height: frame.height)
                .saturation(0.3).offset(x: frame.minX, y: frame.minY)
            Circle().fill(AtlasStyle.Palette.blue).overlay { Circle().strokeBorder(.white, lineWidth: 2) }.frame(width: 13, height: 13)
                .position(x: banner.width * PlaceMapFrame.place.x, y: banner.height * PlaceMapFrame.place.y)
        }
    }
}

enum PlaceMapFrame {
    /// As fetched, in points: as tall as the tallest banner and wider than most; a wider one enlarges it a little.
    static let size = CGSize(width: 1600, height: 360)
    /// Where the place is, in the map as in the banner.
    static let place = CGPoint(x: 0.7, y: 0.45)
    /// The ground one point covers: a banner of 250 is 5.5 km high, a walk with the streets and the water around it.
    static let metres = 22.0
    static func frame(in banner: CGSize) -> CGRect {
        let scale = max(1, banner.width / size.width, banner.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: place.x * (banner.width - width), y: place.y * (banner.height - height), width: width, height: height)
    }
    static func ground(latitude: Double, longitude: Double) -> MKMapRect {
        let point = MKMapPoint(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)), unit = MKMapPointsPerMeterAtLatitude(latitude) * metres
        return MKMapRect(x: point.x - place.x * size.width * unit, y: point.y - place.y * size.height * unit, width: size.width * unit, height: size.height * unit)
    }
}

/// One map: the place, the appearance, and the language its words are in.
struct PlaceMapKey: Hashable {
    let latitude, longitude: Double
    let dark: Bool
    let language: String
    init?(_ outing: Outing, dark: Bool, language: String = InterfaceLanguage.current.rawValue) {
        guard let latitude = outing.latitude, let longitude = outing.longitude, abs(latitude) < 85, abs(longitude) <= 180 else { return nil }
        // About ten metres: lists of one place may differ in the last figures.
        self.latitude = (latitude * 10_000).rounded() / 10_000; self.longitude = (longitude * 10_000).rounded() / 10_000
        self.dark = dark; self.language = language
    }
    var name: String {
        SHA256.hash(data: Data("1|\(latitude)|\(longitude)|\(dark)|\(language)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Apple's maps fetched for banners, kept for a while in Caches so that a place opened again shows at once.
@MainActor final class PlaceMaps {
    static let shared = PlaceMaps()
    private let memory = NSCache<NSString, CGImage>()
    /// Looked for on disk and not found, or nothing but sea: not looked for again at every redraw.
    private var absent: Set<PlaceMapKey> = [], sea: Set<PlaceMapKey> = []
    private var fetching: [PlaceMapKey: Task<CGImage?, Never>] = [:]
    private let folder: URL
    init(folder: URL? = nil) {
        self.folder = folder ?? AtlasCaches.root.appendingPathComponent((Bundle.main.bundleIdentifier ?? "org.natureatlasstudio.mac") + "/PlaceMaps", isDirectory: true)
        memory.countLimit = 6
    }
    private func file(_ key: PlaceMapKey, sea: Bool = false) -> URL { folder.appendingPathComponent(key.name + (sea ? ".sea" : ".jpg")) }

    /// The map if it has been fetched before.
    func kept(_ key: PlaceMapKey) -> CGImage? {
        if let hit = memory.object(forKey: key.name as NSString) { return hit }
        guard !absent.contains(key), !sea.contains(key) else { return nil }
        guard let source = CGImageSourceCreateWithURL(file(key) as CFURL, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            if FileManager.default.fileExists(atPath: file(key, sea: true).path) { sea.insert(key) } else { absent.insert(key) }
            return nil
        }
        memory.setObject(picture, forKey: key.name as NSString)
        return picture
    }
    /// Asks Apple for it. Nil without a network, and where there is nothing but sea: the drawn map says more there.
    func fetch(_ key: PlaceMapKey) async -> CGImage? {
        guard !sea.contains(key) else { return nil }
        if let running = fetching[key] { return await running.value }
        let task = Task { await Self.snapshot(key) }
        fetching[key] = task
        let picture = await task.value
        fetching[key] = nil
        guard let picture else { return nil }
        absent.remove(key)
        guard !Self.isSea(picture) else { sea.insert(key); store(nil, key); return nil }
        memory.setObject(picture, forKey: key.name as NSString)
        store(picture, key)
        return picture
    }
    private static func snapshot(_ key: PlaceMapKey) async -> CGImage? {
        let options = MKMapSnapshotter.Options()
        options.size = PlaceMapFrame.size
        options.mapRect = PlaceMapFrame.ground(latitude: key.latitude, longitude: key.longitude)
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = style
        options.appearance = NSAppearance(named: key.dark ? .darkAqua : .aqua)
        guard let shot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        return shot.image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 2)])
    }

    /// Whether the map shows nothing but water, which Apple draws in blue in both appearances; land is grey, white or green.
    static func isSea(_ picture: CGImage) -> Bool {
        let width = 160, height = 36
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height)); return true
        }
        guard drawn else { return false }
        let land = stride(from: 0, to: pixels.count, by: 4).count { Int(pixels[$0 + 2]) - Int(pixels[$0]) < 38 }
        // A name written on the sea and the thin lines of its depths are not land.
        return land < width * height / 100
    }

    private func store(_ picture: CGImage?, _ key: PlaceMapKey) {
        let file = file(key, sea: picture == nil), folder = folder
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let picture else { try? Data().write(to: file); return }
            let temporary = folder.appendingPathComponent(UUID().uuidString + ".tmp")
            guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { try? FileManager.default.removeItem(at: temporary); return }
            try? FileManager.default.moveItem(at: temporary, to: file)
            Self.prune(folder)
        }
    }
    /// Only the latest are kept: the maps are Apple's, held to save waiting, not collected.
    nonisolated static func prune(_ folder: URL, keeping limit: Int = 200) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) { try? FileManager.default.removeItem(at: file) }
    }
}
