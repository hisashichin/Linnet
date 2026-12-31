import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO
import Vision

public struct BirdIdentification: Equatable, Sendable {
    /// Where the bird was looked for, in pixels of `imageSize`, top-left origin.
    public let region: CGRect
    /// Where its stars are measured: the same, but a little beyond a drawn box, along whose edge a bird is told from what is
    /// around it less well (of 161 photos in tight ones 26 lost a star).
    public let measured: CGRect
    public let imageSize: CGSize
    public let presence: BirdPresence
    public let candidates: [BirdCandidate]
    public let birdConfidence: Double
    var visibility: Double { 0.3 + 0.7 * min(1, birdConfidence * 2) }
    /// The same, its candidates marked as recorded by this list alone.
    func recorded(_ outing: Set<String>) -> BirdIdentification {
        BirdIdentification(region: region, measured: measured, imageSize: imageSize, presence: presence,
                           candidates: candidates.map { BirdCandidate(label: $0.label, score: $0.score, recordedOnOuting: outing.contains($0.label.ebirdCode), regionWeight: $0.regionWeight) }, birdConfidence: birdConfidence)
    }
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
    /// The box a person drew around the bird. It is where the bird is, whichever part of it told the species best.
    public let place: CGRect?
    public init(imageSize: CGSize, areas: [BirdAreaReading], pointed: Bool? = nil, place: CGRect? = nil) { self.imageSize = imageSize; self.areas = areas; self.pointed = pointed; self.place = place }
    /// The same reading, made of what a person drew a box around.
    func drawn(_ box: CGRect) -> BirdPhotoReading { BirdPhotoReading(imageSize: imageSize, areas: areas, pointed: true, place: box) }
    /// The bird in a drawn box: one is drawn with a little room around the bird, as the places the app reads by itself have.
    static func bird(in box: CGRect) -> CGRect { box.insetBy(dx: box.width / 10, dy: box.height / 10) }
    /// The other way round: the box one would draw around a bird found here.
    public static func box(around bird: CGRect) -> CGRect { bird.insetBy(dx: -bird.width / 8, dy: -bird.height / 8) }

