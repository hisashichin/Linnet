import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision

/// How large and how crisp the bird is in one photo, measured on the embedded preview only.
public struct BirdPhotoQuality: Codable, Equatable, Sendable {
    /// The bird's longer side as a share of the frame's longer side.
    public let birdSide: Double
    /// Edge energy over the bird once it is drawn at a common size, so big and small birds compare fairly.
    public let detail: Double
    /// Pixel-level grain against that edge energy: high when the bird is soft and only noise is left.
    public let grain: Double

    public init(birdSide: Double, detail: Double, grain: Double) { self.birdSide = birdSide; self.detail = detail; self.grain = grain }

    /// Fitted on two outings of real bursts against the photos their photographer finished; see `AutoRating`.
    public var score: Double { 1.56 * log(max(birdSide, 1e-4)) - 15.3 * grain + 0.305 * log(max(detail, 1e-6)) + 2.73 }
}

/// Suggested stars for the photos of an outing. Only a suggestion: nothing here writes a sidecar.
public enum AutoRating {
    /// Changes whenever the measurement or the scale changes, so older measurements are made again.
    public static let version = "q1"
    /// Scores between these give 1–4 stars; on the two reference outings they split the birds 20/20/30/30 %.
    static let thresholds = [-1.40, -0.69, 0.155]

    public enum Reason: Equatable, Sendable { case best, good, fair, small, soft }

    /// 1–4 from the photo alone.
    public static func grade(_ quality: BirdPhotoQuality) -> Int { 1 + thresholds.filter { quality.score > $0 }.count }

    /// 1–4 for each measured photo; in each burst the best photo that reached 4 becomes 5. A burst without a 4 has no 5.
    public static func stars(_ qualities: [String: BirdPhotoQuality], bursts: [[String]]) -> [String: Int] {
        var result = qualities.mapValues(grade)
        for burst in bursts {
            if let best = burst.filter({ result[$0] == 4 }).max(by: { qualities[$0]!.score < qualities[$1]!.score }) { result[best] = 5 }
        }
        return result
    }

    /// Why a photo got its stars, in the terms a person checks first.
    public static func reason(_ quality: BirdPhotoQuality, stars: Int) -> Reason {
        switch stars {
        case 5: return .best
        case 4: return .good
        case 3: return .fair
        default: return quality.birdSide < 0.06 ? .small : .soft
        }
    }
}

extension BirdPhotoQuality {
    /// Measures the bird inside `area` (where the identifier found it). Nil when the photo cannot be read.
    public static func measure(_ url: URL, area: CGRect) -> BirdPhotoQuality? {
        guard let image = BirdIdentifier.load(url) else { return nil }
        return measure(image, area: area, focus: NikonFocusReader.read(url))
    }

    public static func measure(_ image: CGImage, area: CGRect, focus: CameraFocusArea? = nil) -> BirdPhotoQuality? {
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = area.intersection(frame).integral
        guard area.width >= 16, area.height >= 16, let areaImage = image.cropping(to: area), let small = scaled(areaImage, to: 1024) else { return nil }
        let mask = BirdMask(small)
        // Which part of the area is the bird: under the camera's focus box, else nearest the middle of the area.
        let ax = area.width / CGFloat(mask.width), ay = area.height / CGFloat(mask.height)
        var label: UInt8 = 0
        if let focus, focus.imageSize.width > 0, focus.imageSize.height > 0 {
            let k = CGFloat(image.width) / focus.imageSize.width
            let box = CGRect(x: ((focus.center.x - focus.size.width / 2) * k - area.minX) / ax, y: ((focus.center.y - focus.size.height / 2) * k - area.minY) / ay,
                             width: focus.size.width * k / ax, height: focus.size.height * k / ay)
            label = mask.mostCommon(in: box)
        }
        if label == 0 { label = mask.nearestToMiddle() }
        guard label != 0, let bounds = mask.bounds(of: label) else { return nil }
        let padX = (Int(bounds.width) - 1) / 20 + 2, padY = (Int(bounds.height) - 1) / 20 + 2
        let x0 = max(0, Int((bounds.minX - CGFloat(padX)) * ax)), y0 = max(0, Int((bounds.minY - CGFloat(padY)) * ay))
        let x1 = min(Int(area.width), Int((bounds.maxX + CGFloat(padX)) * ax)), y1 = min(Int(area.height), Int((bounds.maxY + CGFloat(padY)) * ay))
        let width = x1 - x0, height = y1 - y0
        guard width > 16, height > 16, let crop = areaImage.cropping(to: CGRect(x: x0, y: y0, width: width, height: height)) else { return nil }
        // The bird drawn at a common size, then edge energy over the pixels well inside its outline.
        let factor = 480 / Double(max(width, height))
        let w = max(16, Int(Double(width) * factor)), h = max(16, Int(Double(height) * factor))
        let pixels = gray(crop, width: w, height: h)
        let inside = { (x: Int, y: Int) -> Bool in
            let nx = Int(Double(x) / factor), ny = Int(Double(y) / factor)
            guard nx >= 0, ny >= 0, nx < width, ny < height else { return false }
            return mask.label(at: min(mask.width - 1, Int(Double(nx + x0) / Double(ax))), min(mask.height - 1, Int(Double(ny + y0) / Double(ay)))) == label
        }
        guard let energy = edgeEnergy(pixels, w, h, inside: inside) else { return nil }
        let side = max(bounds.width * ax, bounds.height * ay) / CGFloat(max(image.width, image.height))
        return BirdPhotoQuality(birdSide: Double(side), detail: energy.laplacian, grain: energy.laplacian / max(1, energy.gradient))
    }

