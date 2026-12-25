import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Generated colored pixels and synthetic metadata; never evidence of a camera or Lightroom export.
enum JPEGFixture {
    static func write(_ url: URL, color: UInt8 = 80, make: String? = nil, model: String? = nil,
                      date: String? = nil, subsecond: String? = "123", offset: String? = nil, orientation: Int = 1) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pixels = Data((0..<(64 * 48 * 4)).map { index in index % 4 == 3 ? 255 : (index % 4 == 0 ? color : 120) })
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(width: 64, height: 48, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        var tiff: [String: Any] = [kCGImagePropertyTIFFImageDescription as String: "TEST FIXTURE: synthetic JPEG, not actual device output"]
        if let make { tiff[kCGImagePropertyTIFFMake as String] = make }
        if let model { tiff[kCGImagePropertyTIFFModel as String] = model }
        var exif: [String: Any] = [kCGImagePropertyExifLensModel as String: "TEST FIXTURE lens", kCGImagePropertyExifFocalLength as String: 300,
                                  kCGImagePropertyExifFNumber as String: 5.6, kCGImagePropertyExifExposureTime as String: 0.001,
                                  kCGImagePropertyExifISOSpeedRatings as String: [800]]
        if let date { exif[kCGImagePropertyExifDateTimeOriginal as String] = date; if let subsecond { exif[kCGImagePropertyExifSubsecTimeOriginal as String] = subsecond } }
        if let offset { exif[kCGImagePropertyExifOffsetTimeOriginal as String] = offset }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N",
                                           kCGImagePropertyGPSLongitude: 139.0, kCGImagePropertyGPSLongitudeRef: "E"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
