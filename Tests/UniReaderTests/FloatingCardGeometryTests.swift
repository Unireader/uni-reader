import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 浮窗卡片（参考窗 / 跳转历史 / 搜索结果）：窗口临时变小时卡片被夹小，窗口恢复就回到用户选的尺寸和位置（清理方案 P0-15）。
/// 原来每次排版把夹取结果写回模型并存盘：窗口临时变小一次，用户选的尺寸 / 位置就永久变小了。
final class FloatingCardGeometryTests: XCTestCase {
    @MainActor func testShrinkingTheContainerDoesNotChangeWhatTheUserChose() {
        let card = FloatingCardView(geometry: FloatingCardGeometry(size: CGSize(width: 300, height: 360), offset: CGSize(width: -40, height: -20),
                                                                   minSize: JumpHistoryPanel.minSize))
        var commits = 0
        card.onCommit = { _ in commits += 1 }
        let roomy = CGSize(width: 1000, height: 800)
        card.place(in: roomy)
        let chosen = card.frame
        card.place(in: CGSize(width: 260, height: 240))   // 窗口临时缩小（或开了侧栏）
        XCTAssertLessThanOrEqual(card.frame.width, 260 - 24, "小容器里卡片被夹小")
        card.place(in: roomy)
        XCTAssertEqual(card.frame, chosen, "容器恢复：卡片回到用户选的尺寸和位置")
        XCTAssertEqual(commits, 0, "只是容器变了：不写模型、不存盘")
        XCTAssertEqual(card.geometry.size, CGSize(width: 300, height: 360))
    }
}
