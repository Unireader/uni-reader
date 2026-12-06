import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 按身份记选择，别按下标（清理方案 P0-28）：列表一变，同一个下标就是别的东西了。
final class SelectionByIdentityTests: XCTestCase {
    @MainActor private func table(in v: NSView) -> NSTableView? {
        if let t = v as? NSTableView { return t }
        for s in v.subviews { if let t = table(in: s) { return t } }
        return nil
    }

    @MainActor func testWelcomeListKeepsTheSelectedWorkspaceWhenRowsAreAddedAbove() throws {
        let view = WorkspacesWelcomeView(appName: "UniReader", version: "1", icon: NSImage(size: NSSize(width: 16, height: 16)))
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        func entry(_ id: String) -> WorkspacesWelcomeView.Item { .entry(id: id, icon: icon, title: id, detail: "") }
        view.items = [.header("本机"), entry("local:英语"), entry("local:政治")]
        let t = try XCTUnwrap(table(in: view))
        t.selectRowIndexes([2], byExtendingSelection: false)
        XCTAssertEqual(view.selectedIndex, 2)
        // 新连上一台服务器 / 多了一个最近工作区：前面多出两行
        view.items = [.header("本机"), entry("local:数学"), entry("local:英语"), entry("local:政治"), .header("服务器")]
        XCTAssertEqual(view.selectedIndex, 3, "选中的还是「政治」（原来停在第 2 行，变成了「英语」）")
        view.items = [.header("本机"), entry("local:数学")]
        XCTAssertEqual(view.selectedIndex, -1, "选中的那个不在了：不选，别落到别的行上")
    }

    func testNewBoardRemembersTheTemplateItselfNotItsPosition() throws {
        let suite = "selection-test-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        XCTAssertEqual(NewBoardSheetController.rememberedTemplate(d), .blank, "没记过：空白")
        d.set(2, forKey: NewBoardSheetController.legacyTemplateKey)
        XCTAssertEqual(NewBoardSheetController.rememberedTemplate(d), BoardTemplate.allCases[2], "老版本记的第几项：读一次照旧认")
        d.set(BoardTemplate.cornell.rawValue, forKey: NewBoardSheetController.templateKey)
        XCTAssertEqual(NewBoardSheetController.rememberedTemplate(d), .cornell, "新记法：按模板本身")
        d.set("没有这种模板", forKey: NewBoardSheetController.templateKey)
        d.removeObject(forKey: NewBoardSheetController.legacyTemplateKey)
        XCTAssertEqual(NewBoardSheetController.rememberedTemplate(d), .blank, "认不出：空白")
    }
}
