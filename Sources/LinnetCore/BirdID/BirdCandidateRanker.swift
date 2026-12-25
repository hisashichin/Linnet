import Foundation

public struct BirdCandidate: Equatable, Sendable, Identifiable {
    public let label: BirdSpeciesLabel
    /// The model's own score. Context never rewrites it.
    public let score: Double
    public let recordedOnOuting: Bool
    /// 1 where the species is known locally or no list is available.
    public let regionWeight: Double
    public var id: Int { label.index }
    var weight: Double { score * (recordedOnOuting ? BirdCandidateRanker.outingWeight : regionWeight) }
}

/// What the photo appears to show. This never hides a photo or confirms a species.
public enum BirdPresence: Equatable, Sendable {
    case likely
    case unsure
    case probablyNotBird(String)
}

public struct BirdSubjectEvidence: Codable, Equatable, Sendable {
    public let birdConfidence: Double
    public let otherAnimal: String?
    public let otherConfidence: Double
    public init(birdConfidence: Double, otherAnimal: String? = nil, otherConfidence: Double = 0) {
        self.birdConfidence = birdConfidence; self.otherAnimal = otherAnimal; self.otherConfidence = otherConfidence
    }
}

public enum BirdCandidateRanker {
    /// A species recorded on the same outing is this much more likely than one that was not.
    public static let outingWeight = 20.0

    /// Orders the model's candidates. Species outside `region` stay available unless the region list would leave nothing,
    /// and an outing record can lift a plausible candidate but not erase a confident different one.
    public static func rank(probabilities: [Float], labels: [BirdSpeciesLabel], region: BirdRegion? = nil,
                            outing: Set<String> = [], limit: Int = 5) throws -> [BirdCandidate] {
        guard probabilities.count == labels.count else { throw BirdModelError.unexpectedOutput }
        return rank(scores: probabilities.enumerated().map { BirdScore(index: $0.offset, value: $0.element) }, labels: labels, region: region, outing: outing, limit: limit)
    }

    static func rank(scores: [BirdScore], labels: [BirdSpeciesLabel], region: BirdRegion?, outing: Set<String>, limit: Int = 5) -> [BirdCandidate] {
        // The model knows four hybrids. They cannot be recorded as a species, so they are never offered.
        var pool = scores.filter { labels.indices.contains($0.index) && labels[$0.index].category != "hybrid" }
        if let region, !region.local.isEmpty {
            let possible = pool.filter { region.weight(labels[$0.index].ebirdCode) != nil || outing.contains(labels[$0.index].ebirdCode) }
            if !possible.isEmpty { pool = possible }
        }
        return pool.map { item in
            let code = labels[item.index].ebirdCode
            return BirdCandidate(label: labels[item.index], score: Double(item.value), recordedOnOuting: outing.contains(code), regionWeight: region?.weight(code) ?? 1)
        }
            .sorted { ($0.weight, -$0.id) > ($1.weight, -$1.id) }.prefix(limit).map { $0 }
    }

    public static func softmax(_ logits: [Float]) -> [Float] {
        guard let peak = logits.max(), peak.isFinite else { return logits.map { _ in 0 } }
        let values = logits.map { exp($0 - peak) }, sum = values.reduce(0, +)
        return values.map { $0 / sum }
    }

    /// The model has no "not a bird" class, so a high score alone is never enough.
    public static func presence(_ evidence: BirdSubjectEvidence, topScore: Double) -> BirdPresence {
        if let other = evidence.otherAnimal, evidence.otherConfidence >= 0.2, evidence.otherConfidence > evidence.birdConfidence {
            return .probablyNotBird(other)
        }
        return evidence.birdConfidence >= 0.05 && topScore >= 0.5 ? .likely : .unsure
    }
}
