import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO
import Vision

public struct BirdIdentification: Equatable, Sendable {
    /// Where the bird was looked for, in pixels of `imageSize`, top-left origin.
    public let region: CGRect
    public let imageSize: CGSize
    public let presence: BirdPresence
    public let candidates: [BirdCandidate]
    public let birdConfidence: Double
    var visibility: Double { 0.3 + 0.7 * min(1, birdConfidence * 2) }
}

public struct BirdScore: Codable, Equatable, Sendable {
    public let index: Int
    public let value: Float
}

/// What the model saw in one searched area, before any outing or region is considered.
public struct BirdAreaReading: Codable, Equatable, Sendable {
    public let region: CGRect
    public let evidence: BirdSubjectEvidence
    public let scores: [BirdScore]
}

public struct BirdPhotoReading: Codable, Equatable, Sendable {
    public let imageSize: CGSize
    public let areas: [BirdAreaReading]
    /// Set when a person said where to look. Absent in readings the search made by itself.
    public let pointed: Bool?
    public var isPointed: Bool { pointed == true }
    public init(imageSize: CGSize, areas: [BirdAreaReading], pointed: Bool? = nil) { self.imageSize = imageSize; self.areas = areas; self.pointed = pointed }

    public func resolve(labels: [BirdSpeciesLabel], region: BirdRegion? = nil, outing: Set<String> = []) -> BirdIdentification? {
        areas.map { area -> BirdIdentification in
            let candidates = BirdCandidateRanker.rank(scores: area.scores, labels: labels, region: region, outing: outing)
            return BirdIdentification(region: area.region, imageSize: imageSize,
                presence: BirdCandidateRanker.presence(area.evidence, topScore: candidates.first?.score ?? 0),
                candidates: candidates, birdConfidence: area.evidence.birdConfidence)
        }.max { ($0.candidates.first?.weight ?? 0) * (0.5 + 0.5 * min(1, $0.birdConfidence * 2)) < ($1.candidates.first?.weight ?? 0) * (0.5 + 0.5 * min(1, $1.birdConfidence * 2)) }
    }
}

