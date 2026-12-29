import Foundation

public enum BrowseSortDirection: String, Codable, CaseIterable, Sendable {
    case ascending, descending
    public var sql: String { self == .ascending ? "ASC" : "DESC" }
}
public enum PhotoSortField: String, Codable, CaseIterable, Sendable { case captured, imported, rating, priority }
public enum JournalSortField: String, Codable, CaseIterable, Sendable { case observed, imported }

public enum TaxonomyLevel: String, Codable, CaseIterable, Sendable {
    case kingdom, phylum, className, order, family, genus
    public var title: String {
        switch self { case .kingdom: L("界"); case .phylum: L("门"); case .className: L("纲"); case .order: L("目"); case .family: L("科"); case .genus: L("属") }
    }
    var column: String { self == .className ? "class_name" : self == .order ? "order_name" : rawValue }
    public func value(in lineage: TaxonomicLineage) -> String? {
        switch self { case .kingdom: lineage.kingdom; case .phylum: lineage.phylum; case .className: lineage.className; case .order: lineage.orderName; case .family: lineage.family; case .genus: lineage.genus }
    }
}
public struct TaxonomyBrowseFilter: Codable, Equatable, Sendable {
    public var names: [TaxonomyLevel: Set<String>] = [:]
    public var search = ""
    public init() {}
    public var isActive: Bool { names.values.contains { !$0.isEmpty } || !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public func matches(_ fields: TaxonFields) -> Bool {
        for (level, selected) in names where !selected.isEmpty {
            guard let value = level.value(in: fields.lineage), selected.contains(value) else { return false }
        }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || TaxonomyLevel.allCases.compactMap { $0.value(in: fields.lineage) }.joined(separator: " ").localizedCaseInsensitiveContains(term)
    }
}

public struct BrowseDateRange: Codable, Equatable, Sendable {
    public var from = ""
    public var through = ""
    public init(from: String = "", through: String = "") { self.from = from; self.through = through }
    public var isActive: Bool { !from.isEmpty || !through.isEmpty }
    public func validate() throws {
        if !from.isEmpty { try DataValidation.date(from) }
        if !through.isEmpty { try DataValidation.date(through) }
        guard from.isEmpty || through.isEmpty || from <= through else { throw ObservationImportError.invalid(L("开始日期不能晚于结束日期。")) }
    }
}

/// Parameter-bound predicates shared by journal, map and photo reads. Empty sets mean unrestricted.
enum BrowseQuery {
    static func selection(_ column: String, values: [String], clauses: inout [String], bindings: inout [SQLiteValue]) {
        guard !values.isEmpty else { return }
        clauses.append(column + " IN (" + values.map { _ in "?" }.joined(separator: ",") + ")")
        bindings += values.sorted().map(SQLiteValue.text)
    }
    static func taxonomy(_ filter: TaxonomyBrowseFilter, alias: String, clauses: inout [String], bindings: inout [SQLiteValue]) {
        for level in TaxonomyLevel.allCases { selection(alias + "." + level.column, values: Array(filter.names[level] ?? []), clauses: &clauses, bindings: &bindings) }
        let term = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            let text = TaxonomyLevel.allCases.map { "COALESCE(\(alias).\($0.column),'')" }.joined(separator: "||' '||")
            clauses.append("instr(lower(\(text)),lower(?))>0"); bindings.append(.text(term))
        }
    }
}
