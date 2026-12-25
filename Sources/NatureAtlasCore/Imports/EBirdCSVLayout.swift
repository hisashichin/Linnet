import Foundation

/// MyEBirdData read by its columns' places and contents, for a file whose header names cannot be used: since 2026-12 eBird
/// writes them in the website's language, with a separator of that language, and one left out. The rows are the same in
/// every language, and each column has a shape of its own; a file is taken this way only when every row fits, so a
/// column added, left out or moved is refused and named, never read as its neighbour.
enum EBirdCSVLayout {
    /// The columns in eBird's order, under the names everything else here knows them by: the same checklist exported under
    /// another language's header is the same record, not a changed one.
    static let headers = ["Submission ID", "Common Name", "Scientific Name", "Taxonomic Order", "Count", "State/Province", "County", "Location ID", "Location", "Latitude", "Longitude", "Date",
                          "Time", "Protocol", "Duration (Min)", "All Obs Reported", "Distance Traveled (km)", "Area Covered (ha)", "Number of Observers", "Breeding Code", "Observation Details", "Checklist Comments", "ML Catalog Numbers"]
    /// Trailing empty columns are left out of a row; the number of observers is always there.
    private static let shortest = 19

    /// What a column must look like, and what the app calls it when one does not. Columns of free text are not listed.
    private static let shapes: [(column: Int, title: String, pattern: String)] = [
        (0, "清单号", "^S[0-9]+$"), (2, "学名", "^[A-Z][\\u0020-\\u024F\\u00D7]+$"), (3, "分类顺序", "^[0-9]*\\.?[0-9]*$"), (4, "数量", "^(X|[0-9]*)$"), (5, "省 / 州代码", "^([A-Z]{2}-[A-Z0-9]*)?$"),
        (7, "地点号", "^L[0-9]+$"), (9, "纬度", "^-?[0-9]{1,2}(\\.[0-9]+)?$"), (10, "经度", "^-?[0-9]{1,3}(\\.[0-9]+)?$"), (11, "日期", "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"),
        (12, "时刻", "^([0-9]{1,2}:[0-9]{2}( [AP]M)?)?$"), (14, "时长", "^[0-9]*$"), (15, "是否完整清单", "^[01]?$"), (16, "距离", "^[0-9]*\\.?[0-9]*$"), (17, "面积", "^[0-9]*\\.?[0-9]*$"),
        (18, "观察者人数", "^[0-9]*$"), (22, "ML 目录号", "^[0-9 ]*$")]

    /// The first thing in a row that is not MyEBirdData's, or nil when the row fits.
    private static func misfit(_ values: [String]) -> String? {
        if values.count < shortest || values.count > headers.count { return L("列数") }
        for shape in shapes where shape.column < values.count {
            if values[shape.column].trimmingCharacters(in: .whitespaces).range(of: shape.pattern, options: .regularExpression) == nil { return L("“\(L(text: shape.title))”") }
        }
        return nil
    }

    /// How many columns the header names, whatever it puts between them.
    private static func named(_ header: [String]) -> Int { header.reduce(0) { $0 + $1.split(whereSeparator: { "、，;；\t|".contains($0) }).count } }

    /// The same table under the known names, when every row fits; otherwise why not, for a file that is MyEBirdData by its
    /// checklist numbers, and nil for any other.
    static func fitted(_ table: CSVTable) -> Result<CSVTable, ObservationImportError>? {
        // A file that begins with a checklist has no header at all: its first line is a record.
        let headless = misfit(table.headers) == nil, rows = (headless ? [CSVTable.Row(line: table.headerLine, values: table.headers)] : []) + table.rows
        guard !rows.isEmpty else { return nil }
        for row in rows {
            if let reason = misfit(row.values) {
                let checklists = rows.filter { $0.values.first?.range(of: "^S[0-9]+$", options: .regularExpression) != nil }.count
                return checklists * 2 > rows.count ? .failure(.unfamiliarLayout(line: row.line, reason)) : nil
            }
        }
        if !headless, named(table.headers) > headers.count { return .failure(.unfamiliarLayout(line: table.headerLine, L("列数"))) }
        return .success(CSVTable(headers: headers, rows: rows, encoding: table.encoding, headerLine: table.headerLine))
    }
}
