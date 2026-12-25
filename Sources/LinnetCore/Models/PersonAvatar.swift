import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PersonAvatarCrop: Sendable, Equatable {
    public var centerX: Double
    public var centerY: Double
    public var zoom: Double
    public init(centerX: Double = 0.5, centerY: Double = 0.5, zoom: Double = 1) {
        self.centerX = centerX; self.centerY = centerY; self.zoom = zoom
    }
}

public enum PersonAvatarError: Error, LocalizedError {
    case invalidImage, tooLarge
    public var errorDescription: String? {
        switch self {
        case .invalidImage: L("无法读取此图片，请选择有效的 JPEG、PNG 或 HEIC 图片。")
        case .tooLarge: L("头像图片不能超过 40 MB。")
        }
    }
}

/// A display-only derivative. Orientation is respected; no EXIF, GPS or original file is retained.
public enum PersonAvatarRenderer {
    public static let maximumSourceBytes = 40_000_000
    public static func render(_ data: Data, crop: PersonAvatarCrop = PersonAvatarCrop()) throws -> Data {
        guard data.count <= maximumSourceBytes else { throw PersonAvatarError.tooLarge }
        guard crop.centerX.isFinite, crop.centerY.isFinite, crop.zoom.isFinite,
              (0...1).contains(crop.centerX), (0...1).contains(crop.centerY), (1...4).contains(crop.zoom),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1536,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw PersonAvatarError.invalidImage }
        let width = Double(image.width), height = Double(image.height)
        let side = min(width, height) / crop.zoom
        let x = min(max(crop.centerX * width - side / 2, 0), width - side)
        let y = min(max(crop.centerY * height - side / 2, 0), height - side)
        guard let square = image.cropping(to: CGRect(x: x, y: y, width: side, height: side)),
              let context = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PersonAvatarError.invalidImage
        }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        guard let result = context.makeImage() else { throw PersonAvatarError.invalidImage }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw PersonAvatarError.invalidImage }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { throw PersonAvatarError.invalidImage }
        return output as Data
    }
}

extension Person {
    public var isAvailableForPerspective: Bool { isActive && metadata.deletedAt == nil }
    public var canPrepareLifeDex: Bool { isAvailableForPerspective && !LifeDexEvidenceQuery.isTestLabel(displayName) }
    public var avatarInitials: String {
        let code = photographerCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty { return code.uppercased() }
        let words = displayName.split(whereSeparator: \.isWhitespace)
        let initials = words.count > 1 ? String(words.prefix(2).compactMap(\.first)) : String(displayName.prefix(2))
        return initials.isEmpty ? "?" : initials.uppercased()
    }
}
