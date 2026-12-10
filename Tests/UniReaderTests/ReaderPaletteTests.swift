import AppKit
import XCTest
@testable import UniReader

/// 阅读区 / 参考窗 / 草稿纸共用的纸色与空隙色（清理方案第 78 项，原来三处各写一份）：夜间纸是深灰、空隙更深，
/// 都不是系统底色（夜间露出系统底色会亮一块）；白天纸是白、空隙是系统窗口底色。
final class ReaderPaletteTests: XCTestCase {
    func testNightAndDayColors() {
        XCTAssertEqual(ReaderPalette.paper(night: false).components, [1, 1])
        XCTAssertEqual(ReaderPalette.paper(night: true).components, [0.10, 1])
        XCTAssertEqual(ReaderPalette.void(night: false), .windowBackgroundColor)
        XCTAssertEqual(ReaderPalette.void(night: true), NSColor(white: 0.06, alpha: 1), "夜间空隙比纸（0.10）更深")
    }
}
