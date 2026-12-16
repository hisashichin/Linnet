import NatureAtlasCore
import XCTest

final class OrganizePageTests: XCTestCase {
    private func counts(_ values: [InboxCategory: Int]) -> [InboxCategory: Int] { values }

    func testTheMostPressingItemIsShownWhenNoneIsPicked() {
        XCTAssertEqual(OrganizeSection.first(counts: counts([.sourceConflicts: 2, .unidentifiedPhotos: 13, .pendingMappings: 1])), .unidentified)
        XCTAssertEqual(OrganizeSection.first(counts: counts([.sourceConflicts: 2, .pendingMappings: 1, .unassociatedPhotos: 9])), .mappings)
        XCTAssertEqual(OrganizeSection.first(counts: counts([.sourceConflicts: 2, .importIssues: 1])), .importIssues)
        XCTAssertEqual(OrganizeSection.first(counts: counts([.unlinkedObservations: 57])), .unidentified, "nothing left: the latest works, for a look back")
        // In the column's order: works not found and old copies come before the names.
        XCTAssertEqual(OrganizeSection.first(counts: counts([.pendingMappings: 1]), missingWorks: 2), .missingWorks)
        XCTAssertEqual(OrganizeSection.first(counts: counts([.pendingMappings: 1]), leftoverCopies: 10), .leftoverCopies)
        XCTAssertEqual(OrganizeSection.first(counts: counts([.unidentifiedPhotos: 3]), missingWorks: 2), .unidentified)
        XCTAssertEqual(OrganizeSection.unidentified.inboxCategory, .unidentifiedPhotos)
        XCTAssertEqual(OrganizeSection.mappings.inboxCategory, .pendingMappings, "the names the left column counts are the names listed")
        XCTAssertNil(OrganizeSection.csvBatch(UUID()).inboxCategory, "an import's page loads no inbox list")
    }

    func testADropOnThePageImportsOneCSVOrPhotosAndRefusesTheRest() throws {
        let csv = URL(fileURLWithPath: "/x/MyEBirdData.CSV"), jpeg = URL(fileURLWithPath: "/x/a.jpg"), raw = URL(fileURLWithPath: "/x/a.nef")
        XCTAssertEqual(OrganizeSection.drop([csv]), .csv(csv))
        XCTAssertEqual(OrganizeSection.drop([jpeg]), .photos([jpeg]))
        XCTAssertNil(OrganizeSection.drop([csv, csv]), "two CSVs at once are refused")
        XCTAssertEqual(OrganizeSection.drop([jpeg, raw]), .photos([jpeg, raw]), "RAW and works together: sorted in the copy window")
        XCTAssertNil(OrganizeSection.drop([jpeg, URL(fileURLWithPath: "/x/notes.txt")]), "anything that is no photo refuses the drop")
        let folder = TestFolder.url
        XCTAssertEqual(OrganizeSection.drop([folder]), .photos([folder]), "a folder is photos")
    }

    func testSpeciesSearchMatchesEveryName() {
        var tit = TaxonFields(scientificName: "Parus minor"); tit.chineseName = "远东山雀"; tit.japaneseName = "シジュウカラ"; tit.englishName = "Japanese Tit"
        for query in ["山雀", "シジュウ", "japanese", "parus", " Minor "] { XCTAssertTrue(TaxonSearch.matches(tit, query), query) }
        XCTAssertFalse(TaxonSearch.matches(tit, "  "))
        XCTAssertFalse(TaxonSearch.matches(tit, "鸭"))
    }

    func testNamingWorksMovesOnToTheNextOneStillWaiting() {
        let ids = (0..<5).map { _ in UUID() }
        XCTAssertEqual(OrganizeIdentifyInspector.next(after: [ids[1]], in: ids), ids[2], "the one after it")
        XCTAssertEqual(OrganizeIdentifyInspector.next(after: [ids[1], ids[3]], in: ids), ids[4], "after the last of those chosen")
        XCTAssertEqual(OrganizeIdentifyInspector.next(after: [ids[3], ids[4]], in: ids), ids[2], "at the end, the nearest before")
        XCTAssertNil(OrganizeIdentifyInspector.next(after: Set(ids), in: ids), "none left")
        XCTAssertNil(OrganizeIdentifyInspector.next(after: [], in: ids))
    }

