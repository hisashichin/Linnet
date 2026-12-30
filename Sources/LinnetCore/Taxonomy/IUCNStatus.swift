import Foundation

/// A species' global IUCN Red List status: the category (LC, NT, VU, EN, CR, EW, EX, DD; NE when the Red List does not assess it by
/// itself) and its page. `listedName` is the Red List's own name when it differs from eBird's.
public struct IUCNStatus: Equatable, Sendable {
    public let category: String
    public let url: URL?
    public let listedName: String?
    /// The status is that of `listedName`, a wider species the Red List counts this one under.
    public let isWithin: Bool
    public init(category: String, url: URL? = nil, listedName: String? = nil, isWithin: Bool = false) { self.category = category; self.url = url; self.listedName = listedName; self.isWithin = isWithin }
    public var isAssessed: Bool { category != "NE" }
    /// How grave a category is, LC 1 up to EX 7; DD, NE and anything else have none, so they sort after every graded one.
    public static func severity(_ category: String) -> Int? {
        ["LC": 1, "NT": 2, "VU": 3, "EN": 4, "CR": 5, "EW": 6, "EX": 7][category]
    }
}
