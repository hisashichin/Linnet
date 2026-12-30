@testable import LinnetCore
import XCTest

/// The Red List brought up to date from within the app: asked about once a day, fetched only when told to, and never half taken up.
@MainActor final class RedListUpdatesTests: XCTestCase {
    fileprivate actor Transport: TaxonomyHTTPTransport {
        var day = "2026-12-10", asked: [URL] = []
        func get(_ url: URL) async throws -> TaxonomyHTTPResponse { asked.append(url); return TaxonomyHTTPResponse(data: Data(#"{"title":"The IUCN Red List","pubDate":"\#(day)T00:00:00.000+00:00"}"#.utf8)) }
        func count() -> Int { asked.count }
    }
    private var suite = "", folder = URL(fileURLWithPath: "/")
    private var kept: URL { folder.appendingPathComponent("kept/red-list-birds.json") }
    override func setUp() async throws {
        suite = "red-list-" + UUID().uuidString; folder = TestFolder.url.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The tests run outside the app: the table is read where the app keeps a later one.
        try FileManager.default.copyItem(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LinnetApp/Resources/red-list-birds.json"), to: kept)
    }
    override func tearDown() async throws { UserDefaults.standard.removePersistentDomain(forName: suite) }
    private func make() throws -> (RedListUpdates, IUCNSync, Transport, TaxonomyHTTPClient) {
        let sync = IUCNSync(kept: kept), updates = RedListUpdates(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), sync: sync), transport = Transport()
        XCTAssertEqual(sync.birds.version, "2026-1"); updates.enabled = true
        return (updates, sync, transport, TaxonomyHTTPClient(transport: transport, interval: 0))
    }
    /// Eleven thousand birds as the Red List hands them out, Reed Bunting among them and rarer than it was.
    private func archive() throws -> Data {
        let numbers = [22721012] + Array(1...11_000), genus = "Avis"
        func word(_ n: Int) -> String { String(n).map { String(UnicodeScalar(UInt8(97 + ($0.wholeNumberValue ?? 0)))) }.joined() + "us" }
        let taxa = numbers.map { n in
            let bunting = n == 22721012, a = bunting ? "Emberiza" : genus, b = bunting ? "schoeniclus" : word(n)
            return "\(n)\t\(a) \(b) L.\tANIMALIA\tCHORDATA\tAVES\tX\tY\t\(a)\t\(b)\tL.\tspecies\t\taccepted\t\(n)\tx\thttps://www.iucnredlist.org/species/\(n)/7"
        }.joined(separator: "\n") + "\n22721012_1\tAnser serrirostris Swinhoe\tANIMALIA\t\t\t\t\t\t\t\t\t\tsynonym\t22721012\tx\t\n"
        let files = ["taxon.txt": taxa, "distribution.txt": numbers.map { "\($0)\t\tGlobal\tx\t\t\($0 == 22721012 ? "Vulnerable" : "Least Concern")\tPresent" }.joined(separator: "\n"),
                     "eml.xml": "<eml><pubDate>2026-12-10</pubDate>Version 2026-2. x</eml>"]
        let place = folder.appendingPathComponent("zip", isDirectory: true); try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: place.appendingPathComponent(name)) }
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); tool.currentDirectoryURL = place; tool.arguments = ["-q", "all.zip"] + files.keys.sorted(); try tool.run(); tool.waitUntilExit()
        return try Data(contentsOf: place.appendingPathComponent("all.zip"))
    }