    func testImportDayAlwaysSaysItsYear() {
        let local = { (stamp: String) -> DateComponents in
            Calendar.current.dateComponents([.year, .month, .day], from: ISO8601DateFormatter().date(from: stamp)!)
        }
        let today = local("2026-12-04T05:17:17Z")
        XCTAssertEqual(ImportStatus.day("2026-12-04T05:17:17.734Z"), "\(today.year!)年\(today.month!)月\(today.day!)日")
        let old = local("2025-06-10T05:00:00Z")
        XCTAssertEqual(ImportStatus.day("2025-06-10T05:00:00Z"), "\(old.year!)年\(old.month!)月\(old.day!)日")
        XCTAssertEqual(ImportStatus.day("not a date"), "not a date")
    }

    func testBothKindsOfImportShareOneTimelineInMonthsNewestFirst() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let entries = [
            OrganizeImportEntry(id: a, kind: .csv, day: "2026-11-26", detail: "x"),
            OrganizeImportEntry(id: b, kind: .photos, day: "2026-11-26", detail: "x"),
            OrganizeImportEntry(id: c, kind: .csv, day: "2026-12-04", detail: "x"),
            OrganizeImportEntry(id: d, kind: .csv, day: "2026-10-29", detail: "x"),
        ]
        let order = [a: "2026-11-26T03:00:00Z", b: "2026-11-26T09:00:00Z", c: "2026-12-04T01:00:00Z", d: "2026-10-29T01:00:00Z"]
        let months = OrganizeImportEntry.months(entries, order: order)
        XCTAssertEqual(months.map(\.month), ["2026-12", "2026-11", "2026-10"])
        XCTAssertEqual(months[1].entries.map(\.id), [b, a], "two on one day keep the order they came in, latest first")
        XCTAssertEqual(months[1].entries.map(\.title), ["成片", "eBird 清单"])
        XCTAssertEqual(months[0].entries.first?.section, .csvBatch(c))
        // New works found in the works folder join the same timeline and open their own page.
        let arrival = OrganizeImportEntry(id: UUID(), kind: .arrival, day: "2026-12-09", detail: "成片文件夹里新增 3 张", arrivalKey: "p|2026-12-09")
        XCTAssertEqual(arrival.title, "成片"); XCTAssertEqual(arrival.section, .worksArrival("p|2026-12-09"))
    }

    func testWorksFolderPathsAndTimesReadShort() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(WorksFolderText.path(home.appendingPathComponent("Pictures/成片")), "~/Pictures/成片")
        XCTAssertEqual(WorksFolderText.path(URL(fileURLWithPath: "/Volumes/Photos/成片")), "/Volumes/Photos/成片")
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
        XCTAssertEqual(WorksFolderText.time(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10, minute: 32))!, now: now), "10:32")
    }

    func testAnImportSaysWhatItBroughtInTheCardsWords() {
        XCTAssertEqual(OrganizeImportEntry.checklistDetail(inserted: 37, updated: 0, existing: 1310), "新增 37 条 · 已存在 1310 条")
        XCTAssertEqual(OrganizeImportEntry.checklistDetail(inserted: 0, updated: 2, existing: 0), "更新 2 条")
        XCTAssertEqual(OrganizeImportEntry.checklistDetail(inserted: 0, updated: 0, existing: 12), "无新增 · 已存在 12 条")
        XCTAssertEqual(OrganizeImportEntry.photoDetail(ready: 57, duplicates: 0, failed: 0), "新增 57 张 · 导入资料库")
        XCTAssertEqual(OrganizeImportEntry.photoDetail(ready: 0, duplicates: 3, failed: 1), "无新增 · 已存在 3 张 · 失败 1 张 · 导入资料库")
        let day = OrganizeImportEntry.localDay("2026-12-04T12:00:00Z")
        XCTAssertTrue(["2026-12-04", "2026-12-05"].contains(day), "the day in this Mac's time zone")
        XCTAssertEqual(OrganizeImportEntry.localDay("not a date"), "not a date")
        XCTAssertEqual(OrganizeImportEntry.localTime("2026-12-04T12:00:00Z").count, 5, "HH:mm")
        XCTAssertEqual(OrganizeImportEntry.localTime("not a date"), "")
    }

    func testTheCheckNamesAChecklistByItsDayAndSaysWhatEachLineComesTo() {
        XCTAssertEqual(CSVReviewGroup.dayTitle("2026-12-02"), "2026年12月2日", "this year's says its year too")
        XCTAssertEqual(CSVReviewGroup.dayTitle("2025-07-13"), "2025年7月13日")
        XCTAssertEqual(CSVReviewGroup.dayTitle(""), "未记录日期")
        XCTAssertEqual(CSVReviewGroup.countText("12"), "× 12"); XCTAssertEqual(CSVReviewGroup.countText("X"), "未计数", "eBird's X is seen, not counted")
        XCTAssertEqual(ImportRowState.new.title, "新增"); XCTAssertEqual(ImportRowState.new.tone, .done)
        XCTAssertEqual(ImportRowState.existing.tone, .neutral)
        XCTAssertEqual(ImportRowState.changed.tone, .attention)
        XCTAssertEqual(ImportRowState.problem("冲突").title, "冲突"); XCTAssertEqual(ImportRowState.problem("冲突").tone, .attention)
    }

    func testAnImportsSwitchShowsOnlyTheOutcomesThereAre() {
        typealias Bar = ImportFilterBar<CSVLogFilter>
        let saved: [(value: CSVLogFilter, title: String, count: Int)] = [(.inserted, "新增", 57), (.duplicate, "已存在", 0)]
        XCTAssertTrue(Bar.visible(saved, total: 57).isEmpty, "every line one outcome: no switch")
        XCTAssertTrue(Bar.visible([(.inserted, "新增", 0), (.updated, "更新", 0)], total: 176).isEmpty, "none of the counted outcomes: no switch")
        let mixed: [(value: CSVLogFilter, title: String, count: Int)] = [(.inserted, "新增", 1), (.updated, "更新", 0), (.duplicate, "已存在", 138)]
        XCTAssertEqual(Bar.visible(mixed, total: 139).map(\.title), ["新增", "已存在"], "a count of 0 is left out")
        XCTAssertEqual(Bar.active(.updated, all: .all, options: mixed, total: 139), .all, "a hidden choice falls back to all")
        XCTAssertEqual(Bar.active(.duplicate, all: .all, options: mixed, total: 139), .duplicate)
    }
}