    /// Mean squared Laplacian and Sobel gradient over pixels that sit 3 px inside the outline, in 16 px tiles as measured.
    static func edgeEnergy(_ g: [Float], _ w: Int, _ h: Int, inside: (Int, Int) -> Bool) -> (laplacian: Double, gradient: Double)? {
        guard w > 8, h > 8 else { return nil }
        var interior = [Bool](repeating: false, count: w * h)
        for y in 3..<(h - 3) { for x in 3..<(w - 3) where inside(x, y) && inside(x - 3, y) && inside(x + 3, y) && inside(x, y - 3) && inside(x, y + 3) { interior[y * w + x] = true } }
        let tile = 16
        var laplacian: Double = 0, gradient: Double = 0, count: Double = 0
        var ty = 1
        while ty + tile < h - 1 {
            var tx = 1
            while tx + tile < w - 1 {
                for y in ty..<ty + tile { for x in tx..<tx + tile where interior[y * w + x] {
                    let i = y * w + x
                    let lap = 4 * g[i] - g[i - 1] - g[i + 1] - g[i - w] - g[i + w]
                    let gx = (g[i - w + 1] + 2 * g[i + 1] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - 1] + g[i + w - 1])
                    let gy = (g[i + w - 1] + 2 * g[i + w] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - w] + g[i - w + 1])
                    laplacian += Double(lap * lap); gradient += Double(gx * gx + gy * gy); count += 1
                } }
                tx += tile
            }
            ty += tile
        }
        guard count > 0 else { return nil }
        return (laplacian / count, gradient / count)
    }

    private static func gray(_ image: CGImage, width: Int, height: Int) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes.map(Float.init)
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
}

/// Foreground instances found by Vision in an area, one label per pixel. When Vision finds nothing, a centred disc stands in.
struct BirdMask {
    let width: Int, height: Int
    private(set) var labels: [UInt8]

    init(_ image: CGImage) {
        width = image.width; height = image.height
        labels = [UInt8](repeating: 0, count: width * height)
        let request = VNGenerateForegroundInstanceMaskRequest()
        if (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil, let mask = request.results?.first?.instanceMask {
            CVPixelBufferLockBaseAddress(mask, .readOnly); defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            if let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) {
                let bw = CVPixelBufferGetWidth(mask), bh = CVPixelBufferGetHeight(mask), stride = CVPixelBufferGetBytesPerRow(mask)
                for y in 0..<height { for x in 0..<width { labels[y * width + x] = base[min(bh - 1, y * bh / height) * stride + min(bw - 1, x * bw / width)] } }
            }
        }
        if !labels.contains(where: { $0 > 0 }) {
            let radius = Double(min(width, height)) * 0.3
            for y in 0..<height { for x in 0..<width where hypot(Double(x - width / 2), Double(y - height / 2)) < radius { labels[y * width + x] = 1 } }
        }
    }

    func label(at x: Int, _ y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return labels[y * width + x]
    }

    func mostCommon(in box: CGRect) -> UInt8 {
        let x0 = max(0, Int(box.minX)), x1 = min(width, Int(box.maxX) + 1), y0 = max(0, Int(box.minY)), y1 = min(height, Int(box.maxY) + 1)
        guard x0 < x1, y0 < y1 else { return 0 }
        var votes: [UInt8: Int] = [:]
        for y in y0..<y1 { for x in x0..<x1 { let value = labels[y * width + x]; if value > 0 { votes[value, default: 0] += 1 } } }
        return votes.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0
    }

    func nearestToMiddle() -> UInt8 {
        var best: (UInt8, Double) = (0, .infinity)
        for y in stride(from: 0, to: height, by: 2) { for x in stride(from: 0, to: width, by: 2) where labels[y * width + x] > 0 {
            let distance = hypot(Double(x - width / 2), Double(y - height / 2))
            if distance < best.1 { best = (labels[y * width + x], distance) }
        } }
        return best.0
    }

    /// Bounds in mask pixels, with max edges one past the last pixel.
    func bounds(of label: UInt8) -> CGRect? {
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height { for x in 0..<width where labels[y * width + x] == label { x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y) } }
        guard x1 >= x0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }
}
