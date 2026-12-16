import Foundation
import XCTest
@testable import NatureAtlasCore

private actor IUCNTransportStub: IUCNTransport {
    var responses: [URL: [(Int, Data)]]
    var sent: [(URL, String)] = []
    init(_ responses: [String: [(Int, String)]]) {
        self.responses = Dictionary(uniqueKeysWithValues: responses.map { (URL(string: $0.key)!, $0.value.map { ($0.0, Data($0.1.utf8)) }) })
    }
    func get(_ url: URL, authorization: String) async throws -> (status: Int, data: Data) {
        sent.append((url, authorization))
        guard var list = responses[url], !list.isEmpty else { throw URLError(.notConnectedToInternet) }
        let next = list.removeFirst(); responses[url] = list
        return next
    }
    func requests() -> [(URL, String)] { sent }
}

private final class Clock: @unchecked Sendable { var date = Date(timeIntervalSince1970: 1_800_000_000) }

final class IUCNStatusTests: XCTestCase {
    let taxon = "https://api.iucnredlist.org/api/v4/taxa/scientific_name?genus_name=Ardea&species_name=alba"
    let assessment = "https://api.iucnredlist.org/api/v4/assessment/12345"
    let taxonBody = """
    {"taxon":{"scientific_name":"Ardea alba"},"assessments":[
      {"assessment_id":999,"year_published":"2016","latest":false,"red_list_category_code":"LC","url":"https://www.iucnredlist.org/species/old","scopes":[{"code":"1","description":{"en":"Global"}}]},
      {"assessment_id":555,"year_published":"2021","latest":true,"red_list_category_code":"NT","scopes":[{"code":"2","description":{"en":"Europe"}}]},
      {"assessment_id":12345,"year_published":"2019","latest":true,"red_list_category_code":"LC","url":"https://www.iucnredlist.org/species/22697043/155468693","scopes":[{"code":"1","description":{"en":"Global"}}]}
    ]}
    """
    let assessmentBody = #"{"assessment_id":12345,"population_trend":{"code":"0","description":{"en":"Increasing"}},"red_list_category":{"code":"LC"}}"#

