@testable import LinnetCore
import SwiftUI
import XCTest

final class OrganizePageTests: XCTestCase {
    /// A confirmed original of a folder chosen for one outing (its path runs from the top of the disk) can stand for its species too.
    @MainActor func testAnOriginalOfAChosenFolderIsFoundForItsSpecies() throws {
        let base = TestFolder.url.appendingPathComponent("covers-" + UUID().uuidString), root = base.appendingPathComponent("原片"), elsewhere = base.appendingPathComponent("外拍"), manager = FileManager.default
        for folder in [root, elsewhere] { try manager.createDirectory(at: folder, withIntermediateDirectories: true); try Data("raw".utf8).write(to: folder.appendingPathComponent("DSC_1.NEF")) }
        XCTAssertEqual(OriginalCover.file("DSC_1.NEF", root: root)?.url.path, root.appendingPathComponent("DSC_1.NEF").path); XCTAssertEqual(OriginalCover.file("DSC_1.NEF", root: root)?.isChosen, false)
        let path = String(elsewhere.appendingPathComponent("DSC_1.NEF").path.dropFirst())
        XCTAssertEqual(OriginalCover.file(path, root: root)?.isChosen, true); XCTAssertEqual(OriginalCover.file(path, root: nil)?.url.path, "/" + path); XCTAssertNil(OriginalCover.file(path + "x", root: root))
    }

    /// What is kept of a photo's picture is known by its content too: an earlier export's goes, and so do the files named without it.
    @MainActor func testAPictureKeptOfAnEarlierExportIsNotShownAgain() {
        let id = UUID(), other = UUID(), now = Date()
        XCTAssertNotEqual(PhotoImageCache.name(id: id, content: "aaaaaaaaaaaa", pixels: 1024), PhotoImageCache.name(id: id, content: "bbbbbbbbbbbb", pixels: 1024))
        let files = [("\(id.uuidString)-1024.jpg", now), (PhotoImageCache.name(id: id, content: "aaaaaaaaaaaa", pixels: 1024), now - 9), (PhotoImageCache.name(id: id, content: "bbbbbbbbbbbb", pixels: 1024), now),
                     (PhotoImageCache.name(id: id, content: "aaaaaaaaaaaa", pixels: 2400), now - 9), (PhotoImageCache.name(id: other, content: "aaaaaaaaaaaa", pixels: 1024), now - 9), ("notes.txt", now)]
        XCTAssertEqual(Set(PhotoImageCache.outdated(files.map { (name: $0.0, written: $0.1) })), [files[0].0, files[1].0])
        let contents = PhotoContents.shared, before = contents.key(id); contents.changed([id]); XCTAssertNotEqual(contents.key(id), before); XCTAssertEqual(contents.key(other), other.uuidString)
    }

    /// A long menu says how many rows are below until its end is in view.
    @MainActor func testALongListSaysHowManyAreBelow() {
        typealias List = AtlasScrollingList<EmptyView>
        XCTAssertEqual(List.rows(hidden: 0, rowHeight: 34), 0); XCTAssertEqual(List.rows(hidden: 0.6, rowHeight: 34), 0, "a sliver is the end"); XCTAssertEqual(List.rows(hidden: 8, rowHeight: 34), 1)
        XCTAssertEqual(List.rows(hidden: 34 * 90, rowHeight: 34), 91, "a hundred checklists, room for ten, the tenth under the line that says so")
    }

    func testAPageLoadsTheListItIsAbout() {
        XCTAssertEqual(OrganizeSection.unidentified.inboxCategory, .unidentifiedPhotos)
        XCTAssertEqual(OrganizeSection.mappings.inboxCategory, .pendingMappings, "the names counted are the names listed")
        XCTAssertNil(OrganizeSection.csvBatch(UUID()).inboxCategory, "an import's page loads no inbox list")
    }

    /// Its photos looked at large lead back to the record they were opened on, which was named as the page 照片 is.
    func testTheRecordOfAddedPhotosIsNotNamedAsThePageOfPhotos() {
        XCTAssertEqual(OrganizeSection.photoCopy(UUID()).backTitle, "添加记录")
    }

