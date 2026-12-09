import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 主菜单自检（清理方案 P0-26，审计 WC 第 16 条）：离屏建一份（不装到 App 上），断言
///  · 没有两项占同一个快捷键；
///  · 走响应者链（`target == nil`）的动作都有人接——阅读窗口 / 小窗 / 系统的窗口与文字框 / App；改了方法名忘了改菜单，这项就会永远灰着；
///  · 「清除最近」在没有最近记录时是灰的（原来菜单开着自动启用、`validateMenuItem` 默认返回 true，手动设的 isEnabled 被盖掉，永远可点）。
final class MainMenuTests: XCTestCase {
    @MainActor private func allItems(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { [$0] + ($0.submenu.map(allItems) ?? []) }
    }

    @MainActor private func actions() throws -> MenuActions {
        MenuActions(app: try XCTUnwrap((NSApp.delegate as? AppDelegate)?.appModel, "测试宿主里有 AppDelegate"))
    }

    @MainActor func testNoTwoItemsShareAShortcut() throws {
        let a = try actions()   // 菜单项的 target 是弱引用：App 里由 AppDelegate 持有，这里持有到测试结束
        let items = allItems(MainMenu.build(actions: a))
        defer { withExtendedLifetime(a) {} }
        XCTAssertGreaterThan(items.count, 40, "菜单建出来了")
        var seen: [String: String] = [:]
        for it in items where !it.keyEquivalent.isEmpty {
            var mods = it.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            var key = it.keyEquivalent
            if key.count == 1, key.uppercased() == key, key.lowercased() != key { mods.insert(.shift); key = key.lowercased() }   // 大写字母 = 带 Shift
            let combo = "\(mods.rawValue)-\(key)"
            if let other = seen[combo] { XCTFail("「\(it.title)」与「\(other)」占了同一个快捷键（\(key)）") }
            seen[combo] = it.title
        }
    }

    @MainActor func testEveryResponderChainActionHasAReceiver() throws {
        let receivers: [AnyClass] = [ReaderWindowController.self, ReaderNSWindow.self, NoteWindowController.self, NSWindow.self,
                                     NSApplication.self, NSTextView.self, AppDelegate.self]
        let a = try actions()   // 同上：持有到测试结束，否则 target 被清成 nil、被误当成走响应者链
        defer { withExtendedLifetime(a) {} }
        for it in allItems(MainMenu.build(actions: a)) {
            guard it.target == nil, let sel = it.action else { continue }
            XCTAssertTrue(receivers.contains { $0.instancesRespond(to: sel) },
                          "「\(it.title)」的动作 \(NSStringFromSelector(sel)) 没有人接（改名后忘了改菜单？）")
        }
    }

    @MainActor func testClearRecentIsDisabledWhenThereIsNothingToClear() throws {
        let a = try actions()
        WorkspaceRegistry.shared.clearRecents()   // 测试宿主自己的记录（另起包名、临时家目录），不碰用户的
        let menu = NSMenu()
        a.recentDelegate.menuNeedsUpdate(menu)
        let clear = try XCTUnwrap(menu.items.first { $0.action == #selector(MenuActions.clearRecents(_:)) })
        XCTAssertTrue(clear.target === a)
        XCTAssertFalse(a.validateMenuItem(clear), "没有最近记录：「清除最近」是灰的")
    }

    /// 编辑七项走响应者链（清理方案第 67 项）：`target == nil`、标准动作；撤销 / 重做由阅读窗口接（`NSWindow` 本身就接，
    /// 落不到控制器），剪切等五项由阅读窗口控制器接。
    @MainActor func testEditItemsGoThroughTheResponderChain() throws {
        let a = try actions()
        defer { withExtendedLifetime(a) {} }
        let edit = try XCTUnwrap(MainMenu.build(actions: a).items.first { $0.submenu?.title == L("Edit") }?.submenu)
        let want: [(Selector, AnyClass)] = [
            (#selector(ReaderNSWindow.undo(_:)), ReaderNSWindow.self), (#selector(ReaderNSWindow.redo(_:)), ReaderNSWindow.self),
            (#selector(NSText.cut(_:)), ReaderWindowController.self), (#selector(NSText.copy(_:)), ReaderWindowController.self),
            (#selector(NSText.paste(_:)), ReaderWindowController.self), (#selector(NSText.delete(_:)), ReaderWindowController.self),
            (#selector(NSText.selectAll(_:)), ReaderWindowController.self),
        ]
        for (sel, cls) in want {
            let found: NSMenuItem? = edit.items.first(where: { $0.action == sel })
            let it = try XCTUnwrap(found, "编辑菜单里有 \(NSStringFromSelector(sel))")
            XCTAssertNil(it.target, "\(it.title) 走响应者链")
            XCTAssertTrue(cls.instancesRespond(to: sel), "\(cls) 接 \(NSStringFromSelector(sel))")
        }
    }
}