    func directory() throws -> URL {
        let url = TestFolder.url.appendingPathComponent("IUCN-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheLatestGlobalAssessmentGivesTheCategoryTrendAndYear() async throws {
        let transport = IUCNTransportStub([taxon: [(200, taxonBody)], assessment: [(200, assessmentBody)]])
        let clock = Clock()
        let store = IUCNStatusStore(directory: try directory(), transport: transport, now: { clock.date })
        let status = try await store.status("Ardea  alba", token: " secret ")
        XCTAssertEqual(status?.category, "LC")
        XCTAssertEqual(status?.trend, .increasing)
        XCTAssertEqual(status?.yearPublished, "2019")
        XCTAssertEqual(status?.url?.absoluteString, "https://www.iucnredlist.org/species/22697043/155468693")
        let sent = await transport.requests()
        XCTAssertEqual(sent.map(\.1), ["Bearer secret", "Bearer secret"])
        XCTAssertTrue(sent.allSatisfy { $0.0.host == "api.iucnredlist.org" })
    }

    func testAKeptStatusIsUsedUntilItIsHalfAYearOldAndKeptWhenARefreshFails() async throws {
        let transport = IUCNTransportStub([taxon: [(200, taxonBody), (503, "")], assessment: [(200, assessmentBody)]])
        let clock = Clock(), folder = try directory()
        let store = IUCNStatusStore(directory: folder, transport: transport, now: { clock.date })
        _ = try await store.status("Ardea alba", token: "secret")
        clock.date += 30 * 86_400
        // A new store reads the status from disk without asking again.
        let reopened = IUCNStatusStore(directory: folder, transport: transport, now: { clock.date })
        let cached = await reopened.cached("Ardea alba")
        XCTAssertEqual(cached?.category, "LC")
        // A fresh status does not read the token: reading the keychain may ask the person.
        let asked = Clock(); asked.date = .distantPast
        _ = try await reopened.status("Ardea alba", token: { asked.date = .distantFuture; return "secret" })
        XCTAssertEqual(asked.date, .distantPast)
        var count = await transport.requests().count
        XCTAssertEqual(count, 2)
        clock.date += 200 * 86_400
        let stale = try await reopened.status("Ardea alba", token: "secret")
        XCTAssertEqual(stale?.category, "LC")
        count = await transport.requests().count
        XCTAssertEqual(count, 3)
    }

    func testAnUnknownSpeciesIsNotAssessedAndOddNamesAreNotSent() async throws {
        let transport = IUCNTransportStub([taxon: [(404, #"{"error":"Not found"}"#)]])
        let store = IUCNStatusStore(directory: try directory(), transport: transport)
        let status = try await store.status("Ardea alba", token: "secret")
        XCTAssertEqual(status?.category, "NE")
        XCTAssertEqual(status?.isAssessed, false)
        let none = try await store.status("Ardea alba modesta", token: "secret")
        XCTAssertNil(none)
        let odd = try await store.status("Ardea alba&x=1", token: "secret")
        XCTAssertNil(odd)
        let count = await transport.requests().count
        XCTAssertEqual(count, 1)
    }

    func testAMissingOrRefusedTokenIsReported() async throws {
        let transport = IUCNTransportStub([taxon: [(401, ""), (401, "")]])
        let store = IUCNStatusStore(directory: try directory(), transport: transport)
        do { _ = try await store.status("Ardea alba", token: nil); XCTFail() } catch { XCTAssertEqual(error as? IUCNError, .noKey) }
        do { _ = try await store.status("Ardea alba", token: "secret"); XCTFail() } catch { XCTAssertEqual(error as? IUCNError, .rejectedKey) }
        let sent = await transport.requests()
        XCTAssertEqual(sent.map(\.1), ["Bearer secret", "secret"])
    }

    func testABatchAsksOnlyForWhatIsMissingOrOld() async throws {
        let transport = IUCNTransportStub([taxon: [(200, taxonBody), (200, taxonBody)], assessment: [(200, assessmentBody), (200, assessmentBody)]])
        let clock = Clock()
        let store = IUCNStatusStore(directory: try directory(), transport: transport, now: { clock.date })
        var due = await store.due(["Ardea alba", "ardea ALBA", "Ardea alba modesta", "Egretta garzetta"])
        XCTAssertEqual(due, ["Ardea alba", "Egretta garzetta"])
        _ = try await store.status("Ardea alba", token: "secret")
        due = await store.due(["Ardea alba", "Egretta garzetta"])
        XCTAssertEqual(due, ["Egretta garzetta"])
        let summary = await store.summary(["Ardea alba", "Egretta garzetta"])
        XCTAssertEqual(summary.kept, 1); XCTAssertEqual(summary.latest, clock.date)
        // "立即更新" asks again although the kept status is fresh.
        _ = try await store.status("Ardea alba", force: true, token: { "secret" })
        let count = await transport.requests().count
        XCTAssertEqual(count, 4)
        clock.date += 200 * 86_400
        due = await store.due(["Ardea alba"])
        XCTAssertEqual(due, ["Ardea alba"])
    }

    func testCategoriesAreReadBackAndGradedByHowGraveTheyAre() async throws {
        let transport = IUCNTransportStub([taxon: [(200, taxonBody)], assessment: [(200, assessmentBody)]])
        let store = IUCNStatusStore(directory: try directory(), transport: transport)
        _ = try await store.status("Ardea alba", token: "secret")
        let categories = await store.categories(["Ardea alba", "Egretta garzetta"])
        XCTAssertEqual(categories, ["Ardea alba": "LC"])
        let graded = ["LC", "NT", "VU", "EN", "CR", "EW", "EX"].compactMap(IUCNStatus.severity)
        XCTAssertEqual(graded, graded.sorted()); XCTAssertEqual(graded.count, 7)
        XCTAssertNil(IUCNStatus.severity("DD")); XCTAssertNil(IUCNStatus.severity("NE"))
    }

    func testANameTheRedListDoesNotUseIsTriedUnderItsListedName() async throws {
        let ebird = "https://api.iucnredlist.org/api/v4/taxa/scientific_name?genus_name=Schoeniclus&species_name=personatus"
        let first = "https://api.iucnredlist.org/api/v4/taxa/scientific_name?genus_name=Emberiza&species_name=personata"
        let body = #"{"assessments":[{"assessment_id":7,"year_published":"2016","latest":true,"red_list_category_code":"LC","scopes":[{"code":"1"}]}]}"#
        let transport = IUCNTransportStub([ebird: [(404, "")], first: [(200, body)],
                                           "https://api.iucnredlist.org/api/v4/assessment/7": [(200, #"{"population_trend":{"description":{"en":"Decreasing"}}}"#)]])
        let folder = try directory()
        // A status kept before the names were known (not found, nothing else tried) is asked for again.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(IUCNStatus(category: "NE", trend: nil, yearPublished: nil, url: nil, fetchedAt: Date()))
            .write(to: folder.appendingPathComponent("Schoeniclus_personatus.json"))
        let store = IUCNStatusStore(directory: folder, transport: transport)
        let due = await store.due(["Schoeniclus personatus"])
        XCTAssertEqual(due, ["Schoeniclus personatus"])
        // Without force too: the batch asks the same way it decides what is due.
        let status = try await store.status("Schoeniclus personatus", token: { "secret" })
        XCTAssertEqual(status?.category, "LC"); XCTAssertEqual(status?.trend, .decreasing)
        XCTAssertEqual(status?.listedName, "Emberiza personata")
        let after = await store.due(["Schoeniclus personatus"])
        XCTAssertEqual(after, [])
    }

    /// AviList's table gives a species' category by its own scientific name, or by the Red List's name for it, and gives
    /// none for a species it has no category for; what it gives is marked as AviList's.
    func testAviListGivesCategoriesByNameOrTheRedListsNameAndNothingElse() throws {
        let data = Data(#"{"version":"AviList v2026","categories":{"Ardea alba":"LC","Corvus torquatus":"VU","Larus ridibundus":"LC"}}"#.utf8)
        let table = try AviListStatuses(data: data)
        XCTAssertEqual(table.version, "AviList v2026"); XCTAssertEqual(table.count, 3)
        XCTAssertEqual(table.status("Ardea alba")?.category, "LC")
        XCTAssertEqual(table.status("Ardea alba")?.source, .aviList)
        XCTAssertNil(table.status("Ardea alba")?.listedName)
        XCTAssertEqual(table.status("Corvus torquatus")?.category, "VU")
        // Chroicocephalus ridibundus is listed by the Red List as Larus ridibundus.
        XCTAssertEqual(table.status("Chroicocephalus ridibundus")?.listedName, "Larus ridibundus")
        XCTAssertNil(table.status("Egretta garzetta"))
        XCTAssertNil(table.status("Ardea"))
        XCTAssertNil(AviListStatuses.empty.status("Ardea alba"))
    }

    /// The table that comes with the app reads, and gives the categories checked against the Red List for this atlas.
    func testTheAviListTableThatComesWithTheAppReads() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NatureAtlasApp/Resources/avilist-iucn.json")
        let table = try AviListStatuses(data: Data(contentsOf: url))
        XCTAssertEqual(table.version, "AviList v2026")
        XCTAssertGreaterThan(table.count, 10_000)
        XCTAssertEqual(table.status("Aythya ferina")?.category, "VU")
        XCTAssertEqual(table.status("Calidris alpina")?.category, "NT")
        XCTAssertEqual(table.status("Saundersilarus saundersi")?.category, "VU")
        // Vega Gull has no category of its own; the Red List's name for it gives one.
        XCTAssertEqual(table.status("Larus vegae")?.listedName, "Larus argentatus")
        // Little Egret is drawn differently by eBird and BirdLife: AviList gives none.
        XCTAssertNil(table.status("Egretta garzetta"))
    }
}
