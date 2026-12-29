import Foundation

/// The time zone a camera wrote with a photo's time (EXIF OffsetTimeOriginal, "+09:00"). macOS leaves it out of what it says
/// of a NEF, so it is read from the file's own table: most RAW kinds are laid out as a TIFF, with the EXIF table named in the
/// first. Anything else has none here.
enum RawTimeZone {
    static func read(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func bytes(_ at: UInt64, _ count: Int) -> [UInt8]? {
            guard (try? file.seek(toOffset: at)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
        guard let head = bytes(0, 8), head[0] == head[1], head[0] == 0x49 || head[0] == 0x4D else { return nil }
        let little = head[0] == 0x49
        func number(_ b: ArraySlice<UInt8>) -> UInt64 { (little ? Array(b.reversed()) : Array(b)).reduce(0) { $0 << 8 | UInt64($1) } }
        /// Where the value of `tag` is, by the table at `at`: its count, and its place (or the value itself, when it fits).
        func entry(_ tag: UInt64, _ at: UInt64) -> (count: UInt64, value: UInt64)? {
            guard let size = bytes(at, 2).map({ number($0[...]) }), size > 0, size < 1000, let table = bytes(at + 2, Int(size) * 12) else { return nil }
            for index in stride(from: 0, to: table.count, by: 12) where number(table[index..<index + 2]) == tag { return (number(table[index + 4..<index + 8]), number(table[index + 8..<index + 12])) }
            return nil
        }
        guard let exif = entry(0x8769, number(head[4..<8])), let zone = entry(0x9011, exif.value) ?? entry(0x9010, exif.value), (6...7).contains(zone.count),
              let text = bytes(zone.value, 6).map({ String(decoding: $0, as: UTF8.self) }) else { return nil }
        return isZone(text) ? text : nil
    }
    static func isZone(_ text: String) -> Bool { text.range(of: "^[+-][0-9]{2}:[0-9]{2}$", options: .regularExpression) != nil }
}