final class AvatarEditorTests: XCTestCase {
    func testTheAvatarSquareStaysInsideThePicture() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        // At 1× the square is the picture's height: it can slide sideways but not up or down.
        var crop = PersonAvatarEditor.clamped(PersonAvatarCrop(centerX: 0, centerY: 0.9, zoom: 1), image: image)
        XCTAssertEqual(crop.centerX, 100.0 / 300, accuracy: 0.0001); XCTAssertEqual(crop.centerY, 0.5, accuracy: 0.0001)
        // At 2× it is half as big, so it may go further toward the edges.
        crop = PersonAvatarEditor.clamped(PersonAvatarCrop(centerX: 1, centerY: 1, zoom: 2), image: image)
        XCTAssertEqual(crop.centerX, 1 - 50.0 / 300, accuracy: 0.0001); XCTAssertEqual(crop.centerY, 0.75, accuracy: 0.0001)
        XCTAssertThrowsError(try PersonAvatarRenderer.render(Data(), crop: crop), "empty data is refused, not a trap")
    }
}

final class CSVImportWordingTests: XCTestCase {
    func testTheButtonSaysWhatWillBeWithdrawn() {
        XCTAssertEqual(CSVImportWording.button(toImport: 37, withdrawals: 0), "导入 37 条")
        XCTAssertEqual(CSVImportWording.button(toImport: 37, withdrawals: 46), "导入 37 条 · 作废 46 条")
        XCTAssertEqual(CSVImportWording.button(toImport: 0, withdrawals: 6), "作废 6 条", "never 导入 0 条 for an import that withdraws")
    }

    func testAnOrdinaryWithdrawalIsAskedPlainly() {
        let asked = CSVImportWording.confirmation(toImport: 37, withdrawals: 46, doubt: nil, member: "Helen Clark")
        XCTAssertEqual(asked.title, "导入 37 条，并作废 46 条？"); XCTAssertEqual(asked.proceed, "导入并作废"); XCTAssertFalse(asked.cautious)
        XCTAssertTrue(asked.message.contains("设置 → 已作废与已移除"))
        XCTAssertEqual(CSVImportWording.confirmation(toImport: 0, withdrawals: 6, doubt: nil, member: "Helen Clark").proceed, "作废")
    }

    func testADoubtfulFileSaysWhyAndWhatCannotBeUndone() {
        let wrong = CSVImportWording.confirmation(toImport: 158, withdrawals: 334, doubt: .noSharedChecklist(stored: 248), member: "Helen Clark")
        XCTAssertEqual(wrong.title, "本文件可能不是 Helen Clark 的"); XCTAssertTrue(wrong.cautious); XCTAssertEqual(wrong.proceed, "仍然导入")
        XCTAssertTrue(wrong.message.contains("已有 248 份清单没有一份相同")); XCTAssertTrue(wrong.message.contains("作废 334 条、导入 158 条"))
        XCTAssertTrue(wrong.message.contains("永久编号，无法撤回"))
        let older = CSVImportWording.confirmation(toImport: 0, withdrawals: 6, doubt: .olderFile(fileLatest: "2019-11-19", storedLatest: "2019-12-02"), member: "Helen Clark")
        XCTAssertEqual(older.title, "这可能是较旧的下载"); XCTAssertTrue(older.cautious)
        XCTAssertTrue(older.message.hasPrefix("本文件最新的清单是 2019年11月19日，资料库中已有 2019年12月2日 的清单"))
    }
}

