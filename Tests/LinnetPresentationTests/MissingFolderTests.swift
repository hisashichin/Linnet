import XCTest

/// What is said of photo folders that are not there: a disk not connected is told from a folder moved or deleted.
final class MissingFolderTests: XCTestCase {
    private func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

    func testADiskNotConnectedIsToldFromAFolderMoved() {
        let there: Set<String> = ["/Volumes/Photos", "/Users/example/Pictures/Works"]
        let away = MissingFolder.among([(.originals, folder("/Volumes/Birds/Originals"))], exists: there.contains)
        XCTAssertEqual(away, [MissingFolder(kinds: [.originals], path: "/Volumes/Birds/Originals", disk: "Birds")])
        XCTAssertEqual(away[0].title, "原片文件夹未连接"); XCTAssertEqual(away[0].advice, "请连接磁盘“Birds”。")
        let moved = MissingFolder.among([(.originals, folder("/Volumes/Photos/Originals")), (.works, folder("/Users/example/Pictures/Works"))], exists: there.contains)
        XCTAssertEqual(moved, [MissingFolder(kinds: [.originals], path: "/Volumes/Photos/Originals", disk: nil)], "its disk is there; the works are too")
        XCTAssertEqual(moved[0].title, "找不到原片文件夹"); XCTAssertEqual(moved[0].advice, "“/Volumes/Photos/Originals”可能已移动或删除。")
    }

    func testFoldersOnOneMissingDiskAreSaidOnce() {
        let both = MissingFolder.among([(.originals, folder("/Volumes/Birds/Originals")), (.chosen, folder("/Volumes/Birds/Trip")), (.works, folder("/Volumes/Birds/Works"))], exists: { _ in false })
        XCTAssertEqual(both.count, 1); XCTAssertEqual(both[0].title, "原片文件夹和成片文件夹未连接"); XCTAssertTrue(both[0].holdsOriginals)
        XCTAssertEqual(both[0].ofOriginals.title, "原片文件夹未连接", "at the desk only the originals matter")
        let works = MissingFolder.among([(.works, folder("/Volumes/Birds/Works"))], exists: { _ in false })
        XCTAssertEqual(works[0].title, "成片文件夹未连接"); XCTAssertFalse(works[0].holdsOriginals, "identifying does not wait for the works")
    }
}