    func testAnUnfinishedImportSaysItsStateInWords() {
        XCTAssertEqual(ImportStatus.told("CSV · failed · "), "CSV · 失败"); XCTAssertEqual(ImportStatus.told("JPEG · needs_review · 文件已改动"), "JPEG · 需要检查 · 文件已改动")
        XCTAssertEqual(ImportStatus.told("a.csv · conflict · 数量不同"), "a.csv · 与清单不一致 · 数量不同")
        XCTAssertEqual(ImportStatus.told("CSV · failed · SQLite (13): database or disk is full"), "CSV · 失败 · 写入资料库时出错，请重新导入。", "kept by an earlier version")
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
            OrganizeImportEntry(id: a, kind: .csv, day: "2026-11-26"),
            OrganizeImportEntry(id: b, kind: .photos, day: "2026-11-26"),
            OrganizeImportEntry(id: c, kind: .csv, day: "2026-12-04"),
            OrganizeImportEntry(id: d, kind: .csv, day: "2026-10-29"),
        ]
        let order = [a: "2026-11-26T03:00:00Z", b: "2026-11-26T09:00:00Z", c: "2026-12-04T01:00:00Z", d: "2026-10-29T01:00:00Z"]
        let months = OrganizeImportEntry.months(entries, order: order)
        XCTAssertEqual(months.map(\.month), ["2026-12", "2026-11", "2026-10"])
        XCTAssertEqual(months[1].entries.map(\.id), [b, a], "two on one day keep the order they came in, latest first")
        XCTAssertEqual(months[0].entries.first?.section, .csvBatch(c))
        // New works found in the works folder join the same timeline and open their own page.
        let arrival = OrganizeImportEntry(id: UUID(), kind: .arrival, day: "2026-12-09", arrivalKey: "p|2026-12-09")
        XCTAssertEqual(arrival.section, .worksArrival("p|2026-12-09"))
    }

    func testWorksFolderPathsAndTimesReadShort() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(WorksFolderText.path(home.appendingPathComponent("Pictures/成片")), "~/Pictures/成片")
        XCTAssertEqual(WorksFolderText.path(URL(fileURLWithPath: "/Volumes/Photos/成片")), "/Volumes/Photos/成片")
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
        XCTAssertEqual(WorksFolderText.time(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10, minute: 32))!, now: now), "10:32")
    }

    func testTheDayOfAnImportIsThisMacs() {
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
        XCTAssertEqual(ImportRowState.new.title, "新增"); XCTAssertEqual(ImportRowState.new.tone, .neutral)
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
        XCTAssertTrue(asked.message.contains("设置 › 资料库"))
        XCTAssertEqual(CSVImportWording.confirmation(toImport: 0, withdrawals: 6, doubt: nil, member: "Helen Clark").proceed, "作废")
        // In outings, as the button names them.
        XCTAssertEqual([(1, 2), (1, 0), (0, 2)].map { CSVImportWording.confirmation(toImport: 6, new: $0.0, changed: $0.1, withdrawals: 2, doubt: nil, member: "Helen Clark").title },
                       ["导入 1 次、更新 2 次出行，并作废 2 条？", "导入 1 次出行，并作废 2 条？", "更新 2 次出行，并作废 2 条？"])
    }

    /// Its sentences stand apart in English, whichever of them their translations end with a space.
    func testTheQuestionsSentencesStandApart() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LinnetApp/Resources/Translations.json")
        try InterfaceLanguage.load(Data(contentsOf: table)); InterfaceLanguage.use(.english); defer { InterfaceLanguage.use(.chinese) }
        for doubt in [ObservationImportDoubt.noSharedChecklist(stored: 20), .olderFile(fileLatest: "2019-11-19", storedLatest: "2019-12-02"), nil] as [ObservationImportDoubt?] {
            let message = CSVImportWording.confirmation(toImport: 158, withdrawals: 334, doubt: doubt, member: "Hana Tori").message
            XCTAssertFalse(message.contains(/[.][A-Z“]/), message); XCTAssertFalse(message.contains("  "), message)
        }
    }

    func testADoubtfulFileSaysWhyAndWhatCannotBeUndone() {
        let wrong = CSVImportWording.confirmation(toImport: 158, withdrawals: 334, doubt: .noSharedChecklist(stored: 248), member: "Helen Clark")
        XCTAssertEqual(wrong.title, "本文件可能不是 Helen Clark 的"); XCTAssertTrue(wrong.cautious); XCTAssertEqual(wrong.proceed, "仍然导入")
        XCTAssertTrue(wrong.message.contains("已有 248 份清单没有一份相同")); XCTAssertTrue(wrong.message.contains("作废 334 条、导入 158 条"))
        XCTAssertTrue(wrong.message.contains("的图鉴。"))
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
        XCTAssertEqual(CSVImportWording.blocked(rows: 6, checklists: 1), "暂不能导入：6 行需要修正，涉及 1 份清单，原因见各清单和各行。")
        XCTAssertEqual(CSVImportWording.blocked(rows: 2, checklists: 0), "暂不能导入：2 行需要修正，原因见各清单和各行。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 176, wholeChecklists: 44, applies: true, canImport: false), "与资料库中已有记录相比：文件中没有 176 条（含整份清单 44 份）。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 1, absent: 46, wholeChecklists: 0, applies: true, canImport: true),
                       "与资料库中已有记录不一致：更名 1 条 · 文件中没有 46 条。导入时以本文件为准，更名的沿用原记录，缺少的作废，可在设置中恢复。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 4, wholeChecklists: 4, applies: true, canImport: true), "与资料库中已有记录不一致：文件中没有 4 条（含整份清单 4 份）。导入时以本文件为准，缺少的记录作废，可在设置中恢复。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 2, absent: 0, wholeChecklists: 0, applies: true, canImport: true), "与资料库中已有记录不一致：更名 2 条。导入时以本文件为准，更名的沿用原记录。")
        XCTAssertEqual(CSVImportWording.differences(renamed: 0, absent: 3, wholeChecklists: 0, applies: false, canImport: true), "与资料库中已有记录不一致：文件中没有 3 条。")
        XCTAssertEqual(CSVImportWording.differences(changed: 1, renamed: 0, absent: 2, wholeChecklists: 0, applies: true, canImport: true), "与资料库中已有记录不一致：内容有变更 1 条 · 文件中没有 2 条。导入时以本文件为准，缺少的记录作废，可在设置中恢复。")
        XCTAssertEqual(CSVImportWording.changes(changed: 0, renamed: 0, withdrawn: 0), "无变更"); XCTAssertEqual(CSVImportWording.changes(changed: 2, renamed: 1, withdrawn: 46), "有变更 2 · 更名 1 · 作废 46")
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
        XCTAssertNil(app.csvFile); XCTAssertEqual(app.csvRefusal?.reason.hasPrefix("此文件来自 iNaturalist"), true)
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
        XCTAssertEqual(IdentificationDesk.scope(confirming: 1, of: 6), "确认本组 1 张"); XCTAssertEqual(IdentificationDesk.scope(confirming: 0, of: 6), "本组照片已全部移出")
        XCTAssertNil(IdentificationDesk.scope(confirming: 1, of: 1), "a photo alone needs no count"); XCTAssertEqual(IdentificationDesk.scope(confirming: 0, of: 1), "已移出")
    }

    func testTheDeskSaysWhichPhotosItGoesThrough() {
        XCTAssertEqual(IdentificationDesk.place(0, of: 3, only: nil), "第 1 / 3 组"); XCTAssertEqual(IdentificationDesk.place(0, of: 3, only: "留用"), "留用 · 第 1 / 3 组")
        XCTAssertEqual(IdentificationDesk.place(3, of: 3, only: "≥3★"), "≥3★ · 第 3 / 3 组", "past the last it stays on it")
    }

    func testAnOutingIsToldByItsDayAndByItsStartWhenTheDayHasAnother() {
        let start = "17:25:00"
        XCTAssertEqual(OutingText.when(date: "2026-12-02", start: start, sharesDay: false), "2026年12月2日"); XCTAssertEqual(OutingText.when(date: "2026-12-02", start: start, sharesDay: true), "2026年12月2日 17:25")
        XCTAssertEqual(OutingText.when(date: "2026-12-02", start: nil, sharesDay: true), "2026年12月2日")
    }

    func testCardsAndTheirListSayWhatIsConfirmed() {
        XCTAssertEqual(OutingText.confirmed(0, of: 12), "待确认"); XCTAssertEqual(OutingText.confirmed(5, of: 8), "已确认 5 / 8"); XCTAssertEqual(OutingText.confirmed(5, of: 8, short: true), "5 / 8")
        XCTAssertNil(OutingText.confirmed(6, of: 6), "the circled check says it")
        XCTAssertEqual(OutingText.species(24, confirmed: 2), "24 种 · 已确认 2 种"); XCTAssertEqual(OutingText.species(1, confirmed: 0), "1 种 · 已确认 0 种"); XCTAssertEqual(OutingText.species(2, confirmed: 2), "2 种")
    }
}