final class MissingWorksHeldTests: XCTestCase {
    func testTheHeldNoteSaysHowManyOutOfHowManyAndWhy() {
        XCTAssertEqual(MissingWorksView.heldNote(held: 52, standing: 52), "成片文件夹中 52 张照片暂时找不到（共 52 张），未标记。\n可能是磁盘未连接，或文件在 iCloud 云端。")
        XCTAssertEqual(MissingWorksView.heldNote(held: 3, standing: 0), "成片文件夹中 3 张照片暂时找不到，未标记。\n可能是磁盘未连接，或文件在 iCloud 云端。")
    }
}

/// An import that cannot go on says so first, and never what it would have done as if it were done.
@MainActor final class ImportRefusalTests: XCTestCase {
    func testTheCheckPageSaysWhetherItCanGoOnAndWhatItWouldMean() {
        XCTAssertEqual(CSVImportWording.blocked(rows: 6, checklists: 1), "暂不能导入：6 行需要修正，涉及 1 份清单，原因写在清单或各行下方。")
        XCTAssertEqual(CSVImportWording.blocked(rows: 2, checklists: 0), "暂不能导入：2 行需要修正，原因写在清单或各行下方。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 176, wholeChecklists: 44, applies: true, canImport: false), "与资料库中已有记录相比：文件中没有 176 条（含整份清单 44 份）。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 1, absent: 46, wholeChecklists: 0, applies: true, canImport: true),
                       "与资料库中已有记录不一致：更名 1 条 · 文件中没有 46 条。导入时以本文件为准，更名的沿用原记录，缺少的作废，可在设置中恢复。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 4, wholeChecklists: 4, applies: true, canImport: true), "与资料库中已有记录不一致：文件中没有 4 条（含整份清单 4 份）。导入时以本文件为准，缺少的记录作废，可在设置中恢复。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 2, absent: 0, wholeChecklists: 0, applies: true, canImport: true), "与资料库中已有记录不一致：更名 2 条。导入时以本文件为准，更名的沿用原记录。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 3, wholeChecklists: 0, applies: false, canImport: true), "与资料库中已有记录不一致：文件中没有 3 条。")
        XCTAssertEqual(CSVImportWording.changes(changed: 0, renamed: 0, withdrawn: 0), "无变更"); XCTAssertEqual(CSVImportWording.changes(changed: 2, renamed: 1, withdrawn: 46), "有变更 2 · 更名 1 · 作废 46")
        XCTAssertEqual(CSVImportWording.kept(80, from: "日本松雀鹰", to: "雀鹰"), "eBird 已将日本松雀鹰改为雀鹰，沿用 No. 0080。")
    }

    /// A file that is no download: back where a file is chosen, with its name and why, until another is chosen or the page left.
    func testAFileThatCannotBeReadIsNamedWhereAnotherIsChosen() async throws {
        let base = TestFolder.url.appendingPathComponent("Atlas-Refusal-" + UUID().uuidString); try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        func file(_ name: String, _ text: String) throws -> URL { let url = base.appendingPathComponent(name); try Data(text.utf8).write(to: url); return url }
        await app.prepareObservationCSV(try file("没有学名.csv", "Submission ID,Common Name,Count,Date\nS1,Kingfisher,1,2026-10-18\n"))
        XCTAssertNil(app.csvFile); XCTAssertNil(app.csvError); XCTAssertEqual(app.csvRefusal?.text, "无法读取“没有学名.csv”：缺少 Scientific Name 列，请选择从 eBird 下载的完整 MyEBirdData（ZIP 或 CSV）。")
        await app.prepareObservationCSV(try file("inat.csv", "id,observed_on,taxon_id,scientific_name\n1,2026-10-18,2,Alcedo atthis\n"))
        XCTAssertNil(app.csvFile); XCTAssertEqual(app.csvRefusal?.reason.hasPrefix("这是 iNaturalist 的文件"), true)
        await app.prepareObservationCSV(try file("MyEBirdData.csv", "Submission ID,Scientific Name,Count,Date,Time,Location,Location ID,Latitude,Longitude,Protocol\nS1,Alcedo atthis,1,2026-10-18,09:10 AM,TEST,L1,35,139,Test\n"))
        XCTAssertNotNil(app.csvFile); XCTAssertNil(app.csvRefusal, "a file that can be read takes the last refusal away")
        app.clearCSVPreview(); await app.prepareObservationCSV(try file("book.csv", "name,price\nbook,3\n")); XCTAssertNotNil(app.csvRefusal)
        app.openOrganize(.unidentified); XCTAssertNil(app.csvRefusal)
        try await app.workspace.close()
    }
}

