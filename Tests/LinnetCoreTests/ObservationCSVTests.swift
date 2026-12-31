import Foundation
import XCTest
@testable import LinnetCore

/// All sample records below are synthetic TEST FIXTURE data, unrelated to the user's locations/accounts.
final class ObservationCSVTests: XCTestCase {
    /// Kept with the library: a fingerprint written otherwise would have every record looked at anew.
    func testFingerprintsAndHeadersAreWrittenAsBefore() {
        XCTAssertEqual(ImportCanonical.hash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"); XCTAssertEqual(ImportCanonical.hex([0, 10, 255]), "000aff")
        for _ in 0..<2 { XCTAssertEqual(CSVReader.normalizeHeader("Taxonomic Order"), "taxonomicorder"); XCTAssertEqual(CSVReader.normalizeHeader("State/Province"), "stateprovince") }
    }
    func testRFC4180BOMUnicodeEscapedQuotesAndMultilineFields() throws {
        var row = CSVFixture.row(name: "Alcedo atthis")
        row["Observation Details"] = "[TEST FIXTURE] 中文, カワセミ \"quote\"\r\nsecond line"
        row["Checklist Comments"] = ""
        let data = Data([0xef, 0xbb, 0xbf]) + CSVFixture.data([row])
        let document = try ObservationCSVImporter.parse(data)
        XCTAssertEqual(document.format, .ebirdMyData)
        XCTAssertEqual(document.rows.count, 1)
        XCTAssertEqual(document.rows[0].observation?.description, row["Observation Details"])
        XCTAssertEqual(document.rows[0].observation?.count, .unknown)
        XCTAssertNil(document.rows[0].observation?.utcOffsetMinutes)
        XCTAssertEqual(document.rows[0].line, 2)
    }

    func testHeaderOrderDoesNotAffectPayloadAndSupportsUTF16() throws {
        let row = CSVFixture.row(name: "Alcedo atthis")
        let a = try ObservationCSVImporter.parse(CSVFixture.data([row]))
        let reversed = CSVFixture.headers.reversed().joined(separator: ",") + "\n" + CSVFixture.headers.reversed().map { CSVFixture.escape(row[$0] ?? "") }.joined(separator: ",")
        let b = try ObservationCSVImporter.parse(reversed.data(using: .utf16)!)
        XCTAssertEqual(a.rows[0].observation?.rawPayload, b.rows[0].observation?.rawPayload)
        XCTAssertEqual(b.encoding, "UTF-16 BOM")
        XCTAssertEqual(b.fieldMapping["submissionID"], "Submission ID")
    }

    func testStrictQuotesDuplicateHeadersEncodingAndColumnCounts() throws {
        for text in ["a,a\n1,2", "a,b\n\"unclosed,2", "a,b\n\"closed\"oops,2", "a,b\nab\"c,2"] {
            XCTAssertThrowsError(try CSVReader.parse(Data(text.utf8)))
        }
        XCTAssertThrowsError(try CSVReader.parse(Data([0xff, 0x80, 0x81])))
        let broken = CSVFixture.headers.joined(separator: ",") + "\nS_TEST,too few"
        let document = try ObservationCSVImporter.parse(Data(broken.utf8))
        XCTAssertNotNil(document.rows[0].issue)
        XCTAssertThrowsError(try CSVReader.parse(Data("a\nb\0c".utf8)))
    }

    func testDateAMPMUnknownTimeAndQuantitiesAreNotGuessed() throws {
        var am = CSVFixture.row(name: "Alcedo atthis"); am["Time"] = "12:01 AM"; am["Date"] = "10/18/2026"
        var pm = CSVFixture.row(name: "Vulpes vulpes", id: "S_TEST_2"); pm["Time"] = "12:01 PM"; pm["Count"] = "0"
        var none = CSVFixture.row(name: "Alcedo", id: "S_TEST_3"); none["Time"] = ""; none["Count"] = ""
        let rows = try ObservationCSVImporter.parse(CSVFixture.data([am, pm, none])).rows
        XCTAssertEqual(rows[0].observation?.observedTime, "00:01:00")
        XCTAssertEqual(rows[1].observation?.observedTime, "12:01:00")
        XCTAssertEqual(rows[0].observation?.observedOn, "2026-10-18")
        XCTAssertEqual(rows[1].observation?.count, .exact(0))
        XCTAssertNil(rows[2].observation?.observedTime)
        XCTAssertEqual(rows[2].observation?.count, .notRecorded)
        for (field, value) in [("Date", "2026-02-30"), ("Time", "25:10"), ("Count", "1.5"), ("Latitude", "91"), ("Number of Observers", "0")] {
            var invalid = am; invalid[field] = value
            XCTAssertNotNil(try ObservationCSVImporter.parse(CSVFixture.data([invalid])).rows[0].issue, field)
        }
    }

    /// Values near Int64.max were accepted, and an outing adding two of them, or a duration converted to Int, crashed
    /// every launch afterwards. The preview now stops them on their own row.
    func testCountsAndDurationsBeyondTheLimitsAreRowIssues() async throws {
        let base = CSVFixture.row(name: "Alcedo atthis")
        for (field, value, accepted) in [("Count", "10000000", true), ("Count", "10000001", false), ("Count", "9223372036854775807", false),
                                         ("Count", "99999999999999999999", false), ("Duration (Min)", "1440", true),
                                         ("Duration (Min)", "1441", false), ("Duration (Min)", "1e30", false)] {
            var row = base; row[field] = value
            let parsed = try ObservationCSVImporter.parse(CSVFixture.data([row])).rows[0]
            XCTAssertEqual(parsed.issue == nil, accepted, "\(field) \(value): \(parsed.issue ?? "")")
        }
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var huge = CSVFixture.row(name: "Alcedo atthis"); huge["Count"] = "9223372036854775807"
        var other = CSVFixture.row(name: "Alcedo atthis", id: "S_TEST_2"); other["Count"] = "1"
        let plan = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data([huge, other])))
        XCTAssertFalse(plan.canImport)
        try await f.store.close()
    }

    func testLifeListIsRecognizedSeparatelyAndCannotCreateObservationRows() throws {
        let file = try ObservationCSVImporter.parse(Data("Common Name,Scientific Name,Date,Location\nTEST FIXTURE,Alcedo atthis,2026-10-18,TEST FIXTURE\n".utf8))
        XCTAssertEqual(file.format, .ebirdLifeList)
        XCTAssertNil(file.rows[0].observation)
        XCTAssertNotNil(file.rows[0].issue)
        XCTAssertThrowsError(try ObservationCSVImporter.parse(Data("name,amount\nfoo,1".utf8)))
    }

    func testINaturalistCoordinatesPrivacyDateAndRawExtras() throws {
        var first = CSVFixture.inatRow()
        first["time_observed_at"] = "2026-10-18T09:10:11+09:00"
        first["coordinates_obscured"] = "true"; first["public_positional_accuracy"] = "30000"
        first["private_latitude"] = "35.123"; first["private_longitude"] = "139.456"
        let file = try ObservationCSVImporter.parse(CSVFixture.inatData([first]))
        XCTAssertEqual(file.format, .inaturalist)
        XCTAssertNil(file.rows[0].checklist)
        XCTAssertEqual(file.rows[0].observation?.utcOffsetMinutes, 540)
        XCTAssertEqual(file.rows[0].observation?.count, .notRecorded)
        XCTAssertEqual(file.rows[0].location?.coordinatePrecision, .obscured)
        XCTAssertEqual(file.rows[0].location?.accuracyMeters, 30000)
        XCTAssertTrue(file.rows[0].observation!.rawPayload.contains("private_latitude"))
        first["geoprivacy"] = "private"
        let privateRow = try ObservationCSVImporter.parse(CSVFixture.inatData([first])).rows[0]
        XCTAssertNil(privateRow.location?.latitude)
        XCTAssertNil(privateRow.location?.longitude)
        XCTAssertEqual(privateRow.location?.coordinatePrecision, .withheld)
        first["observed_on"] = "2026-10-19"
        XCTAssertNotNil(try ObservationCSVImporter.parse(CSVFixture.inatData([first])).rows[0].issue)
    }

    func testAFileThatIsNotADownloadSaysWhatItLacks() {
        func error(_ text: String) -> ObservationImportError? { do { _ = try ObservationCSVImporter.parse(Data(text.utf8)); return nil } catch { return error as? ObservationImportError } }
        XCTAssertEqual(error("Submission ID,Common Name,Count,Date\nS1,Kingfisher,1,2026-10-18\n"), .missingColumns(["Scientific Name"]))
        XCTAssertEqual(ObservationImportError.missingColumns(["Count", "Date"]).errorDescription, "缺少 Count、Date 列，请选择从 eBird 下载的完整 MyEBirdData（ZIP 或 CSV）。")
        XCTAssertEqual(error("name,price\nbook,3\n"), .unknownFormat); XCTAssertEqual(error("Date,amount\n2026-10-18,3\n"), .unknownFormat, "a column in common is no download")
    }

    /// A download with eBird's own rows: 19 to 23 columns, the trailing empty ones left out.
    private static let rows = [
        "S900000001,测试鸟甲,Parus cinereus,22294,X,CN-34,,L90000001,[TEST FIXTURE] 地点甲 (Place A),31.5,118.5,2026-01-08,07:00 AM,eBird - Traveling Count,90,1,2.499,,1",
        "S900000002,测试鸟乙,Ardeola bacchus,7775,X,CN-45,,L90000002,\"[TEST FIXTURE] 地点乙 (Place B, Town)\",22.5,108.5,2026-01-18,02:20 PM,eBird - Traveling Count,140,1,8.,,1",
        "S900000003,测试鸟丙,Anas platyrhynchos,554,12,JP-12,Chiba,L90000003,[TEST FIXTURE] 地点丙,-33.5,-103.5,2014-07-30,,eBird - Casual Observation,,0,,,1,,Flying quickly,,123 456",
        "S900000004,测试鸟丁,Columba livia (Feral Pigeon),1890,15,SG-,,L90000004,[TEST FIXTURE] 地点丁,35.5,139.5,2026-01-19,01:00 PM,eBird - Traveling Count,220,1,5.457,,1"]
    private static let japanese = "投稿ID、種名、学名、分類、カウント数、都道府県、位置情報ID、場所、緯度、経度、日付、時刻、プロトコル、所要時間（分）、報告された全観察データ、移動距離（km）、カバーした面積（ha）、観察者数、繁殖コード、観察内容、チェックリストのコメント、MLカタログ番号"
    private func parse(_ header: String?, _ rows: [String] = ObservationCSVTests.rows) throws -> ObservationImportFile { try ObservationCSVImporter.parse(Data(((header.map { [$0] } ?? []) + rows).joined(separator: "\n").utf8)) }

    /// Whatever language its header is in, whatever is wrong with it, or without one: the same records as under eBird's own
    /// English header, to the last byte of what is kept, so importing one after the other finds nothing changed.
    func testAHeaderInAnyLanguageReadsAsTheEnglishOne() throws {
        let english = try parse(EBirdCSVLayout.headers.joined(separator: ",")); XCTAssertEqual(english.rows.count, 4); XCTAssertEqual(english.rows.compactMap(\.issue), [])
        let headers: [(String, String?)] = [
            ("日文，用、分隔，少一列", Self.japanese), ("日文，逗号", Self.japanese.replacingOccurrences(of: "、", with: ",")),
            ("中文", "提交编号,常用名,学名,分类顺序,数量,省/州,县,地点编号,地点,纬度,经度,日期,时间,记录方式,时长（分钟）,报告全部观察,行进距离（公里）,覆盖面积（公顷）,观察者人数,繁殖代码,观察详情,清单备注,ML 目录号"),
            ("重名和空白", "ID,名前,名前,,,,,ID,,,,,,,,,,,"), ("只有一部分是英文", "Submission ID,種名,学名,分類,Count,都道府県"), ("英文但漏了 County", EBirdCSVLayout.headers.filter { $0 != "County" }.joined(separator: ",")), ("没有表头", nil)]
        for (what, header) in headers {
            let file = try parse(header); XCTAssertEqual(file.format, .ebirdMyData, what); XCTAssertEqual(file.rows.map(\.observation), english.rows.map(\.observation), what)
            XCTAssertEqual(file.rows.map(\.checklist), english.rows.map(\.checklist), what); XCTAssertEqual(file.rows.map(\.location), english.rows.map(\.location), what); XCTAssertEqual(file.rows.compactMap(\.issue), [], what)
            XCTAssertEqual(file.headers, EBirdCSVLayout.headers, what)
        }
        XCTAssertEqual(try parse(Self.japanese).rows.map(\.line), [2, 3, 4, 5]); XCTAssertEqual(try parse(nil).rows.first?.line, 1)
        XCTAssertEqual(english.rows[0].observation?.originalScientificName, "Parus cinereus"); XCTAssertEqual(english.rows[2].observation?.description, "Flying quickly"); XCTAssertEqual(english.rows[2].checklist?.observedTime, nil)
    }

    /// One row that does not fit refuses the whole file and says where: a column more, one less, one moved, or another way
    /// of writing a date or time. Nothing is read as its neighbour.
    func testARowThatDoesNotFitRefusesTheFileAndIsNamed() throws {
        func change(_ body: (inout [String]) -> Void) -> [String] { var fields = Self.rows[3].components(separatedBy: ","); body(&fields); return Array(Self.rows.prefix(3)) + [fields.joined(separator: ",")] }
        func error(_ rows: [String], header: String = ObservationCSVTests.japanese) -> ObservationImportError? { do { _ = try parse(header, rows); return nil } catch { return error as? ObservationImportError } }
        XCTAssertEqual(error(change { $0.remove(at: 6) }), .unfamiliarLayout(line: 5, "列数")); XCTAssertEqual(error(change { $0.insert("新", at: 6) }), .unfamiliarLayout(line: 5, "“地点号”"))
        XCTAssertEqual(error(change { $0.swapAt(9, 8) }), .unfamiliarLayout(line: 5, "“纬度”")); XCTAssertEqual(error(change { $0.swapAt(1, 2) }), .unfamiliarLayout(line: 5, "“学名”"))
        XCTAssertEqual(error(change { $0[11] = "2026年11月19日" }), .unfamiliarLayout(line: 5, "“日期”")); XCTAssertEqual(error(change { $0[11] = "19/11/2026" }), .unfamiliarLayout(line: 5, "“日期”")); XCTAssertEqual(error(change { $0[12] = "午後1:00" }), .unfamiliarLayout(line: 5, "“时刻”"))
        XCTAssertEqual(error(Self.rows, header: Self.japanese + "、新しい列、もう一つ"), .unfamiliarLayout(line: 1, "列数"), "a column the app does not know of")
        XCTAssertEqual(ObservationImportError.unfamiliarLayout(line: 5, "“日期”").errorDescription, "表头无法识别，第 5 行的“日期”也与 eBird 的格式不符，eBird 的导出格式可能有变更。")
        // Values out of range keep their own message, on their row, as under an English header.
        XCTAssertNotNil(try parse(Self.japanese, change { $0[9] = "95.5" }).rows[3].issue)
        // Any other table is still no download at all.
        XCTAssertEqual(error(["本,3"], header: "品名,価格"), .unknownFormat); XCTAssertEqual(error([], header: Self.japanese), .unknownFormat)
    }

    func testInconsistentChecklistFieldsAndSymlinkAreRejected() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let first = CSVFixture.row(name: "Alcedo atthis")
        var second = CSVFixture.row(name: "Vulpes vulpes"); second["Date"] = "2026-10-19"
        let file = try ObservationCSVImporter.parse(CSVFixture.data([first, second]))
        XCTAssertEqual(Set(file.rows.compactMap(\.issue)), ["同一份清单各行的 Date 不一致。"], "the column to put right is named"); XCTAssertEqual(file.rows.count, 2)
        let original = temp.url.appendingPathComponent("fixture.csv"), link = temp.url.appendingPathComponent("link.csv")
        try CSVFixture.data([first]).write(to: original)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        XCTAssertThrowsError(try ObservationCSVImporter.read(link))
        XCTAssertEqual(try ObservationCSVImporter.read(original).rows.count, 1)
    }

    func testOmittedTrailingOptionalColumnsAreEmptyButRequiredValuesRemainValidated() throws {
        let row = CSVFixture.row(name: "Alcedo atthis")
        let headers = CSVFixture.headers.joined(separator: ",")
        let short = CSVFixture.headers.prefix(19).map { CSVFixture.escape(row[$0] ?? "") }.joined(separator: ",")
        let file = try ObservationCSVImporter.parse(Data((headers + "\n" + short).utf8))
        XCTAssertNil(file.rows[0].issue)
        XCTAssertEqual(file.rows[0].observation?.count, .unknown)
        XCTAssertEqual(file.rows[0].observation?.description, "")
        XCTAssertEqual(file.rows[0].raw["ML Catalog Numbers"], "")
        XCTAssertEqual(file.rows[0].warnings.count, 1)
        let missingRequired = try ObservationCSVImporter.parse(Data((headers + "\n\"S_TEST\",\"TEST FIXTURE\"").utf8))
        XCTAssertNotNil(missingRequired.rows[0].issue)
        let tooMany = short + ",x,x,x,x,EXTRA"
        XCTAssertNotNil(try ObservationCSVImporter.parse(Data((headers + "\n" + tooMany).utf8)).rows[0].issue)
    }
}

