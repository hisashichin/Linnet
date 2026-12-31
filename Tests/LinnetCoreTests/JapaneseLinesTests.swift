import Foundation
@testable import LinnetCore
import XCTest

final class JapaneseLinesTests: XCTestCase {
    /// Where a line may end: between two characters of a word stands a word joiner.
    private func parts(_ text: String) -> [String] {
        var parts = [""], last: Character?
        for character in JapaneseLines.kept(text) {
            if character == "\u{2060}" { last = character; continue }
            if let last, last != "\u{2060}", !" 、。（「".contains(character) { parts.append("") }
            parts[parts.count - 1].append(character); last = character
        }
        return parts
    }
    func testALineEndsAfterTheKanaThatCloseAWord() {
        XCTAssertEqual(parts("このライブラリは新しいバージョンで作成されています。先にアプリをアップデートしてください。").suffix(3), ["先に", "アプリを", "アップデートしてください。"])
        XCTAssertTrue(parts("写真の種を確定すると、初見の種が自動で加わります。").contains("初見の"))
        XCTAssertEqual(parts("メールが届いたら、ダウンロードしたファイルを読み込みます").suffix(2), ["ファイルを", "読み込みます"], "a verb made of two stays whole")
        XCTAssertTrue(parts("カードやフォルダから追加すると、その日の探鳥に入ります").contains("その日の"))
        XCTAssertEqual(parts("記録はこのファイルにありません。取り下げた記録は元に戻せます").first, "記録は"); XCTAssertTrue(parts("記録はこのファイルにありません。取り下げた記録は元に戻せます").contains("ありません。"), "after a particle a line may end too")
        XCTAssertFalse(parts("種の数が上がると、次の目標が表示されます。確定できます。").contains { $0.hasPrefix("る") || $0.hasPrefix("き") })
    }
    func testNothingButTheJoinersIsAdded() {
        for text in ["確認のあと {0} 枚を {1} に移します。ファイルは残ります。", "{0} 枚の写真を取り除きました · 「設定 › ライブラリ」で元に戻せます", "短い文です。"] {
            XCTAssertEqual(JapaneseLines.kept(text).replacing("\u{2060}", with: ""), text)
        }
        XCTAssertEqual(JapaneseLines.kept("短い文です。"), "短い文です。", "it stands on one line")
        XCTAssertTrue(JapaneseLines.kept("確認のあと {0} 枚を {1} に移します。ファイルは残ります。").contains("{0}"), "the places of the values stay whole")
    }
}