/// What the desk and an outing's cards say before anything is confirmed, and how much of it is.
final class ConfirmingWordsTests: XCTestCase {
    func testTheDeskSaysHowManyPhotosAKeyConfirms() {
        XCTAssertEqual(IdentificationDesk.scope(confirming: 6, of: 6), "确认本组 6 张"); XCTAssertEqual(IdentificationDesk.scope(confirming: 4, of: 6), "确认本组 4 张")
        XCTAssertEqual(IdentificationDesk.scope(confirming: 1, of: 6), "确认本组 1 张"); XCTAssertEqual(IdentificationDesk.scope(confirming: 0, of: 6), "本组已全部剔除")
        XCTAssertNil(IdentificationDesk.scope(confirming: 1, of: 1), "a photo alone needs no count"); XCTAssertEqual(IdentificationDesk.scope(confirming: 0, of: 1), "已剔除")
    }

    func testAnOutingIsToldByItsDayAndByItsStartWhenTheDayHasAnother() {
        let start = "17:25:00"
        XCTAssertEqual(OutingText.when(date: "2026-12-02", start: start, sharesDay: false), "2026年12月2日"); XCTAssertEqual(OutingText.when(date: "2026-12-02", start: start, sharesDay: true), "2026年12月2日 17:25")
        XCTAssertEqual(OutingText.when(date: "2026-12-02", start: nil, sharesDay: true), "2026年12月2日")
    }

    func testCardsAndTheirListSayWhatIsConfirmed() {
        XCTAssertEqual(OutingText.confirmed(0, of: 12), "待确认"); XCTAssertEqual(OutingText.confirmed(5, of: 8), "已确认 5 / 8"); XCTAssertEqual(OutingText.confirmed(5, of: 8, short: true), "5 / 8")
        XCTAssertNil(OutingText.confirmed(6, of: 6), "the circled check says it")
        XCTAssertEqual(OutingText.species(24, confirmed: 2), "24 种，已确认 2 种"); XCTAssertEqual(OutingText.species(1, confirmed: 0), "1 种，已确认 0 种"); XCTAssertEqual(OutingText.species(2, confirmed: 2), "2 种")
    }
}

final class PhotoCopyRenameTests: XCTestCase {
    func testARenamedRawAndItsJpegCountAsOneShot() {
        var plan = OriginalsCopyPlan()
        let card = URL(fileURLWithPath: "/card")
        plan.items = [.init(source: card.appendingPathComponent("DSC_9001.NEF"), folder: "2026-12-02", name: "DSC_9001 2.NEF", size: 1),
                      .init(source: card.appendingPathComponent("DSC_9001.JPG"), folder: "2026-12-02", name: "DSC_9001 2.JPG", size: 1),
                      .init(source: card.appendingPathComponent("DSC_9002.NEF"), folder: "2026-12-02", name: "DSC_9002.NEF", size: 1)]
        XCTAssertEqual(PhotoCopyPage.renamedShots(plan), 1)
    }
    /// A copy is not called whole while a sidecar stayed behind, and what to do about it is said.
    func testTheSummarySaysWhatCameAndWhatStayedBehind() {
        func summary(_ originals: Int, _ works: Int = 0, brought: [String] = [], stopped: Bool = false, failed: Int = 0, left: [String] = []) -> String {
            PhotoCopyStatus.summary(originals: originals, works: works, sidecarsBrought: brought, stopped: stopped, failed: failed, sidecarsFailed: left)
        }
        XCTAssertEqual(summary(12), "已复制原片 12 张"); XCTAssertEqual(summary(2, 3), "已复制原片 2 张、成片 3 张")
        XCTAssertEqual(summary(12, left: ["DSC_1.xmp"]), "已复制原片 12 张 · 1 个 .xmp 未能复制，再次添加这些原片可补上")
        XCTAssertEqual(summary(0, brought: ["DSC_1.xmp", "DSC_1.acr"]), "已补上 2 个 .acr/.xmp")
        XCTAssertEqual(summary(1, brought: ["DSC_2.xmp"], stopped: true, failed: 2), "已复制原片 1 张 · 已补上 1 个 .xmp · 已停止，其余未复制 · 2 个未能复制")
        XCTAssertEqual(summary(0), "没有复制照片")
    }
}
