import Darwin
import Foundation
import os

struct CSVTable: Sendable {
    struct Row: Sendable { let line: Int; let values: [String] }
    let headers: [String]
    let rows: [Row]
    let encoding: String
    var headerLine = 1
}

/// Bounded RFC 4180 parser: commas, escaped quotes, embedded CR/LF, BOM and strict row boundaries.
enum CSVReader {
    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw ObservationImportError.unsafeFile }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ObservationImportError.unsafeFile }
        defer { Darwin.close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw ObservationImportError.unsafeFile }
        guard before.st_size <= 50_000_000 else { throw ObservationImportError.limitExceeded }
        var data = Data(); var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            try Task.checkCancellation()
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
            guard data.count <= 50_000_000 else { throw ObservationImportError.limitExceeded }
        }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == after.st_size, Int64(data.count) == before.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw ObservationImportError.sourceChanged }
        // A download still in its zip is read as the CSV inside it, here, so checking the source again before writing sees
        // the same bytes.
        return ZipArchive.isZip(data) ? try ZipArchive.csv(in: data) : data
    }

    static func normalizeHeader(_ text: String) -> String {
        if let known = headers.withLock({ $0[text] }) { return known }
        let made = text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        // A file has some twenty columns, asked for again with every row.
        headers.withLock { if $0.count < 500 { $0[text] = made } }
        return made
    }
    private static let headers = OSAllocatedUnfairLock(initialState: [String: String]())

    /// The table, its column names checked unless the caller has another way to tell the columns (see `EBirdCSVLayout`).
    static func parse(_ data: Data) throws -> CSVTable { try checked(table(data)) }

    static func table(_ data: Data) throws -> CSVTable {
        guard data.count <= 50_000_000 else { throw ObservationImportError.limitExceeded }
        let text: String; let encoding: String
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            guard let decoded = String(data: data, encoding: .utf16) else { throw ObservationImportError.unsupportedEncoding }
            text = decoded; encoding = "UTF-16 BOM"
        } else {
            guard let decoded = String(data: data, encoding: .utf8) else { throw ObservationImportError.unsupportedEncoding }
            text = decoded.hasPrefix("\u{feff}") ? String(decoded.dropFirst()) : decoded; encoding = "UTF-8"
        }
        guard !text.contains("\0") else { throw ObservationImportError.invalid(L("文件含有无法识别的字符。")) }
        let bytes = Array(text.utf8)
        var records: [CSVTable.Row] = []; var fields: [String] = []; var field: [UInt8] = []
        var state = 0; var line = 1; var startLine = 1; var index = 0
        func finishField() throws {
            fields.append(String(decoding: field, as: UTF8.self)); field.removeAll(keepingCapacity: true)
            guard fields.count <= 256 else { throw ObservationImportError.limitExceeded }
        }
        func finishRecord() throws {
            try finishField()
            if fields.count != 1 || !fields[0].isEmpty { records.append(.init(line: startLine, values: fields)) }
            fields.removeAll(keepingCapacity: true)
            guard records.count <= 100_001 else { throw ObservationImportError.limitExceeded }
        }
        while index < bytes.count {
            if index % 65_536 == 0 { try Task.checkCancellation() }
            let byte = bytes[index]
            if state == 2 {
                if byte == 34 { state = 3 }
                else {
                    field.append(byte)
                    if byte == 10 || (byte == 13 && (index + 1 == bytes.count || bytes[index + 1] != 10)) { line += 1 }
                }
            } else if state == 3 && byte == 34 { field.append(34); state = 2 }
            else if byte == 44 { try finishField(); state = 0 }
            else if byte == 10 || byte == 13 {
                try finishRecord(); state = 0
                if byte == 13 && index + 1 < bytes.count && bytes[index + 1] == 10 { index += 1 }
                line += 1; startLine = line
            } else if state == 3 { throw ObservationImportError.malformed(line, L("引号位置有误。")) }
            else if byte == 34 {
                guard state == 0 && field.isEmpty else { throw ObservationImportError.malformed(line, L("引号位置有误。")) }
                state = 2
            } else { field.append(byte); state = 1 }
            guard field.count <= 1_000_000 else { throw ObservationImportError.limitExceeded }
            index += 1
        }
        guard state != 2 else { throw ObservationImportError.malformed(startLine, L("引号没有成对出现。")) }
        if !field.isEmpty || !fields.isEmpty || state != 0 { try finishRecord() }
        guard let first = records.first else { throw ObservationImportError.invalid(L("文件为空。")) }
        let headers = first.values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return CSVTable(headers: headers, rows: Array(records.dropFirst()), encoding: encoding, headerLine: first.line)
    }

    static func checked(_ table: CSVTable) throws -> CSVTable {
        let normalized = table.headers.map(normalizeHeader)
        guard normalized.allSatisfy({ !$0.isEmpty }), Set(normalized).count == normalized.count else {
            throw ObservationImportError.malformed(table.headerLine, L("表头为空或有重复的列名。"))
        }
        return table
    }
}
