import Compression
import Foundation

/// Reads the one CSV of a download archive: eBird sends MyEBirdData.csv inside a zip, which only some browsers unpack. And
/// the few files wanted of the Red List's (`RedListArchive`).
/// Stored and deflated entries; no encryption, no split or zip64 archives. Nothing is written to disk.
enum ZipArchive {
    static func isZip(_ data: Data) -> Bool { data.starts(with: [0x50, 0x4b, 0x03, 0x04]) }

    private struct Entry { let name: String; let method: Int; let flags: Int; let crc: UInt32; let packed: Int; let size: Int; let offset: Int }

    /// The archive's CSV: MyEBirdData.csv when it is there, else the only one.
    static func csv(in data: Data, limit: Int = 50_000_000) throws -> Data {
        let bytes = [UInt8](data)
        let files = try entries(bytes).filter { entry in
            let name = (entry.name as NSString).lastPathComponent
            return name.lowercased().hasSuffix(".csv") && !name.hasPrefix(".") && !entry.name.hasPrefix("__MACOSX/")
        }
        let chosen = files.first { ($0.name as NSString).lastPathComponent.lowercased() == "myebirddata.csv" } ?? (files.count == 1 ? files[0] : nil)
        guard let chosen else { throw ObservationImportError.invalid(files.isEmpty ? L("压缩包中没有 CSV 文件。") : L("压缩包中有多个 CSV 文件，请解压后选择 MyEBirdData.csv。")) }
        return Data(try unpack(chosen, bytes, limit: limit))
    }
    /// The files of these names that are in the archive, by name; nothing else is unpacked.
    static func files(_ names: Set<String>, in data: Data, limit: Int) throws -> [String: [UInt8]] {
        let bytes = [UInt8](data)
        return try entries(bytes).filter { names.contains($0.name) }.reduce(into: [:]) { $0[$1.name] = try unpack($1, bytes, limit: limit) }
    }

    private static func damaged() -> ObservationImportError { .invalid(L("压缩包已损坏或格式不受支持，请重新下载。")) }
    private static func u16(_ b: [UInt8], _ i: Int) throws -> Int {
        guard i >= 0, i + 2 <= b.count else { throw damaged() }
        return Int(b[i]) | Int(b[i + 1]) << 8
    }
    private static func u32(_ b: [UInt8], _ i: Int) throws -> Int { try u16(b, i) | u16(b, i + 2) << 16 }

    private static func entries(_ b: [UInt8]) throws -> [Entry] {
        // The end record is last, before a comment of at most 64 KB.
        var end = b.count - 22
        let first = max(0, end - 65_535)
        while end >= first, try u32(b, end) != 0x0605_4b50 { end -= 1 }
        guard end >= first else { throw damaged() }
        let count = try u16(b, end + 10)
        var at = try u32(b, end + 16), result: [Entry] = []
        for _ in 0..<count {
            guard try u32(b, at) == 0x0201_4b50 else { throw damaged() }
            let nameLength = try u16(b, at + 28), skip = try u16(b, at + 30) + u16(b, at + 32)
            guard at + 46 + nameLength <= b.count else { throw damaged() }
            result.append(Entry(name: String(decoding: b[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self), method: try u16(b, at + 10), flags: try u16(b, at + 8),
                                crc: UInt32(try u32(b, at + 16)), packed: try u32(b, at + 20), size: try u32(b, at + 24), offset: try u32(b, at + 42)))
            at += 46 + nameLength + skip
        }
        return result
    }

    private static func unpack(_ entry: Entry, _ b: [UInt8], limit: Int) throws -> [UInt8] {
        guard entry.size <= limit else { throw ObservationImportError.limitExceeded }
        guard entry.flags & 1 == 0, try u32(b, entry.offset) == 0x0403_4b50 else { throw damaged() }
        let start = try entry.offset + 30 + u16(b, entry.offset + 26) + u16(b, entry.offset + 28)
        guard start + entry.packed <= b.count else { throw damaged() }
        let packed = Array(b[start..<(start + entry.packed)])
        let output: [UInt8]
        switch entry.method {
        case 0: output = packed
        case 8:
            // One byte more than declared, so an entry that unpacks to more than it says is refused rather than cut.
            var buffer = [UInt8](repeating: 0, count: entry.size + 1)
            let written = compression_decode_buffer(&buffer, buffer.count, packed, packed.count, nil, COMPRESSION_ZLIB)
            guard written == entry.size else { throw damaged() }
            buffer.removeLast(buffer.count - written); output = buffer
        default: throw damaged()
        }
        guard output.count == entry.size, crc32(output) == entry.crc else { throw damaged() }
        return output
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        // By pointers: the Red List's files are a hundred megabytes and more.
        bytes.withUnsafeBufferPointer { bytes in table.withUnsafeBufferPointer { table in
            var crc: UInt32 = 0xffff_ffff
            for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8) }
            return crc ^ 0xffff_ffff
        } }
    }
    private static let table: [UInt32] = (0..<256).map { index in (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xedb8_8320 ^ (value >> 1) : value >> 1 } }
}
