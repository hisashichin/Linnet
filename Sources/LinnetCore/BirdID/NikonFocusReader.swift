import CoreGraphics
import Foundation

public struct CameraFocusArea: Equatable, Sendable {
    /// Center and size in the pixel space of the full picture as it is looked at (upright).
    public let imageSize: CGSize
    public let center: CGPoint
    public let size: CGSize
    public let cameraReportedFocus: Bool

    /// The camera notes the place on its sensor, whichever way it was held: the same place once the picture is turned by the
    /// file's mark (1–8, as in EXIF).
    func turned(_ mark: Int) -> CameraFocusArea {
        let w = imageSize.width, h = imageSize.height, x = center.x, y = center.y
        let place: CGPoint
        switch mark {
        case 2: place = CGPoint(x: w - x, y: y)
        case 3: place = CGPoint(x: w - x, y: h - y)
        case 4: place = CGPoint(x: x, y: h - y)
        case 5: place = CGPoint(x: y, y: x)
        case 6: place = CGPoint(x: h - y, y: x)
        case 7: place = CGPoint(x: h - y, y: w - x)
        case 8: place = CGPoint(x: y, y: w - x)
        default: return self
        }
        let lies = mark >= 5
        return CameraFocusArea(imageSize: lies ? CGSize(width: h, height: w) : imageSize, center: place,
                               size: lies ? CGSize(width: size.height, height: size.width) : size, cameraReportedFocus: cameraReportedFocus)
    }
}

/// Reads the focus area a Nikon Z camera stored in a NEF. Read-only; any unfamiliar layout returns nil instead of a guess.
public enum NikonFocusReader {
    public static func read(_ url: URL) -> CameraFocusArea? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Maker notes sit near the start; the image data that follows is not needed.
        guard let data = try? handle.read(upToCount: 2 << 20) else { return nil }
        return parse([UInt8](data))
    }

    static func parse(_ bytes: [UInt8]) -> CameraFocusArea? {
        guard let file = TIFF(bytes, base: 0), let exif = file.entry(0x8769, at: file.firstIFD)?.offset,
              let note = file.entry(0x927C, at: exif) else { return nil }
        let start = note.offset
        guard note.count > 18, start >= 0, start + note.count <= bytes.count,
              Array(bytes[start..<start + 6]) == Array("Nikon\0".utf8),
              let maker = TIFF(bytes, base: start + 10), let info = maker.entry(0x00B7, at: maker.firstIFD), info.count >= 76 else { return nil }
        let at = maker.base + info.offset
        guard at >= 0, at + info.count <= bytes.count, let version = String(bytes: bytes[at..<at + 4], encoding: .ascii),
              version.hasPrefix("04") else { return nil }
        func value(_ offset: Int) -> Int { Int(maker.u16(at + offset) ?? 0) }
        let width = value(62), height = value(64), x = value(66), y = value(68), w = value(70), h = value(72)
        guard width > 0, height > 0, x > 0, y > 0, w > 0, h > 0, x <= width, y <= height, w <= width, h <= height else { return nil }
        return CameraFocusArea(imageSize: CGSize(width: width, height: height), center: CGPoint(x: x, y: y),
                               size: CGSize(width: w, height: h), cameraReportedFocus: bytes[at + 74] == 1)
            .turned(file.entry(0x0112, at: file.firstIFD).flatMap { file.u16($0.offset) }.map(Int.init) ?? 1)
    }

    private struct TIFF {
        let bytes: [UInt8], base: Int, little: Bool
        var firstIFD = 0

        init?(_ bytes: [UInt8], base: Int) {
            guard base >= 0, base + 8 <= bytes.count else { return nil }
            switch (bytes[base], bytes[base + 1]) {
            case (0x49, 0x49): little = true
            case (0x4D, 0x4D): little = false
            default: return nil
            }
            self.bytes = bytes; self.base = base
            guard u16(base + 2) == 42, let first = u32(base + 4) else { return nil }
            firstIFD = Int(first)
        }

        func u16(_ at: Int) -> UInt16? {
            guard at >= 0, at + 2 <= bytes.count else { return nil }
            let a = UInt16(bytes[at]), b = UInt16(bytes[at + 1])
            return little ? a | b << 8 : a << 8 | b
        }
        func u32(_ at: Int) -> UInt32? {
            guard let a = u16(at), let b = u16(at + 2) else { return nil }
            return little ? UInt32(a) | UInt32(b) << 16 : UInt32(a) << 16 | UInt32(b)
        }
        /// Byte count and value offset relative to `base`; inline values point into the entry itself.
        func entry(_ tag: UInt16, at ifd: Int) -> (offset: Int, count: Int)? {
            guard let total = u16(base + ifd), total < 2000 else { return nil }
            for item in 0..<Int(total) {
                let at = base + ifd + 2 + item * 12
                guard let found = u16(at), let type = u16(at + 2), let count = u32(at + 4), let raw = u32(at + 8) else { return nil }
                guard found == tag else { continue }
                let unit = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 13: 4][Int(type)] ?? 0
                guard unit > 0, count < 1 << 26 else { return nil }
                let length = Int(count) * unit
                // Pointers to another directory are stored as a single long.
                if length == 4, type == 4 || type == 13 { return (Int(raw), 4) }
                return length <= 4 ? (at + 8 - base, length) : (Int(raw), length)
            }
            return nil
        }
    }
}