final class PhotoCopyRenameTests: XCTestCase {
    func testARenamedRawAndItsJpegCountAsOneShot() {
        var plan = OriginalsCopyPlan()
        let card = URL(fileURLWithPath: "/card")
        plan.items = [.init(source: card.appendingPathComponent("DSC_9001.NEF"), folder: "2026-12-02", name: "DSC_9001 2.NEF", size: 1),
                      .init(source: card.appendingPathComponent("DSC_9001.JPG"), folder: "2026-12-02", name: "DSC_9001 2.JPG", size: 1),
                      .init(source: card.appendingPathComponent("DSC_9002.NEF"), folder: "2026-12-02", name: "DSC_9002.NEF", size: 1)]
        XCTAssertEqual(AddPhotosFlow.renamedShots(plan), 1)
    }
    /// Any of a species' names finds it, whatever the case, accents or width: the whole name first, then a name's beginning.
    /// The photo page's 更改物种 looks through all of eBird's species too, not only those the library has.
    @MainActor func testSpeciesAreFoundByAnyNameTheWholeNameFirst() {
        func label(_ index: Int, _ code: String, _ scientific: String, _ english: String, _ category: String = "species") -> BirdSpeciesLabel {
            BirdSpeciesLabel(index: index, ebirdCode: code, scientificName: scientific, englishName: english, category: category)
        }
        let labels = [label(0, "a1", "Avis grandis", "Great Test Tern"), label(1, "a2", "Avis minor", "Test Tern"), label(2, "a3", "Avis alba", "Père Bird"), label(3, "a4", "Avis x mixta", "Test Tern (hybrid)", "hybrid")]
        let names = OutingNames(preference: .chinese, common: ["a1": "大试燕鸥", "a2": "试燕鸥", "a3": "白试鸟"])
        func found(_ text: String) -> [String] { names.search(text, labels: labels).map(\.ebirdCode) }
        XCTAssertEqual(found("试燕鸥"), ["a2", "a1"]); XCTAssertEqual(found("TEST TERN"), ["a2", "a1"], "no hybrids"); XCTAssertEqual(found("pere"), ["a3"])
        XCTAssertEqual(found("ａｖｉｓ"), ["a3", "a1", "a2"]); XCTAssertEqual(found("白"), ["a3"]); XCTAssertEqual(found("a"), [], "one letter is too little"); XCTAssertEqual(found(" ´ "), [])
        XCTAssertEqual(OutingNames(preference: .english, common: [:]).search("试燕鸥", labels: labels), [], "other names, another index")
        // Typed in pinyin: whole, by its first letters, or from a later character on; what is written so comes before.
        XCTAssertEqual(found("shiyanou"), ["a2", "a1"]); XCTAssertEqual(found("syo"), ["a2", "a1"]); XCTAssertEqual(found("bai shi niao"), ["a3"]); XCTAssertEqual(found("hiyan"), [], "not from within a syllable")
        var fields = TaxonFields(scientificName: "Avis minor"); fields.englishName = "Test Tern"
        let mine = Taxon(id: UUID(), fields: fields, metadata: RecordMetadata(createdAt: .now, updatedAt: .now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
        func choices(_ text: String) -> [String] { PhotoAssociationPicker.choices([mine], labels: labels, names: names, search: text).map(\.id) }
        XCTAssertEqual(choices(" "), [], "the day's checklist stands there instead"); XCTAssertEqual(choices("燕鸥"), ["a1", mine.id.uuidString], "the library's own, where it has it")
        XCTAssertEqual(choices("白试鸟"), ["a3"], "one the library has not met")
    }

    func testAChineseNameIsReadAsItIsTyped() {
        func rank(_ name: String, _ word: String) -> Int? { PinyinName.query(word).flatMap { PinyinName(name)?.rank($0) } }
        XCTAssertEqual(rank("绿头鸭", "lvtouya"), 0); XCTAssertEqual(rank("绿头鸭", "LUTOUYA"), 0); XCTAssertEqual(rank("绿头鸭", "lty"), 1); XCTAssertEqual(rank("绿头鸭", "lvt"), 1)
        XCTAssertEqual(rank("绿头鸭", "ya"), 2); XCTAssertNil(rank("绿头鸭", "ouya")); XCTAssertNil(rank("绿头鸭", "duck"))
        // Characters with more than one reading take the one they have in birds' names.
        XCTAssertEqual(rank("北长尾山雀", "beichangwei"), 1); XCTAssertEqual(rank("藏雀", "zangque"), 0); XCTAssertEqual(rank("虎斑地鸫", "hbdd"), 1); XCTAssertEqual(rank("虎斑地鸫", "didong"), 2)
        XCTAssertEqual(rank("小䴙䴘", "xiaopiti"), 0); XCTAssertEqual(rank("白骨顶 (骨顶鸡)", "gudingji"), 2)
        XCTAssertNil(PinyinName("カワセミ")); XCTAssertNil(PinyinName("Mallard")); XCTAssertNil(PinyinName.query("a")); XCTAssertNil(PinyinName.query("2026")); XCTAssertNil(PinyinName.query("鸭"))
        XCTAssertTrue(PinyinName.found("cuiniao", in: "普通翠鸟")); XCTAssertTrue(PinyinName.found("翠", in: "普通翠鸟")); XCTAssertFalse(PinyinName.found("cui", in: nil))
    }

    /// The kinds the app does not take are said with their extensions, each once.
    func testWhatACardStillHoldsIsSaid() {
        var sorted = DroppedPhotos()
        XCTAssertNil(PhotoCopyStatus.leftOut(sorted), "other files are nothing to keep")
        sorted.videos = ["a.MP4", "b.mp4", "c.MOV"].map { URL(fileURLWithPath: "/card/" + $0) }
        sorted.unsupported = [URL(fileURLWithPath: "/card/d.X3F")]; sorted.empty = [URL(fileURLWithPath: "/card/e.NEF")]
        XCTAssertEqual(PhotoCopyStatus.leftOut(sorted), "3 个视频（.mov/.mp4） · 1 个不支持的格式（.x3f） · 1 个空文件")
    }

    /// A copy is not called whole while a sidecar stayed behind, and what to do about it is said.
    func testTheSummarySaysWhatCameAndWhatStayedBehind() {
        func summary(_ originals: Int, _ works: Int = 0, brought: [String] = [], stopped: Bool = false, failed: Int = 0, left: [String] = []) -> String {
            PhotoCopyStatus.summary(originals: originals, works: works, sidecarsBrought: brought, stopped: stopped, failed: failed, sidecarsFailed: left)
        }
        XCTAssertEqual(summary(12), "已复制原片 12 张"); XCTAssertEqual(summary(2, 3), "已复制原片 2 张、成片 3 张")
        XCTAssertEqual(summary(12, left: ["DSC_1.xmp"]), "已复制原片 12 张 · 1 个 .xmp 未能复制，重新添加这些原片即可补全")
        XCTAssertEqual(summary(0, brought: ["DSC_1.xmp", "DSC_1.acr"]), "已补全 2 个 .acr/.xmp")
        XCTAssertEqual(summary(1, brought: ["DSC_2.xmp"], stopped: true, failed: 2), "已复制原片 1 张 · 已补全 1 个 .xmp · 已停止，其余未复制 · 2 个未能复制")
        XCTAssertEqual(summary(0), "没有复制照片")
        XCTAssertEqual(PhotoCopyStatus.summary(originals: 5, works: 0, sidecarsBrought: [], stopped: true, failed: 1, sidecarsFailed: ["a.xmp"], moving: true, trashed: true, kept: 2),
                       "已移动原片 5 张 · 原文件已移到废纸篓 · 其中 2 张的原文件保留在原位置 · 已停止，其余未移动 · 1 个未能移动 · 1 个 .xmp 未能移动，保留在原位置")
    }

    /// Beside 复制 | 移动 stands what moving means for where these files are, or why they can only be copied.
    func testWhatMovingMeansIsSaidForEachPlace() {
        func note(_ places: Set<SourceDisposal>, _ moving: Bool = true, present: Int = 0) -> String { PhotoCopyStatus.moveNote(places, moving: moving, present: present) }
        XCTAssertEqual(note([.sameDisk], false), "原文件保留在原位置"); XCTAssertEqual(note([.sameDisk]), "直接移至目标文件夹，不占用额外空间")
        XCTAssertEqual(note([.trash, .sameDisk], present: 3), "复制并校验后，原文件移到废纸篓；已添加过的 3 张，原文件移到废纸篓")
        XCTAssertEqual(note([.trash, .card]), "复制并校验后，原文件移到废纸篓；部分照片所在位置仅支持复制")
        XCTAssertEqual(note([.card]), "相机存储卡仅支持复制"); XCTAssertEqual(note([.readOnly]), "所在磁盘为只读，仅支持复制"); XCTAssertEqual(note([.card, .readOnly]), "所在位置仅支持复制")
    }
}

/// The lists a bird is chosen from: the desk's under its search, and the day's in the windows that name a photo.
final class DayListTests: XCTestCase {
    private func species(_ id: String, taxon: UUID? = UUID(), uncounted: EBirdUncountedName? = nil) -> OutingSpecies {
        OutingSpecies(id: id, taxonID: taxon, taxon: nil, originalName: id, scientificName: "Avis " + id, ebirdCode: taxon == nil ? nil : id, count: 1, hasUncounted: false, uncountedAs: uncounted)
    }
    /// The checklist is whole whatever the photos were read as, its two parts make up its number, and a bird confirmed off it
    /// stands apart, to be chosen again as the same species.
    func testTheDesksListIsWholeAndBirdsOffItStandApart() throws {
        let egret = species("egret"), heron = species("heron"), unmapped = species("odd", taxon: nil), sp = species("sp", taxon: nil, uncounted: .spuh), duck = UUID()
        let labels = ["egret", "heron", "duck", "gull"].enumerated().map { BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species") }
        let photos = (0..<3).map { OriginalPhoto(path: "A/\($0).NEF", fileSize: 1, modified: 1, capturedAt: "2026-11-19T13:0\($0):00") }
        func decision(_ id: UUID, _ code: String) -> OriginalDecision { OriginalDecision(taxonID: id, taxon: TaxonFields(scientificName: "Avis " + code), ebirdCode: code, batchID: UUID(), decidedAt: "") }
        let review = OutingReview.build(species: [egret, heron, unmapped, sp], photos: photos, readings: [:], labels: labels, decisions: [
            OriginalIdentity(photos[0])!: [decision(egret.taxonID!, "egret")], OriginalIdentity(photos[1])!: [decision(duck, "duck")]])
        let lists = DeskDayLists(species: [egret, heron, unmapped, sp], rows: review.rows)
        XCTAssertEqual(lists.confirmed.map(\.id), ["egret"]); XCTAssertEqual(lists.open.map(\.id), ["heron", "odd"], "one not in the library yet is listed too; a name that is no species is not")
        XCTAssertEqual(lists.unlisted.map { $0.label?.ebirdCode }, ["duck"]); XCTAssertEqual(lists.unlisted.first?.choice, .taxon(duck))
        // ＋ becomes a check by any name the species goes by.
        let marks = try XCTUnwrap(lists.unlisted.first?.marks)
        XCTAssertFalse(marks.isDisjoint(with: DeskDayLists.marks(nil, "duck", nil))); XCTAssertFalse(marks.isDisjoint(with: DeskDayLists.marks(duck, nil, nil)))
        XCTAssertTrue(marks.isDisjoint(with: DeskDayLists.marks(egret.taxonID, "egret", "Avis egret")))
        XCTAssertTrue(DeskDayLists(species: [egret, heron], rows: []).unlisted.isEmpty)
    }
    /// Two outings of a day in one list: eBird's order, as each has it, not the numbers seen.
    func testTheDaysListKeepsTheChecklistsOrder() {
        let now = Date(), person = Person(id: UUID(), displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: RecordMetadata(createdAt: now, updatedAt: now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
        func outing(_ place: String, _ list: [OutingSpecies]) -> Outing {
            Outing(id: OutingKey(personID: person.id, date: "2026-11-19", place: place), person: person, placeName: place, latitude: nil, longitude: nil, regionCode: nil, checklists: [], species: list)
        }
        let merged = OrganizeDaySpecies.merge([outing("a", ["duck", "gull", "heron"].map { species($0) }), outing("b", ["grebe", "gull", "tern", "robin"].map { species($0) })]) { $0.originalName }
        XCTAssertEqual(merged.map(\.id), ["grebe", "duck", "gull", "tern", "robin", "heron"])
    }
}
