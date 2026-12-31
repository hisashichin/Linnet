import CoreGraphics
import Foundation

public struct CameraFocusArea: Equatable, Sendable {
    /// Center and size in the pixel space of the full picture as it is looked at (upright).
    public let imageSize: CGSize
    public let center: CGPoint
    public let size: CGSize
    public let cameraReportedFocus: Bool

    /// The same place in a picture this large. One of another shape (16:9, a square) is cut from the middle of what the camera
    /// counted in.
    func fitted(_ picture: CGSize) -> CameraFocusArea {
        guard imageSize.width > 0, imageSize.height > 0, picture.width > 0, picture.height > 0 else { return self }
        let scale = max(picture.width / imageSize.width, picture.height / imageSize.height)
        return CameraFocusArea(imageSize: picture, center: CGPoint(x: picture.width / 2 + (center.x - imageSize.width / 2) * scale, y: picture.height / 2 + (center.y - imageSize.height / 2) * scale),
                               size: CGSize(width: size.width * scale, height: size.height * scale), cameraReportedFocus: cameraReportedFocus)
    }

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

/// Reads the place a camera focused on from the notes it left in a photo: NEF, ARW, CR2, CR3, RAF, and the JPEG straight from
/// the camera (one an editor wrote has lost them, or muddled them). Read-only; any unfamiliar layout returns nil instead of a guess.
public enum CameraFocusReader {
    public static func read(_ url: URL) -> CameraFocusArea? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Maker notes sit near the start; the image data that follows is not needed.
        guard let data = try? handle.read(upToCount: 2 << 20) else { return nil }
        return parse([UInt8](data))
    }

    static func parse(_ bytes: [UInt8]) -> CameraFocusArea? {
        guard let notes = Notes(bytes) else { return nil }
        let make = notes.main.text(0x010F, at: notes.main.firstIFD).uppercased(), area: CameraFocusArea?
        if make.hasPrefix("NIKON") || make.isEmpty { area = nikon(notes) } else if make.hasPrefix("SONY") { area = sony(notes) }
        else if make.hasPrefix("CANON") { area = canon(notes) } else if make.hasPrefix("FUJIFILM") { area = fujifilm(notes) } else { area = nil }
        guard let area, area.imageSize.width > 0, area.imageSize.height > 0, area.size.width > 0, area.size.height > 0,
              CGRect(origin: .zero, size: area.imageSize).contains(area.center) else { return nil }
        return area.turned(notes.main.numbers(0x0112, at: notes.main.firstIFD).first ?? 1)
    }

    /// Nikon Z: a block of its own (AFInfo2, version 04) with the area's middle and size in the picture's pixels.
    private static func nikon(_ notes: Notes) -> CameraFocusArea? {
        let bytes = notes.exif.bytes
        guard let note = notes.maker, note.count > 18, note.start >= 0, note.start + note.count <= bytes.count,
              Array(bytes[note.start..<note.start + 6]) == Array("Nikon\0".utf8),
              let maker = TIFF(bytes, base: note.start + 10), let info = maker.entry(0x00B7, at: maker.firstIFD), info.count >= 76 else { return nil }
        let at = maker.base + info.offset
        guard at >= 0, at + info.count <= bytes.count, let version = String(bytes: bytes[at..<at + 4], encoding: .ascii),
              version.hasPrefix("04") else { return nil }
        func value(_ offset: Int) -> Int { Int(maker.u16(at + offset) ?? 0) }
        let width = value(62), height = value(64), x = value(66), y = value(68), w = value(70), h = value(72)
        guard width > 0, height > 0, x > 0, y > 0, w > 0, h > 0, x <= width, y <= height, w <= width, h <= height else { return nil }
        return CameraFocusArea(imageSize: CGSize(width: width, height: height), center: CGPoint(x: x, y: y),
                               size: CGSize(width: w, height: h), cameraReportedFocus: bytes[at + 74] == 1)
    }

    /// Sony: FocusLocation holds the picture's width and height and the place; FocusFrameSize the frame's, with a mark when
    /// there was one. Without a frame the middle of the picture is what stands there, and says nothing.
    private static func sony(_ notes: Notes) -> CameraFocusArea? {
        guard let note = notes.maker else { return nil }
        let file = notes.exif, titled = note.start + 12 <= file.bytes.count && note.start >= 0 && Array(file.bytes[note.start..<note.start + 4]) == Array("SONY".utf8)
        let ifd = note.start - file.base + (titled ? 12 : 0)
        guard let place = [file.numbers(0x2027, at: ifd), file.numbers(0x204A, at: ifd)].first(where: { $0.count >= 4 && $0[2] + $0[3] > 0 }), place[0] > 0, place[1] > 0 else { return nil }
        // Saved again by an editor, the notes may lie where their offsets no longer lead: a picture of this size and shape?
        guard min(place[0], place[1]) >= 480, (0.4...2.5).contains(Double(place[0]) / Double(place[1])) else { return nil }
        let size = CGSize(width: place[0], height: place[1]), center = CGPoint(x: place[2], y: place[3])
        guard let entry = file.entry(0x2037, at: ifd), entry.count >= 6 else { return CameraFocusArea(imageSize: size, center: center, size: usual(size), cameraReportedFocus: false) }
        let frame = (0..<3).map { Int(file.u16(file.base + entry.offset + $0 * 2) ?? 0) }, isThere = frame[2] != 0 && frame[0] > 0 && frame[1] > 0
        if !isThere, abs(center.x - size.width / 2) <= 1, abs(center.y - size.height / 2) <= 1 { return nil }
        return CameraFocusArea(imageSize: size, center: center, size: isThere ? CGSize(width: frame[0], height: frame[1]) : usual(size), cameraReportedFocus: isThere)
    }

