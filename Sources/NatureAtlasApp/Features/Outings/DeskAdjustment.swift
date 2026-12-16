import CoreGraphics
import CoreImage

/// How the desk brightens a dark photo for looking and for "识别此处". Nothing is written to the original or to Lightroom.
/// Three controls of Lightroom's basic panel, each starting in the middle: the ones that show a bird better. Contrast and
/// blacks hardly changed what could be seen of one, and whites did what exposure does.
struct DeskAdjustment: Equatable, Hashable, Sendable {
    /// Stops, −5…+5.
    var exposure = 0.0
    /// −100…+100.
    var highlights = 0.0
    var shadows = 0.0
    var isNeutral: Bool { self == DeskAdjustment() }

    func apply(_ input: CIImage) -> CIImage {
        guard !isNeutral else { return input }
        var image = input
        if exposure != 0 { image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure]) }
        // Shadows both ways and highlights held back work locally, so a dark bird on bright water opens up on its own.
        if shadows != 0 || highlights < 0 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": shadows / 100, "inputHighlightAmount": 1 + min(0, highlights) / 100 * 0.9, "inputRadius": 0,
            ])
        }
        // Brighter highlights are a tone curve.
        if highlights > 0 {
            let points = [CGPoint(x: 0, y: 0), CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.75, y: 0.75 + highlights / 100 * 0.1), CGPoint(x: 1, y: 1)]
            var parameters: [String: Any] = [:]
            for (index, point) in points.enumerated() { parameters["inputPoint\(index)"] = CIVector(x: point.x, y: point.y) }
            // On encoded values, as Lightroom's sliders feel, not on linear light where the same points barely show.
            image = image.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIToneCurve", parameters: parameters).applyingFilter("CISRGBToneCurveToLinear")
        }
        return image.cropped(to: input.extent)
    }

    /// The same picture with this adjustment; `longestSide` gives a quick smaller copy while a slider moves.
    /// The copy keeps the photo's exact proportions, so swapping it for the full one never shifts the picture.
    func render(_ source: CGImage, longestSide: CGFloat? = nil) -> CGImage? {
        var image = CIImage(cgImage: source)
        let width = CGFloat(source.width), height = CGFloat(source.height)
        if let longestSide, max(width, height) > longestSide {
            let scale = longestSide / max(width, height)
            let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
            image = image.transformed(by: CGAffineTransform(scaleX: size.width / width, y: size.height / height))
        }
        let output = apply(image), extent = CGRect(origin: .zero, size: image.extent.size)
        return Self.context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: source.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    }
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Like Lightroom's auto, but aimed at the bird — the found place, else what is on screen: a dull photo is brightened up to
    /// its own whites, a dark bird is brought up, deep plumage opened. It never darkens the picture.
    /// Measured on the full preview: in a small copy a distant bird is a few pixels, and the water washes its dark out.
    static func automatic(_ photo: CGImage, area: CGRect) -> DeskAdjustment {
        guard let bird = levels(photo, area: area), let whole = levels(photo, area: nil) else { return DeskAdjustment() }
        // Values are gamma encoded; 2.2 turns their ratio into stops.
        func stops(_ from: Double, _ to: Double) -> Double { 2.2 * log2(to / max(0.01, from)) }
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, value)) }
        var result = DeskAdjustment()
        // A dark scene as a whole gets exposure.
        var exposure = bird.median < 0.35 ? clamp(stops(bird.median, 0.42), 0, 2) : 0
        // A dull one, with nothing near white, gets a little too, up to where its brightest parts are white.
        let top = whole.p99 * pow(2, exposure / 2.2)
        if top < 0.9 { exposure += clamp(stops(top, 0.95), 0, 0.5) }
        result.exposure = exposure < 0.1 ? 0 : (exposure * 20).rounded() / 20
        let gain = pow(2, result.exposure / 2.2)
        // A bird often covers little of its own box; its darkest hundredth is the bird, not the sky or water.
        let dark = bird.p01 * gain
        if dark < 0.25 { result.shadows = clamp(((0.25 - dark) * 500).rounded(), 15, 70) }
        if result.exposure > 0, whole.p98 * gain > 0.97 { result.highlights = -60 }
        return result
    }
    private struct Levels { let p01: Double; let median: Double; let p98: Double; let p99: Double }
    private static func levels(_ photo: CGImage, area: CGRect?) -> Levels? {
        var part = photo
        if let area {
            let rect = area.intersection(CGRect(x: 0, y: 0, width: photo.width, height: photo.height)).integral
            if rect.width >= 8, rect.height >= 8, let crop = photo.cropping(to: rect) { part = crop }
        }
        let values = luminance(part)
        guard !values.isEmpty else { return nil }
        func at(_ p: Double) -> Double { values[min(values.count - 1, Int(Double(values.count - 1) * p))] }
        return Levels(p01: at(0.01), median: at(0.5), p98: at(0.98), p99: at(0.99))
    }
    private static func luminance(_ image: CGImage) -> [Double] {
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side)
        return pixels.withUnsafeMutableBytes { buffer -> [Double] in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return buffer.map { Double($0) / 255 }.sorted()
        }
    }
}
