import Foundation

public enum PhotoImportError: Error, LocalizedError, Sendable, Equatable {
    case unsafeFile, notJPEG, damagedJPEG, sourceChanged, missingPhotographer, unavailableSelection
    case invalidTemplate, invalidCorrection, missingAttribution, unverifiedDuplicate, tooManyFiles, busy, recoveryConflict, oversizedJPEG

    public var errorDescription: String? {
        switch self {
        case .unsafeFile: "文件或目录不安全：不读取符号链接，也不写入被重定向的资料库目录。"
        case .notJPEG: "文件内容不是支持的图片格式（\(WorkFormats.names)）。"
        case .damagedJPEG: "JPEG 不完整或无法解码。"
        case .oversizedJPEG: "JPEG 超过本版本单张 1 亿像素的解码上限，请先导出较小尺寸。"
        case .sourceChanged: "来源文件在预览后发生变化，请重新选择并检查。"
        case .missingPhotographer: "请明确选择此成片的摄影师。"
        case .unavailableSelection: "所选人物或设备已停用或不存在，请重新选择。"
        case .invalidTemplate: "命名模板无效。支持 date:yyyyMMdd、time:HHmmss、photographer、camera、originalStem、ext。"
        case .invalidCorrection: "修正时间请填写 yyyy-MM-ddTHH:mm:ss；时区偏移为 −840 至 840 分钟，可留空。"
        case .missingAttribution: "外部参考图片需要作者、来源网址、许可名称和许可网址。"
        case .unverifiedDuplicate: "已有同内容记录，但文件未就绪、缺失或校验失败，需先检查；本次不会覆盖。"
        case .tooManyFiles: "本批超过 10,000 个 JPEG，请分批选择。"
        case .busy: "另一个导入或恢复操作正在使用此资料库。"
        case .recoveryConflict: "恢复时发现路径或内容不一致，已保留现场，请检查导入记录。"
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

public struct PhotoImportBatch: Sendable, Identifiable {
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

public struct PhotoImportItem: Sendable, Identifiable {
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