    /// Canon: lists of the areas' widths, heights and places, counted from the middle of the picture, upwards; then a bit for
    /// each area in focus, and for each selected. A mirrorless camera following a subject has one area and no bits.
    private static func canon(_ notes: Notes) -> CameraFocusArea? {
        let file = notes.makerFile ?? notes.exif
        guard let ifd = notes.makerFile?.firstIFD ?? notes.maker.map({ $0.start - file.base }),
              let info = file.entry(0x003C, at: ifd) ?? file.entry(0x0026, at: ifd), info.count >= 24 else { return nil }
        let at = file.base + info.offset, words = info.count / 2
        func word(_ index: Int) -> Int? { index < words ? file.u16(at + index * 2).map { Int(Int16(bitPattern: $0)) } : nil }
        // Its first number is its own length: not so in notes an editor moved without minding their offsets.
        guard let length = word(0), length == info.count, let areas = word(2), let used = word(3), let width = word(6), let height = word(7), areas > 0, areas < 5000, width > 0, height > 0, 8 + areas * 4 <= words else { return nil }
        func marked(_ list: Int) -> [Int] {
            let from = 8 + areas * 4 + list * ((areas + 15) / 16)
            return (0..<areas).filter { index in word(from + index / 16).map { UInt16(truncatingIfNeeded: $0) >> UInt16(index % 16) & 1 == 1 } ?? false }
        }
        let focused = marked(0), selected = marked(1), chosen = !focused.isEmpty ? focused : used == 1 ? [0] : selected.count == 1 ? selected : []
        let frames = chosen.compactMap { index -> CGRect? in
            guard let w = word(8 + index), let h = word(8 + areas + index), let x = word(8 + areas * 2 + index), let y = word(8 + areas * 3 + index), w > 0, h > 0 else { return nil }
            return CGRect(x: CGFloat(width) / 2 + CGFloat(x) - CGFloat(w) / 2, y: CGFloat(height) / 2 - CGFloat(y) - CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h))
        }
        guard let first = frames.first else { return nil }
        // Several in focus lie on the subject together.
        let all = frames.dropFirst().reduce(first) { $0.union($1) }, count = CGFloat(frames.count)
        return CameraFocusArea(imageSize: CGSize(width: width, height: height), center: CGPoint(x: frames.reduce(0) { $0 + $1.midX } / count, y: frames.reduce(0) { $0 + $1.midY } / count),
                               size: all.size, cameraReportedFocus: !focused.isEmpty)
    }

    /// Fujifilm: FocusPixel, in the pixels of the JPEG the notes are in (a RAF carries one, smaller than the raw picture).
    private static func fujifilm(_ notes: Notes) -> CameraFocusArea? {
        let file = notes.exif
        guard let note = notes.maker, note.start >= 0, note.start + 12 <= file.bytes.count, Array(file.bytes[note.start..<note.start + 8]) == Array("FUJIFILM".utf8),
              let width = file.numbers(0xA002, at: notes.exifIFD).first, let height = file.numbers(0xA003, at: notes.exifIFD).first, width > 0, height > 0 else { return nil }
        // Its places are counted from the note itself, always in this order of bytes.
        let maker = TIFF(file.bytes, base: note.start, little: true)
        guard let first = maker.u32(note.start + 8) else { return nil }
        let place = maker.numbers(0x1023, at: Int(first)); guard place.count >= 2, place[0] + place[1] > 0 else { return nil }
        let size = CGSize(width: width, height: height)
        return CameraFocusArea(imageSize: size, center: CGPoint(x: place[0], y: place[1]), size: usual(size), cameraReportedFocus: maker.numbers(0x1301, at: Int(first)).first == 0)
    }
    /// About as large as cameras' single areas are, where the notes do not say.
    private static func usual(_ size: CGSize) -> CGSize { CGSize(width: size.width / 24, height: size.width / 24) }

    /// The parts of a photo the notes are found through, whatever file it is.
    private struct Notes {
        /// What the photo is and how it is turned; its details; a file of the maker's own (CR3), or where the note starts.
        let main: TIFF, exif: TIFF, exifIFD: Int
        var makerFile: TIFF?
        var maker: (start: Int, count: Int)?

        init?(_ bytes: [UInt8]) {
            if let file = TIFF(bytes, base: 0) { self.init(file); return }
            if bytes.starts(with: [0xFF, 0xD8]) { guard let file = Self.jpeg(bytes, at: 0) else { return nil }; self.init(file); return }
            if bytes.starts(with: Array("FUJIFILMCCD-RAW".utf8)) {
                guard let start = Self.long(bytes, 84), let file = Self.jpeg(bytes, at: start) else { return nil }
                self.init(file); return
            }
            // CR3: boxes within boxes; Canon's own holds the photo's facts, its details and the maker's note, each a file of its own.
            guard bytes.count > 12, Array(bytes[4..<8]) == Array("ftyp".utf8), let movie = Self.boxes(bytes, 0..<bytes.count)["moov"] else { return nil }
            let own = Self.boxes(bytes, movie)["uuid"].map { Self.boxes(bytes, min($0.lowerBound + 16, $0.upperBound)..<$0.upperBound) } ?? [:]
            guard let first = own["CMT1"], let second = own["CMT2"], let third = own["CMT3"], let main = TIFF(bytes, base: first.lowerBound), let exif = TIFF(bytes, base: second.lowerBound),
                  let maker = TIFF(bytes, base: third.lowerBound) else { return nil }
            self.init(main: main, exif: exif, makerFile: maker)
        }
        private init(main: TIFF, exif: TIFF, makerFile: TIFF) { self.main = main; self.exif = exif; exifIFD = exif.firstIFD; self.makerFile = makerFile }
        private init?(_ file: TIFF) {
            guard let exif = file.entry(0x8769, at: file.firstIFD)?.offset else { return nil }
            main = file; self.exif = file; exifIFD = exif
            maker = file.entry(0x927C, at: exif).map { (file.base + $0.offset, $0.count) }
        }
        private static func long(_ bytes: [UInt8], _ at: Int) -> Int? {
            guard at >= 0, at + 4 <= bytes.count else { return nil }
            return bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        /// The details of a JPEG that starts here.
        private static func jpeg(_ bytes: [UInt8], at start: Int) -> TIFF? {
            guard start >= 0, start + 4 < bytes.count, bytes[start] == 0xFF, bytes[start + 1] == 0xD8 else { return nil }
            var at = start + 2
            while at + 10 < bytes.count, bytes[at] == 0xFF, bytes[at + 1] != 0xDA {
                let length = Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]); guard length >= 2 else { return nil }
                if bytes[at + 1] == 0xE1, Array(bytes[at + 4..<at + 10]) == Array("Exif\0\0".utf8) { return TIFF(bytes, base: at + 10) }
                at += 2 + length
            }
            return nil
        }
        /// The boxes in a part of the file, by name: what is in each.
        private static func boxes(_ bytes: [UInt8], _ part: Range<Int>) -> [String: Range<Int>] {
            var found: [String: Range<Int>] = [:], at = part.lowerBound
            while at + 8 <= part.upperBound, let size = long(bytes, at), size >= 8 {
                let end = min(at + size, part.upperBound), name = String(decoding: bytes[at + 4..<at + 8], as: UTF8.self)
                if found[name] == nil { found[name] = at + 8..<end }
                at += size
            }
            return found
        }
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
        /// A directory without a header of its own.
        init(_ bytes: [UInt8], base: Int, little: Bool) { self.bytes = bytes; self.base = base; self.little = little }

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
        /// An entry's whole numbers, a few of them.
        func numbers(_ tag: UInt16, at ifd: Int) -> [Int] {
            guard let total = u16(base + ifd), total < 2000 else { return [] }
            for at in stride(from: base + ifd + 2, to: base + ifd + 2 + Int(total) * 12, by: 12) where u16(at) == tag {
                guard let type = u16(at + 2), let count = u32(at + 4), count > 0, let raw = u32(at + 8), let unit = [3: 2, 4: 4][Int(type)] else { return [] }
                let few = min(Int(count), 8), from = Int(count) * unit <= 4 ? at + 8 : base + Int(raw)
                return (0..<few).compactMap { unit == 2 ? u16(from + $0 * 2).map(Int.init) : u32(from + $0 * 4).map(Int.init) }
            }
            return []
        }
        func text(_ tag: UInt16, at ifd: Int) -> String {
            guard let entry = entry(tag, at: ifd), entry.count < 200, base + entry.offset >= 0, base + entry.offset + entry.count <= bytes.count else { return "" }
            return String(decoding: bytes[base + entry.offset..<base + entry.offset + entry.count].prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
