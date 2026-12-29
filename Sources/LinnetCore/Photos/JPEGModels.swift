import Foundation

public enum PhotoImportError: Error, LocalizedError, Sendable, Equatable {
    case unsafeFile, notJPEG, damagedJPEG, sourceChanged, missingPhotographer, unavailableSelection
    case invalidTemplate, invalidCorrection, missingAttribution, unverifiedDuplicate, tooManyFiles, busy, recoveryConflict, oversizedJPEG

    public var errorDescription: String? {
        switch self {
        case .unsafeFile: L("不支持此文件或文件夹。")
        case .notJPEG: L("文件内容不是支持的图片格式（\(WorkFormats.names)）。")
        case .damagedJPEG: L("图片不完整或无法读取。")
        case .oversizedJPEG: L("图片超过 1 亿像素，请导出较小的尺寸。")
        case .sourceChanged: L("文件已有变更，请重新选择。")
        case .missingPhotographer: L("请选择此成片的成员。")
        case .unavailableSelection: L("所选成员或相机已停用，请重新选择。")
        case .invalidTemplate: L("文件名格式无效。")
        case .invalidCorrection: L("修正时间请填写 yyyy-MM-ddTHH:mm:ss；时区偏移为 −840 至 840 分钟，可留空。")
        case .missingAttribution: L("外部参考图片需要作者、来源网址、许可名称和许可网址。")
        case .unverifiedDuplicate: L("已有相同的照片，但其文件缺失或损坏，请先检查。")
        case .tooManyFiles: L("每批最多 10,000 张，请分批选择。")
        case .busy: L("正在进行其他导入或恢复，请稍后重试。")
        case .recoveryConflict: L("恢复时发现文件不一致，未作更改。")
        }
    }
}

public struct JPEGMetadata: Codable, Equatable, Sendable {
    public let originalDateTime: String?
    public let captureLocal: String?
    public let utcOffsetMinutes: Int64?
    public let subsecond: String?
    public let make: String?
    public let model: String?
    public let lens: String?
    public let pixelWidth: Int64
    public let pixelHeight: Int64
    public let orientation: Int
    public let rawJSON: String

    /// The camera model in metadata kept as JSON (`rawJSON`), as read from the file.
    static func cameraModel(inJSON json: String) -> String? {
        let all = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        return (all?["{TIFF}"] as? [String: Any])?["Model"] as? String
    }
}

public struct JPEGSource: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let url: URL
    public let sha256: String
    public let fileSize: Int64
    public let metadata: JPEGMetadata
    public var filename: String { url.lastPathComponent }
}

public struct JPEGScanIssue: Sendable, Identifiable {
    public let id = UUID()
    public let filename: String
    public let message: String
}

public struct JPEGScanResult: Sendable {
    public var sources: [JPEGSource] = []
    public var issues: [JPEGScanIssue] = []
    public var ignoredFiles = 0
    public init() {}
}

public enum ImportCameraChoice: Codable, Equatable, Sendable {
    case automatic, unknown, device(UUID)
}

public struct ExternalPhotoAttribution: Codable, Equatable, Sendable {
    public var author = ""
    public var sourceURL = ""
    public var license = ""
    public var licenseURL = ""
    public init() {}
}

public struct JPEGImportDraft: Codable, Equatable, Sendable, Identifiable {
    public let source: JPEGSource
    public var id: UUID { source.id }
    public var included = true
    public var mediaRole: MediaRole = .personal
    public var photographerID: UUID?
    public var cameraChoice: ImportCameraChoice = .automatic
    public var correctedCaptureLocal = ""
    public var correctedOffsetMinutes: Int64?
    public var attribution = ExternalPhotoAttribution()
    public init(source: JPEGSource) { self.source = source }
}

public struct JPEGImportPreview: Sendable, Identifiable {
    public let id: UUID
    public let fields: PhotoFields?
    public let duplicatePhotoID: UUID?
    public let duplicateInBatch: Bool
    public let issue: String?
    /// The same bytes belong to a record whose file is gone, or to a photo removed earlier.
    public var restoresPhotoID: UUID? = nil
    public var isDuplicate: Bool { duplicatePhotoID != nil || duplicateInBatch }
    public var canImport: Bool { (fields != nil || restoresPhotoID != nil) && issue == nil && !isDuplicate }
}

public struct PhotoImportProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let filename: String
}

public struct PhotoImportBatch: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let status: String
    public let createdAt: String
    public let itemCount: Int
    public let readyCount: Int
    public let duplicateCount: Int
    public let failedCount: Int
    public let cancelledCount: Int
    public var needsRecovery: Bool { ["running", "interrupted", "needs_review"].contains(status) }
}

public struct PhotoImportItem: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let originalFilename: String
    public let relativePath: String?
    public let status: String
    public let message: String?
    /// The work it became, or for a duplicate the work already holding the same picture, so the import can be shown as photos.
    public var photoID: UUID? = nil
}

public struct PhotoImportResult: Sendable {
    public let batchID: UUID
    public let imported: Int
    public let duplicates: Int
    public let failed: Int
    public let cancelled: Bool
    public var restored = 0
}
