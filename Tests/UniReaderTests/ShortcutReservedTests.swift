import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 改快捷键时不许撞的基础命令由主菜单装配时登记的固定快捷键生成（清理方案 T9 / AL B25：原来另抄一份）。
final class ShortcutReservedTests: XCTestCase {
    @MainActor func testReservedComesFromTheMenu() {
        // 界面测试宿主也走 App 启动，菜单已装好
        XCTAssertNotNil(NSApp.mainMenu)
        let combos = Set(Shortcuts.reserved.map(\.combo))
        for c in [KeyCombo("z", .command), KeyCombo("q", .command), KeyCombo(",", .command), KeyCombo("f", .command),
                  KeyCombo("tab", .control), KeyCombo("tab", [.control, .shift]), KeyCombo("w", [.command, .option]), KeyCombo("3")] {
            XCTAssertTrue(combos.contains(c), "保留了 \(c.display)")
        }
        // 菜单里每个写死的快捷键都在保留表里；可改动作的默认键一个都不撞保留表
        for f in MainMenu.fixedShortcuts { XCTAssertTrue(combos.contains(f.combo), "\(f.name) \(f.combo.display)") }
        for a in ShortcutAction.allCases {
            XCTAssertFalse(combos.contains(a.defaultCombo), "\(a.title) 的默认键 \(a.defaultCombo.display) 撞了基础命令")
        }
        XCTAssertEqual(KeyCombo(menuKey: "\t", .control), KeyCombo("tab", .control), "菜单字符换回名字")
        XCTAssertEqual(KeyCombo(menuKey: "N", .command), KeyCombo("n", .command), "字母小写")
    }

    /// 回收站保留期 / 备份间隔：设置页与窗口共用一份选项和文字（WF 三·B9 / B10），文字里的天数等于常量。
    @MainActor func testRetentionAndIntervalTitlesMatchTheirValues() {
        for r in Trash.Retention.allCases {
            if let d = r.days { XCTAssertTrue(r.title.contains("\(d)"), "\(r.title) 写的天数 = \(d)") }
        }
        XCTAssertEqual(Set(Trash.Retention.allCases.map(\.title)).count, Trash.Retention.allCases.count)
        for h in BackupService.intervalChoices where h != 1 && h != 24 {
            XCTAssertTrue(BackupService.intervalTitle(h).contains("\(h)"), BackupService.intervalTitle(h))
        }
        XCTAssertTrue(BackupService.intervalChoices.contains(BackupService.intervalDefault), "默认间隔在可选的几档里")
        XCTAssertTrue(Trash.Retention.allCases.contains(WorkspaceManager.trashRetentionDefault))
    }
}
