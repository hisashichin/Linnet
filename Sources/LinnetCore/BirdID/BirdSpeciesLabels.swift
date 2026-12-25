import Foundation

/// One class of the installed bird model, tied to an eBird taxon when the model package was prepared.
public struct BirdSpeciesLabel: Codable, Equatable, Sendable, Identifiable {
    public let index: Int
    public let ebirdCode: String
    public let scientificName: String
    public let englishName: String
    public let category: String
    public var id: Int { index }

    public init(index: Int, ebirdCode: String, scientificName: String, englishName: String, category: String) {
        self.index = index; self.ebirdCode = ebirdCode; self.scientificName = scientificName
        self.englishName = englishName; self.category = category
    }
}

public struct BirdModelManifest: Codable, Equatable, Sendable {
    public let name: String
    public let version: String
    public let license: String
    public let attribution: String
    public let source: String
    public let weightsSHA256: String
    public let taxonomyVersion: String
    public let classCount: Int

    public init(name: String, version: String, license: String, attribution: String, source: String,
                weightsSHA256: String, taxonomyVersion: String, classCount: Int) {
        self.name = name; self.version = version; self.license = license; self.attribution = attribution
        self.source = source; self.weightsSHA256 = weightsSHA256; self.taxonomyVersion = taxonomyVersion; self.classCount = classCount
    }
}

public enum BirdModelError: Error, LocalizedError, Equatable, Sendable {
    case packageMissing, invalidLabels, unexpectedOutput, unreadableImage
    public var errorDescription: String? {
        switch self {
        case .packageMissing: L("未找到识鸟模型，请先安装模型文件。")
        case .invalidLabels: L("识鸟模型的物种名单不完整，无法使用。")
        case .unexpectedOutput: L("识鸟模型的输出与物种名单不一致。")
        case .unreadableImage: L("无法读取此照片。")
        }
    }
}

/// A prepared model folder that lives outside the library: the compiled model, its species list and its license.
public struct BirdModelPackage: Sendable {
    public let modelURL: URL
    public let manifest: BirdModelManifest
    public let labels: [BirdSpeciesLabel]

    public init(directory: URL) throws {
        let model = directory.appendingPathComponent("BirdTrace.mlmodelc", isDirectory: true)
        guard FileManager.default.fileExists(atPath: model.path),
              let manifestData = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
              let labelData = try? Data(contentsOf: directory.appendingPathComponent("species.json")) else { throw BirdModelError.packageMissing }
        let manifest = try JSONDecoder().decode(BirdModelManifest.self, from: manifestData)
        let labels = try JSONDecoder().decode([BirdSpeciesLabel].self, from: labelData)
        try Self.validate(labels, classCount: manifest.classCount)
        modelURL = model; self.manifest = manifest; self.labels = labels
    }

    static func validate(_ labels: [BirdSpeciesLabel], classCount: Int) throws {
        guard !labels.isEmpty, labels.count == classCount, Set(labels.map(\.ebirdCode)).count == labels.count,
              labels.enumerated().allSatisfy({ $0.offset == $0.element.index && !$0.element.ebirdCode.isEmpty && !$0.element.scientificName.isEmpty })
        else { throw BirdModelError.invalidLabels }
    }
}