    public func resolve(labels: [BirdSpeciesLabel], region: BirdRegion? = nil, outing: Set<String> = []) -> BirdIdentification? {
        areas.map { area -> BirdIdentification in
            let candidates = BirdCandidateRanker.rank(scores: area.scores, labels: labels, region: region, outing: outing)
            return BirdIdentification(region: place ?? area.region, measured: place.map(BirdIdentifier.room) ?? area.region, imageSize: imageSize,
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
    /// Which way a photo is looked at. Readings made another way are made again where a bird still waits for its name.
    /// 2 (2026-12-31): the bird itself is looked for and read once more from close by, as pressing R on the desk always did.
    /// On 905 photos of 23 species the right one came first for 89 % of the bursts instead of 80, without a checklist 80
    /// instead of 67.
    /// 3 (the same day): where nothing at all looks like a bird, the rest of the picture is looked through (`elsewhere`). Of the
    /// 905 this moved one of the 40 that scored so low, rightly.
    public static let look = "v3"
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
        return try identify(image, focus: CameraFocusReader.read(url), region: region, outing: outing)
    }

    public func identify(_ image: CGImage, focus: CameraFocusArea? = nil, region: BirdRegion? = nil,
                         outing: Set<String> = []) throws -> BirdIdentification {
        guard let result = try read(image, focus: focus).resolve(labels: package.labels, region: region, outing: outing) else { throw BirdModelError.unreadableImage }
        return result
    }

    public func read(_ url: URL) throws -> BirdPhotoReading {
        guard let image = Self.load(url) else { throw BirdModelError.unreadableImage }
        return try read(image, focus: CameraFocusReader.read(url))
    }

    /// Finds out roughly where the bird is, then reads it from close by. The first look alone is often too wide for a
    /// distant bird, and beside or half off one the camera's focus point lagged behind.
    public func read(_ image: CGImage, focus: CameraFocusArea? = nil) throws -> BirdPhotoReading {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let areas = Self.searchAreas(subjects: Self.subjects(in: image), focus: focus, size: bounds.size)
        var found = try read(image, areas: areas, pointed: nil)
        // Nothing to go by, no focus point and nothing that stands out: in the whole picture a small bird is a few pixels.
        if areas == [bounds] {
            let birds = Self.birds(in: image).map { Self.square($0, pad: 0.25, minimum: 96, in: bounds.size) }
            if !birds.isEmpty { found = BirdPhotoReading(imageSize: found.imageSize, areas: found.areas + (try read(image, areas: birds, pointed: nil)).areas) }
        }
        guard let place = found.resolve(labels: package.labels)?.region else { return found }
        let view = Self.closer(Self.birdFrame(in: image, around: place), place: place, in: bounds)
        guard view.width >= 16, view.height >= 16 else { return found }
        let close = BirdPhotoReading(imageSize: found.imageSize, areas: try read(image, within: view).areas)
        return try elsewhere(close, in: image) ?? close
    }
    /// The camera focused on the rock or the trunk a bird sits on, and the model names any picture some bird ("emu, 99 %"): where
    /// nothing at all looks like one (a distant wagtail does, a little), the rest of the picture is looked through, and only
    /// what plainly looks like a bird takes its place.
    private func elsewhere(_ reading: BirdPhotoReading, in image: CGImage) throws -> BirdPhotoReading? {
        func likeness(_ reading: BirdPhotoReading) -> Double { reading.resolve(labels: package.labels)?.birdConfidence ?? 0 }
        guard likeness(reading) < Self.nothingLikeABird else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let others = try Self.birds(in: image).prefix(4).map { place in
            BirdPhotoReading(imageSize: reading.imageSize, areas: try read(image, within: Self.closer(Self.birdFrame(in: image, around: place), place: place, in: bounds)).areas)
        }
        return others.map { ($0, likeness($0)) }.filter { $0.1 >= Self.plainlyABird }.max { $0.1 < $1.1 }?.0
    }
    static let nothingLikeABird = 0.01, plainlyABird = 0.1

    /// What the desk shows of a bird found at `frame`: with as much again around it, in the shape of a window.
    static func closer(_ frame: CGRect?, place: CGRect, in bounds: CGRect) -> CGRect {
        var view = frame.map { $0.insetBy(dx: -$0.width / 2, dy: -$0.height / 2) } ?? place
        let shape: CGFloat = 1.6
        if view.width < view.height * shape { view = view.insetBy(dx: -(view.height * shape - view.width) / 2, dy: 0) } else { view = view.insetBy(dx: 0, dy: -(view.width / shape - view.height) / 2) }
        return view.intersection(bounds).integral.intersection(bounds)
    }

    /// Birds in a picture that says nothing of where they are: looked for piece by piece, each a quarter of it.
    static func birds(in image: CGImage) -> [CGRect] {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height), width = bounds.width / 2, height = bounds.height / 2
        var found: [CGRect] = []
        for row in 0..<3 { for column in 0..<3 {
            let piece = CGRect(x: CGFloat(column) * width / 2, y: CGFloat(row) * height / 2, width: width, height: height).integral.intersection(bounds)
            for bird in salient(in: piece, of: image).filter({ mayBeBird($0, in: piece) }).prefix(2) {
                // The pieces overlap: the same bird is found in several.
                let known = found.contains { let shared = $0.intersection(bird); return !shared.isNull && shared.width * shared.height > min($0.width * $0.height, bird.width * bird.height) / 2 }
                if !known, looksLikeBird(bird, in: image) { found.append(bird) }
            }
        } }
        return found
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

    /// Reads what a person drew a box around, a little beyond it: the model knows a bird better with some of its surroundings.
    /// Of 322 photos in boxes drawn right along the bird 86 % were told by the box alone and 90 % this way, without a
    /// checklist 67 and 75; in looser ones, and ones a little off, no fewer.
    public func read(_ url: URL, drawn box: CGRect) throws -> BirdPhotoReading {
        guard let image = Self.load(url) else { throw BirdModelError.unreadableImage }
        return try read(image, drawn: box)
    }
    public func read(_ image: CGImage, drawn box: CGRect) throws -> BirdPhotoReading { try read(image, within: Self.room(around: box)).drawn(box) }
    static func room(around box: CGRect) -> CGRect { box.insetBy(dx: -box.width * 0.3, dy: -box.height * 0.3) }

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
        // 320 pixels of a 24-megapixel picture, and as large a part of a smaller one: of a photo exported 2048 wide 320 are
        // a sixth, and a distant bird a speck in it.
        let least = min(320, max(96, (max(size.width, size.height) * 320 / 6048).rounded()))
        func add(_ rect: CGRect) { if !areas.contains(rect) { areas.append(rect) } }
        if let point = focus?.fitted(size).center, CGRect(origin: .zero, size: size).contains(point) {
            if let hit = subjects.filter({ $0.insetBy(dx: -size.width / 100, dy: -size.width / 100).contains(point) })
                .min(by: { $0.width * $0.height < $1.width * $1.height }) { add(square(hit, pad: 0.25, minimum: least, in: size)) }
            let reach = size.width * 0.058
            add(square(CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2), pad: 0, minimum: least, in: size))
        }
        for subject in subjects.sorted(by: { $0.width * $0.height > $1.width * $1.height }).prefix(2) { add(square(subject, pad: 0.25, minimum: least, in: size)) }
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
        let near = salient(in: place.integral, of: image).filter { mayBeBird($0, in: place) }, around = salient(in: wide, of: image).filter { mayBeBird($0, in: place) }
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

    /// What stands out in a part of the picture, the clearest first.
    private static func salient(in view: CGRect, of image: CGImage) -> [CGRect] {
        guard let crop = image.cropping(to: view) else { return [] }
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: crop).perform([request])) != nil else { return [] }
        return (request.results?.first?.salientObjects ?? []).map { object -> (rect: CGRect, confidence: Float) in
            let b = object.boundingBox
            return (CGRect(x: view.minX + b.minX * view.width, y: view.minY + (1 - b.maxY) * view.height,
                           width: b.width * view.width, height: b.height * view.height).integral, object.confidence)
        // Something filling the whole view is the scene, not a bird.
        }.filter { $0.rect.width * $0.rect.height < view.width * view.height * 0.6 }.sorted { $0.confidence > $1.confidence }.map(\.rect)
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