enum CSVFixture {
    static let headers = ["Submission ID", "Common Name", "Scientific Name", "Taxonomic Order", "Count", "State/Province", "County", "Location ID", "Location", "Latitude", "Longitude", "Date", "Time", "Protocol", "Duration (Min)", "All Obs Reported", "Distance Traveled (km)", "Area Covered (ha)", "Number of Observers", "Breeding Code", "Observation Details", "Checklist Comments", "ML Catalog Numbers"]
    static func row(name: String, id: String = "S_TEST_1") -> [String: String] {
        ["Submission ID": id, "Common Name": "[TEST FIXTURE] 名前", "Scientific Name": name, "Count": "X", "Date": "2026-10-18", "Time": "09:10 AM", "Protocol": "[TEST FIXTURE]", "Location ID": "L_TEST", "Location": "[TEST FIXTURE] 地点", "Latitude": "35", "Longitude": "139", "Number of Observers": "2", "Observation Details": "[TEST FIXTURE] notes"]
    }
    static func escape(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    static func data(_ rows: [[String: String]]) -> Data { encode(rows, headers: headers) }
    static func encode(_ rows: [[String: String]], headers: [String]) -> Data {
        Data((headers.joined(separator: ",") + "\r\n" + rows.map { row in headers.map { escape(row[$0] ?? "") }.joined(separator: ",") }.joined(separator: "\r\n")).utf8)
    }
    static func inatRow(id: String = "123456789") -> [String: String] {
        ["id": id, "user_login": "inat_test_fixture", "user_id": "12345", "observed_on": "2026-10-18", "scientific_name": "Alcedo atthis", "taxon_id": "123", "latitude": "35", "longitude": "139", "place_guess": "[TEST FIXTURE]", "description": "[TEST FIXTURE]", "quality_grade": "research"]
    }
    static func inatData(_ rows: [[String: String]]) -> Data {
        encode(rows, headers: ["id", "user_login", "user_id", "observed_on", "time_observed_at", "scientific_name", "common_name", "taxon_id", "latitude", "longitude", "place_guess", "description", "quality_grade", "coordinates_obscured", "public_positional_accuracy", "geoprivacy", "taxon_geoprivacy", "private_latitude", "private_longitude"])
    }
}
