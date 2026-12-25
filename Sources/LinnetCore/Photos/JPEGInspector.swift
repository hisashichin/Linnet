import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum JPEGInspector {
    /// Recursive enumeration skips symlinks and unrelated formats; ImageIO verifies the actual type.
    public static func scan(_ urls: [URL], recursively: Bool = true) throws -> JPEGScanResult {
        var result = JPEGScanResult()
        var candidates = Set<URL>()
        func visit(_ url: URL) throws {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
            guard values.isSymbolicLink != true else { throw PhotoImportError.unsafeFile }
            if values.isDirectory == true {
                let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                for child in children {
                    do {
                        let childValues = try child.resourceValues(forKeys: [.isDirectoryKey])
                        if childValues.isDirectory == true && !recursively { continue }
                        try visit(child)
                    } catch is CancellationError { throw CancellationError() }
                    catch PhotoImportError.tooManyFiles { throw PhotoImportError.tooManyFiles }
                    catch { result.issues.append(JPEGScanIssue(filename: child.lastPathComponent, message: error.localizedDescription)) }
                }
            } else if values.isRegularFile == true, ["jpg", "jpeg", "jpe"].contains(url.pathExtension.lowercased()) {
                candidates.insert(url.standardizedFileURL)
                guard candidates.count <= 10_000 else { throw PhotoImportError.tooManyFiles }
            } else { result.ignoredFiles += 1 }
        }
        for url in urls {
            do { try visit(url) }
            catch is CancellationError { throw CancellationError() }
            catch PhotoImportError.tooManyFiles { throw PhotoImportError.tooManyFiles }
            catch { result.issues.append(JPEGScanIssue(filename: url.lastPathComponent, message: error.localizedDescription)) }
        }
        for url in candidates.sorted(by: { $0.path < $1.path }) {
            try Task.checkCancellation()
            do { result.sources.append(try inspect(url)) }
            catch is CancellationError { throw CancellationError() }
            catch { result.issues.append(JPEGScanIssue(filename: url.lastPathComponent, message: error.localizedDescription)) }
        }
        return result
    }

    public static func inspect(_ url: URL) throws -> JPEGSource {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw PhotoImportError.unsafeFile }
        let digest = try digest(url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, WorkFormats.typeIdentifiers.contains(type) || UTType(type)?.conforms(to: .jpeg) == true else { throw PhotoImportError.notJPEG }
        guard CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.int64Value,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.int64Value,
              width > 0, height > 0, width <= 100_000, height <= 100_000 else { throw PhotoImportError.damagedJPEG }
        guard width * height <= 100_000_000 else { throw PhotoImportError.oversizedJPEG }
        // Force full pixel decoding; a small embedded thumbnail cannot prove the original is intact.
        guard CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw PhotoImportError.damagedJPEG }
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let rawTime = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
        let local = normalizedCapture(rawTime)
        let offset = local == nil ? nil : parseOffset(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
        let json = try JSONSerialization.data(withJSONObject: jsonValue(properties), options: [.sortedKeys])
        let metadata = JPEGMetadata(originalDateTime: rawTime, captureLocal: local, utcOffsetMinutes: offset,
            subsecond: exif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String,
            make: tiff[kCGImagePropertyTIFFMake as String] as? String, model: tiff[kCGImagePropertyTIFFModel as String] as? String,
            lens: exif[kCGImagePropertyExifLensModel as String] as? String, pixelWidth: width, pixelHeight: height,
            orientation: (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1,
            rawJSON: String(decoding: json, as: UTF8.self))
        return JPEGSource(id: UUID(), url: url, sha256: digest.hash, fileSize: digest.size, metadata: metadata)
    }

    /// The day a photo was taken (yyyy-MM-dd, the camera's own wall clock), read from its EXIF without decoding the image.
    public static func captureDay(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let local = normalizedCapture(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String) else { return nil }
        return String(local.prefix(10))
    }

    /// Wall-clock validation uses UTC only to validate calendar components, never to assign a timezone.
    static func normalizedCapture(_ raw: String?) -> String? {
        guard let raw, raw.range(of: "^[0-9]{4}:[0-9]{2}:[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$", options: .regularExpression) != nil else { return nil }
        let local = raw.prefix(10).replacingOccurrences(of: ":", with: "-") + "T" + raw.suffix(8)
        return (try? DataValidation.localTimestamp(local)) != nil ? local : nil
    }

    static func parseOffset(_ raw: String?) -> Int64? {
        guard let raw, raw.range(of: "^[+-][0-9]{2}:[0-5][0-9]$", options: .regularExpression) != nil else { return nil }
        let pieces = raw.dropFirst().split(separator: ":").compactMap { Int64($0) }
        let value = (pieces[0] * 60 + pieces[1]) * (raw.first == "-" ? -1 : 1)
        return (-840...840).contains(value) ? value : nil
    }

    private static func jsonValue(_ value: Any) -> Any {
        if let dict = value as? [String: Any] { return dict.mapValues(jsonValue) }
        if let array = value as? [Any] { return array.map(jsonValue) }
        if let data = value as? Data { return data.base64EncodedString() }
        if value is String || value is NSNumber || value is NSNull { return value }
        return String(describing: value)
    }

    static func digest(_ url: URL) throws -> (hash: String, size: Int64) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw PhotoImportError.unsafeFile }
        var hash = SHA256(); var count: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            try Task.checkCancellation()
            let bytes = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            guard bytes >= 0 else { if errno == EINTR { continue }; throw POSIXError(.EIO) }
            if bytes == 0 { break }
            hash.update(data: Data(buffer.prefix(bytes))); count += Int64(bytes)
        }
        guard count == info.st_size else { throw PhotoImportError.sourceChanged }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }

    public static func previewJPEG(_ url: URL, maxPixelSize: Int = 640) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixelSize] as CFDictionary) else { throw PhotoImportError.damagedJPEG }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw PhotoImportError.damagedJPEG }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PhotoImportError.damagedJPEG }
        return data as Data
    }
}