/// Runs entirely on this Mac. Reads photos only, and returns suggestions that a person still has to confirm.
public actor BirdIdentifier {
    public nonisolated let package: BirdModelPackage
    private let model: MLModel
    private static let side = 384
    private static let otherAnimals = ["insect", "arthropods", "butterfly", "dragonfly", "bee", "spider", "arachnid", "reptile",
                                       "snake", "lizard", "amphibian", "frog", "mammal", "fish"]

    public init(package: BirdModelPackage) throws {
        let configuration = MLModelConfiguration()
        // GPU results stay closest to the published weights; see the conversion check.
        configuration.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: package.modelURL, configuration: configuration)
        self.package = package
    }

    public func identify(_ url: URL, region: BirdRegion? = nil, outing: Set<String> = []) throws -> BirdIdentification {
        guard let image = Self.load(url) else { throw BirdModelError.unreadableImage }
        return try identify(image, focus: NikonFocusReader.read(url), region: region, outing: outing)
    }

    public func identify(_ image: CGImage, focus: CameraFocusArea? = nil, region: BirdRegion? = nil,
                         outing: Set<String> = []) throws -> BirdIdentification {
        guard let result = try read(image, focus: focus).resolve(labels: package.labels, region: region, outing: outing) else { throw BirdModelError.unreadableImage }
        return result
    }

    public func read(_ url: URL) throws -> BirdPhotoReading {
        guard let image = Self.load(url) else { throw BirdModelError.unreadableImage }
        return try read(image, focus: NikonFocusReader.read(url))
    }

    public func read(_ image: CGImage, focus: CameraFocusArea? = nil) throws -> BirdPhotoReading {
        let size = CGSize(width: image.width, height: image.height)
        return try read(image, areas: Self.searchAreas(subjects: Self.subjects(in: image), focus: focus, size: size), pointed: nil)
    }

    /// Reads only the place a person is looking at.
    public func read(_ url: URL, within place: CGRect) throws -> BirdPhotoReading {
        guard let image = Self.load(url) else { throw BirdModelError.unreadableImage }
        return try read(image, within: place)
    }

    public func read(_ image: CGImage, within place: CGRect) throws -> BirdPhotoReading {
        let view = place.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard view.width >= 16, view.height >= 16, let part = image.cropping(to: view) else { throw BirdModelError.unreadableImage }
        let found = Self.subjects(in: part).map { $0.offsetBy(dx: view.minX, dy: view.minY) }
        return try read(image, areas: Self.pointedAreas(view: view, subjects: found), pointed: true)
    }

    private func read(_ image: CGImage, areas: [CGRect], pointed: Bool?) throws -> BirdPhotoReading {
        let size = CGSize(width: image.width, height: image.height)
        var read: [BirdAreaReading] = []
        for area in areas {
            try Task.checkCancellation()
            guard let crop = Self.prepare(image, area) else { continue }
            let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: crop.buffer)]))
            guard let logits = output.featureValue(for: "logits")?.multiArrayValue, logits.count == package.labels.count,
                  logits.dataType == .float32 else { throw BirdModelError.unexpectedOutput }
            let probabilities = BirdCandidateRanker.softmax(logits.withUnsafeBufferPointer(ofType: Float.self) { Array($0) })
            // Enough candidates are kept to re-rank later for another outing or region without running the model again.
            let scores = probabilities.indices.sorted { probabilities[$0] > probabilities[$1] }.prefix(40).map { BirdScore(index: $0, value: probabilities[$0]) }
            read.append(BirdAreaReading(region: area, evidence: Self.evidence(crop.image), scores: scores))
        }
        guard !read.isEmpty else { throw BirdModelError.unreadableImage }
        return BirdPhotoReading(imageSize: size, areas: read, pointed: pointed)
    }

    /// A small upright crop for display, decoded from the embedded preview.
    public static func thumbnail(_ url: URL, region: CGRect?, side: Int) -> CGImage? {
        guard let image = load(url) else { return nil }
        let crop = region.flatMap { image.cropping(to: $0.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))) } ?? image
        return scaled(crop, to: CGFloat(side))
    }

    /// The same of a part given as fractions of the picture.
    public static func thumbnail(_ url: URL, part: CGRect, side: Int) -> CGImage? {
        guard let image = load(url) else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return image.cropping(to: CGRect(x: part.minX * w, y: part.minY * h, width: part.width * w, height: part.height * h).integral).flatMap { scaled($0, to: CGFloat(side)) }
    }

    /// The whole embedded preview for looking closely, and a small copy of it.
    public static func preview(_ url: URL, smallSide: Int) -> (full: CGImage, small: CGImage)? {
        guard let image = load(url), let small = scaled(image, to: CGFloat(smallSide)) else { return nil }
        return (image, small)
    }

    /// How a picture is turned to be looked at: the camera's own mark (1–8, as in EXIF), 1 when it stands as it is; nil when
    /// the file cannot be read.
    public static func turn(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any] else { return nil }
        return (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    }

    /// Uses the full-size preview embedded in RAW files and never decodes or rewrites the RAW data. Always upright: up to
    /// 1.2.5 a RAW taken with the camera on its side was shown, and read, lying down.
    static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let type = (CGImageSourceGetType(source) as String?) ?? ""
        let raw = type.contains("raw")
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            (raw ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways): true,
            kCGImageSourceThumbnailMaxPixelSize: 8192, kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    static func searchAreas(subjects: [CGRect], focus: CameraFocusArea?, size: CGSize) -> [CGRect] {
        var areas: [CGRect] = []
        func add(_ rect: CGRect) { if !areas.contains(rect) { areas.append(rect) } }
        if let focus, focus.imageSize.width > 0, focus.imageSize.height > 0 {
            let point = CGPoint(x: focus.center.x * size.width / focus.imageSize.width, y: focus.center.y * size.height / focus.imageSize.height)
            if let hit = subjects.filter({ $0.insetBy(dx: -size.width / 100, dy: -size.width / 100).contains(point) })
                .min(by: { $0.width * $0.height < $1.width * $1.height }) { add(square(hit, pad: 0.25, minimum: 320, in: size)) }
            let reach = size.width * 0.058
            add(square(CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2), pad: 0, minimum: 320, in: size))
        }
        for subject in subjects.sorted(by: { $0.width * $0.height > $1.width * $1.height }).prefix(2) { add(square(subject, pad: 0.25, minimum: 320, in: size)) }
        if areas.isEmpty { add(CGRect(origin: .zero, size: size)) }
        return areas
    }

    /// The subject nearest the middle of the view, then the view itself. Nothing outside the view is looked at.
    static func pointedAreas(view: CGRect, subjects: [CGRect]) -> [CGRect] {
        func distance(_ rect: CGRect) -> CGFloat {
            rect.contains(CGPoint(x: view.midX, y: view.midY)) ? 0 : hypot(rect.midX - view.midX, rect.midY - view.midY)
        }
        var areas: [CGRect] = []
        if let subject = subjects.filter({ $0.width * $0.height < view.width * view.height * 0.8 }).min(by: { (distance($0), $0.width * $0.height) < (distance($1), $1.width * $1.height) }) {
            let local = square(subject.offsetBy(dx: -view.minX, dy: -view.minY), pad: 0.25, minimum: 96, in: view.size)
            areas.append(local.offsetBy(dx: view.minX, dy: view.minY))
        }
        let side = min(view.width, view.height)
        for area in [CGRect(x: view.midX - side / 2, y: view.midY - side / 2, width: side, height: side).integral.intersection(view), view] where !areas.contains(area) { areas.append(area) }
        return areas
    }

    static func square(_ rect: CGRect, pad: CGFloat, minimum: CGFloat, in size: CGSize) -> CGRect {
        let side = max(max(rect.width, rect.height) * (1 + pad), minimum)
        let width = min(side, size.width), height = min(side, size.height)
        return CGRect(x: max(0, min(rect.midX - width / 2, size.width - width)),
                      y: max(0, min(rect.midY - height / 2, size.height - height)), width: width, height: height).integral
            .intersection(CGRect(origin: .zero, size: size))
    }

    /// The largest foreground subject in pixels, for cropping a finished photo around its bird; nil when none stands out.
    public static func mainSubject(in image: CGImage) -> CGRect? {
        subjects(in: image).max { $0.width * $0.height < $1.width * $1.height }
    }

    /// The bird itself near `area`, the place the model read it in (a search square, often off the bird when the camera's
    /// focus point lagged behind it): the most salient object in and around that place, else the foreground subject of the
    /// whole picture overlapping it most; each must be shaped like a bird there (`mayBeBird`) and not be plainly something
    /// else (`looksLikeBird`). Nil when none is found; the area is then all that is known.
    public static func birdFrame(in image: CGImage, around area: CGRect) -> CGRect? {
        preferred(frameCandidates(in: image, around: area).prefix(3).filter { looksLikeBird($0, in: image) })
    }

    /// The likeliest outline, unless it stands like a post (a crane with ducks flying by, a stake beside the one an egret
    /// sits on) and something else there, apart from it, does not. Other separate finds are left alone: they are other
    /// birds, or the head and the body of one.
    static func preferred(_ finds: [CGRect]) -> CGRect? {
        func post(_ rect: CGRect) -> Bool { rect.height > rect.width * 2.2 }
        guard let first = finds.first, post(first) else { return finds.first }
        return finds.first { !post($0) && !$0.intersects(first) } ?? first
    }

    /// The outlines near `area` shaped like a bird there, most likely first, before asking whether each is one.
    static func frameCandidates(in image: CGImage, around area: CGRect) -> [CGRect] {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let place = area.intersection(bounds)
        guard !place.isNull, place.width >= 8, place.height >= 8 else { return [] }
        let wide = place.insetBy(dx: -place.width, dy: -place.height).intersection(bounds).integral
        // Looked for in the place itself first, then around it: a distant bird is too small to stand out in the wider
        // view (a teal on rippled water, a white-eye among leaves), a bird half outside the place needs the wider one.
        func salient(in view: CGRect) -> [CGRect] {
            guard let crop = image.cropping(to: view) else { return [] }
            let request = VNGenerateObjectnessBasedSaliencyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: crop).perform([request])) != nil else { return [] }
            // Something filling the whole view is the scene, not a bird.
            return (request.results?.first?.salientObjects ?? []).map { object -> (rect: CGRect, confidence: Float) in
                let b = object.boundingBox
                return (CGRect(x: view.minX + b.minX * view.width, y: view.minY + (1 - b.maxY) * view.height,
                               width: b.width * view.width, height: b.height * view.height).integral, object.confidence)
            }.filter { mayBeBird($0.rect, in: place) && $0.rect.width * $0.rect.height < view.width * view.height * 0.6 }
                .sorted { $0.confidence > $1.confidence }.map(\.rect)
        }
        let near = salient(in: place.integral), around = salient(in: wide)
        func extent(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        // A find cut off by the place's edge is the part of a bird inside it: the wider find holding it is the whole bird.
        var candidates = near.map { found -> CGRect in
            let margin = max(8, place.width * 0.02), inner = place.insetBy(dx: margin, dy: margin)
            guard !inner.contains(found) else { return found }
            return around.first { extent($0.intersection(found)) >= extent(found) * 0.8 && extent($0) > extent(found) } ?? found
        }
        for found in around where !candidates.contains(found) { candidates.append(found) }
        candidates += subjects(in: image).filter { mayBeBird($0, in: place) }
            .sorted { $0.intersection(place).width * $0.intersection(place).height > $1.intersection(place).width * $1.intersection(place).height }
            .map(\.integral)
        return candidates
    }

    /// Whether the picture around `rect` could be of a bird at all. Apple's classifier often gives a real bird a low score
    /// (a distant wagtail 0.003, a kite against the sky 0.02), so the bar is low: it only turns away what is plainly
    /// something else (a helicopter, a bus, a big wheel score 0.000–0.003).
    static func looksLikeBird(_ rect: CGRect, in image: CGImage) -> Bool {
        let size = CGSize(width: image.width, height: image.height)
        let side = min(max(max(rect.width, rect.height) * 2, 224), size.width, size.height)
        let around = CGRect(x: max(0, min(rect.midX - side / 2, size.width - side)), y: max(0, min(rect.midY - side / 2, size.height - side)),
                            width: side, height: side).integral
        guard let crop = image.cropping(to: around) else { return false }
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: crop).perform([request])) != nil else { return false }
        return (request.results ?? []).contains { $0.identifier == "bird" && $0.confidence >= 0.01 }
    }

    /// A bird the model read is mostly inside the place it read (a crane or a bus beside it is not), and is not a thin
    /// strip (a mast, a row of reeds, a train) much longer one way than the other.
    static func mayBeBird(_ rect: CGRect, in place: CGRect) -> Bool {
        let shared = rect.intersection(place)
        guard !shared.isNull, shared.width > 0, shared.height > 0, rect.width > 0, rect.height > 0 else { return false }
        return shared.width * shared.height >= rect.width * rect.height * 0.5 && max(rect.width / rect.height, rect.height / rect.width) <= 4
    }

    /// `birdFrame` on the picture identification reads from a file, with that picture's size for turning it into fractions.
    public static func birdFrame(at url: URL, around area: CGRect) -> (frame: CGRect?, size: CGSize)? {
        guard let image = load(url) else { return nil }
        return (birdFrame(in: image, around: area), CGSize(width: image.width, height: image.height))
    }

    private static func subjects(in image: CGImage) -> [CGRect] {
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard let small = scaled(image, to: 2048), (try? VNImageRequestHandler(cgImage: small).perform([request])) != nil,
              let mask = request.results?.first?.instanceMask else { return [] }
        CVPixelBufferLockBaseAddress(mask, .readOnly); defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), stride = CVPixelBufferGetBytesPerRow(mask)
        var bounds: [UInt8: (minX: Int, minY: Int, maxX: Int, maxY: Int)] = [:]
        for y in 0..<height { for x in 0..<width {
            let value = base[y * stride + x]; guard value > 0 else { continue }
            let old = bounds[value] ?? (x, y, x, y)
            bounds[value] = (min(old.minX, x), min(old.minY, y), max(old.maxX, x), max(old.maxY, y))
        } }
        let sx = CGFloat(image.width) / CGFloat(width), sy = CGFloat(image.height) / CGFloat(height)
        return bounds.values.map { CGRect(x: CGFloat($0.minX) * sx, y: CGFloat($0.minY) * sy,
                                          width: CGFloat($0.maxX - $0.minX + 1) * sx, height: CGFloat($0.maxY - $0.minY + 1) * sy) }
    }

    private static func evidence(_ image: CGImage) -> BirdSubjectEvidence {
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return BirdSubjectEvidence(birdConfidence: 0) }
        let scores = Dictionary((request.results ?? []).map { ($0.identifier, Double($0.confidence)) }, uniquingKeysWith: max)
        let other = otherAnimals.compactMap { name in scores[name].map { (name, $0) } }.max { $0.1 < $1.1 }
        return BirdSubjectEvidence(birdConfidence: scores["bird"] ?? 0, otherAnimal: other?.0, otherConfidence: other?.1 ?? 0)
    }

    private static func scaled(_ image: CGImage, to longest: CGFloat) -> CGImage? {
        let scale = longest / CGFloat(max(image.width, image.height)); guard scale < 1 else { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: max(1, Int(CGFloat(image.width) * scale)), height: max(1, Int(CGFloat(image.height) * scale)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage()
    }

    private static func prepare(_ image: CGImage, _ area: CGRect) -> (buffer: CVPixelBuffer, image: CGImage)? {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &created)
        guard let buffer = created, let crop = image.cropping(to: area), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, []); defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let edge = CGFloat(side), scale = edge / CGFloat(max(crop.width, crop.height))
        let width = CGFloat(crop.width) * scale, height = CGFloat(crop.height) * scale
        context.interpolationQuality = .high
        context.setFillColor(gray: 0.5, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
        context.draw(crop, in: CGRect(x: (edge - width) / 2, y: (edge - height) / 2, width: width, height: height))
        guard let rendered = context.makeImage() else { return nil }
        return (buffer, rendered)
    }
}