    func testItIsAskedAboutOnceADayAndNotOffline() async throws {
        let (updates, _, transport, client) = try make(), now = Date()
        await updates.checkIfDue(offline: true, client: client, now: now); var asked = await transport.count(); XCTAssertEqual(asked, 0); XCTAssertNil(updates.newer)
        await updates.checkIfDue(offline: false, client: client, now: now); asked = await transport.count(); XCTAssertEqual(asked, 1); XCTAssertEqual(updates.newer, "2026-12-10"); XCTAssertNil(updates.step)
        await updates.checkIfDue(offline: false, client: client, now: now + 86_000); asked = await transport.count(); XCTAssertEqual(asked, 1)
        await updates.checkIfDue(offline: false, client: client, now: now + 86_500); asked = await transport.count(); XCTAssertEqual(asked, 2)
        // What was heard is still known at the next launch, without asking.
        let again = RedListUpdates(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), sync: IUCNSync(kept: kept)); XCTAssertEqual(again.newer, "2026-12-10")
    }
    func testAskedByHandItSaysWhenAllIsCurrent() async throws {
        let (updates, sync, transport, client) = try make(); await transport.set(sync.birds.published)
        updates.check(client: client); XCTAssertEqual(updates.step, .checking); await updates.settled()
        XCTAssertNil(updates.step); XCTAssertNil(updates.newer); XCTAssertNotNil(updates.foundCurrent); XCTAssertNil(updates.problem)
    }
    func testAnUpdateIsUsedAtOnceAndFromThenOn() async throws {
        let (updates, sync, _, client) = try make(), zip = try archive(), bunting = IUCNSpecies("Schoeniclus schoeniclus", code: "reebun"), goose = IUCNSpecies("Anser serrirostris"), wren = IUCNSpecies("Nannus troglodytes")
        sync.update([bunting, goose, wren], offline: false); let revision = sync.revision; XCTAssertEqual(sync.assessed, 2); XCTAssertEqual(sync.categories["Schoeniclus schoeniclus"], "LC")
        await updates.checkIfDue(offline: false, client: client)
        updates.fetch = { said in said(5, 10); return zip }
        updates.update(); XCTAssertTrue(updates.isUpdating); updates.update(); await updates.settled()
        XCTAssertNil(updates.problem); XCTAssertNil(updates.step); XCTAssertNil(updates.newer, "nothing left to mention"); XCTAssertEqual(updates.completed, 1); XCTAssertEqual(sync.birds.version, "2026-2")
        var status = sync.status(bunting); XCTAssertEqual(status?.category, "VU"); XCTAssertEqual(status?.listedName, "Emberiza schoeniclus")
        status = sync.status(goose); XCTAssertEqual(status?.isWithin, true); XCTAssertEqual(status?.category, "VU")
        status = sync.status(wren); XCTAssertEqual(status?.category, "LC", "what the archive says nothing about stays")
        XCTAssertGreaterThan(sync.revision, revision, "the pages read again"); XCTAssertEqual(sync.categories["Schoeniclus schoeniclus"], "VU")
        XCTAssertEqual(IUCNSync(kept: kept).birds.version, "2026-2")
    }
    /// The server drops the connection near the end more often than not: the download goes on from there, but not for ever, and not once stopped.
    func testALostConnectionIsGoneOnWith() async throws {
        let mark = Data("from here".utf8), lost = URLError(.networkConnectionLost, userInfo: [NSURLSessionDownloadTaskResumeData: mark]); var given: [Data?] = []
        let got = try await RedListDownload.goingOn(pause: .zero) { rest in given.append(rest); if given.count < 3 { throw lost }; return 7 }
        XCTAssertEqual(got, 7); XCTAssertEqual(given, [nil, mark, mark])
        given = []; do { _ = try await RedListDownload.goingOn(pause: .zero) { rest -> Int in given.append(rest); throw lost }; XCTFail() } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
        XCTAssertEqual(given.count, 5)
        for code in [URLError.Code.cancelled, .notConnectedToInternet] {
            given = []; do { _ = try await RedListDownload.goingOn(pause: .zero) { rest -> Int in given.append(rest); throw URLError(code) }; XCTFail() } catch {}
            XCTAssertEqual(given.count, 1)
        }
    }
    func testNothingIsTakenUpFromADownloadThatFailsOrIsStopped() async throws {
        let (updates, sync, _, client) = try make(), before = try Data(contentsOf: kept); await updates.checkIfDue(offline: false, client: client)
        updates.fetch = { _ in throw URLError(.networkConnectionLost) }; updates.update(); await updates.settled(); let lost = try XCTUnwrap(updates.problem)
        updates.fetch = { _ in Data("<html>".utf8) }; updates.update(); XCTAssertNil(updates.problem); await updates.settled(); XCTAssertNotNil(updates.problem); XCTAssertNotEqual(updates.problem, lost)
        updates.fetch = { _ in try await Task.sleep(for: .seconds(30)); return Data() }; updates.update(); updates.stop(); await updates.settled(); XCTAssertNil(updates.problem, "stopped by hand is no fault"); XCTAssertNil(updates.step)
        XCTAssertEqual(sync.birds.version, "2026-1"); XCTAssertEqual(try Data(contentsOf: kept), before); XCTAssertEqual(updates.newer, "2026-12-10", "still to be had"); XCTAssertEqual(updates.completed, 0)
    }
}
private extension RedListUpdatesTests.Transport { func set(_ day: String) { self.day = day } }
