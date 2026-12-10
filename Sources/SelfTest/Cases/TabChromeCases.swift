#if DEBUG
import AppKit
import UniCore

/// 系统窗口标签之间的界面状态（`NATIVE-TABS-PLAN.md §10.5.1` 第 1、6、8 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 切标签时侧栏 / Inspector 跟着上一个标签摆；平板跟到新标签；同一工作区开几个标签，「管理备份」只弹一张表。
@MainActor
enum TabChromeCases {
    static func tabChrome(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let win = x.c.window else { throw SelfTestFailure("没有 AppDelegate / 窗口") }
        guard let c2 = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了标签") }
        let sidebar0 = x.c.sidebarItem.isCollapsed
        defer {
            x.c.sidebarItem.isCollapsed = sidebar0
            x.dismiss(c2)
            x.c.tabs.focusWindow()
        }
        await x.resetInspector()

        // 第 1 条：前一个标签打开 Inspector、换到「目录」页、收起侧栏 → 切过去后新标签照这样摆
        x.c.setInspector(open: true)
        x.c.selfTestInspector.show(tab: .contents)
        x.c.sidebarItem.isCollapsed = true
        await x.sleep(0.5)
        guard let before = x.c.chromeSnapshot() else { throw SelfTestFailure("前一个标签的界面没建") }
        win.tabGroup?.selectedWindow = c2.window
        _ = await x.wait(3) { c2.chromeSnapshot() != nil }
        await x.sleep(0.4)
        let after = c2.chromeSnapshot()
        x.check(after?.sidebarCollapsed == before.sidebarCollapsed && after?.inspectorCollapsed == before.inspectorCollapsed
                && after?.inspectorTab == before.inspectorTab,
                "切标签：侧栏收着、Inspector 开着停在目录页，都跟上一个标签一样")
        x.check(abs((after?.inspectorWidth ?? 0) - before.inspectorWidth) < 1.5,
                "切标签：Inspector 宽度一样（\(Int(before.inspectorWidth)) → \(Int(after?.inspectorWidth ?? -1))）")

        // 第 8 条：切标签后平板跟到新标签。跟随是在窗口成为 key 时拉过去的（`windowDidBecomeKey` → `bringToFront`）；
        // 用户点标签时 App 在前台、系统会发这条，自测副本不在前台（`AppFront`）、系统不发，这里替系统发一次
        c2.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: c2.window))
        _ = await x.wait(2) { x.app.padSession === c2.tabs.tab.session }
        x.check(x.app.padSession === c2.tabs.tab.session, "切标签：平板跟到新标签")
        win.tabGroup?.selectedWindow = win
        x.c.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: win))
        _ = await x.wait(2) { x.app.padSession === x.c.tabs.tab.session }
        for c in [x.c, c2] { c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: c.window)) }   // 替系统发的 key 收回来
        x.c.sidebarItem.isCollapsed = sidebar0
        await x.resetInspector()

        // 第 6 条：同一工作区三个标签，「管理备份…」只弹一张表、弹在眼下在用的那扇
        guard let c3 = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了第三个标签") }
        defer { x.dismiss(c3) }
        win.tabGroup?.selectedWindow = win
        await x.sleep(0.3)
        delegate.showWorkspaceBackups(for: x.ws)
        _ = await x.wait(3) { x.ws.readers.all.contains { $0.window?.attachedSheet != nil } }
        let withSheet = x.ws.readers.all.filter { $0.window?.attachedSheet != nil }
        x.check(withSheet.count == 1, "管理备份：三个标签只弹一张表（\(withSheet.count) 张）")
        x.check(withSheet.first === x.ws.readers.preferred, "表弹在眼下在用的那扇")
        for c in withSheet { if let w = c.window, let s = w.attachedSheet { w.endSheet(s) } }
        await x.sleep(0.3)
    }

    /// 第 2 条：关掉最前面的标签，接着显示的相邻标签照被关的那个摆（侧栏收合、Inspector 开合 / 页签 / 宽度）。
    static func closeFrontTab(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let win = x.c.window else { throw SelfTestFailure("没有 AppDelegate / 窗口") }
        guard let c2 = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        var closed = false
        let sidebar0 = x.c.sidebarItem.isCollapsed
        defer {
            if !closed { x.dismiss(c2) }
            x.c.sidebarItem.isCollapsed = sidebar0
            x.c.tabs.focusWindow()
        }
        _ = await x.wait(3) { c2.chromeSnapshot() != nil }
        await x.resetInspector()
        c2.setInspector(open: true)
        c2.selfTestInspector.show(tab: .notes)
        c2.sidebarItem.isCollapsed = !sidebar0
        await x.sleep(0.5)
        guard let before = c2.chromeSnapshot() else { throw SelfTestFailure("要关的标签界面没建") }
        c2.window?.performClose(nil)
        closed = true
        _ = await x.wait(3) { win.tabGroup?.selectedWindow === win }
        await x.sleep(0.4)
        let after = x.c.chromeSnapshot()
        x.check(win.tabGroup?.selectedWindow === win, "关掉最前面的标签：接着显示相邻那个")
        x.check(after?.sidebarCollapsed == before.sidebarCollapsed && after?.inspectorCollapsed == before.inspectorCollapsed
                && after?.inspectorTab == before.inspectorTab && abs((after?.inspectorWidth ?? 0) - before.inspectorWidth) < 1.5,
                "接替的标签照被关的那个摆：侧栏收合、Inspector 开着停在笔记页、宽度一样")
        await x.resetInspector()
    }

    /// 第 7 条：⌥S（菜单「框选截图给 AI」）开关框选截图工具，菜单项跟着打勾。走主菜单里那一项本身。
    static func snipMenu(_ x: SelfTestContext) async throws {
        func find(_ m: NSMenu?) -> NSMenuItem? {
            for it in m?.items ?? [] {
                if it.action == #selector(MenuActions.toggleSnipTool(_:)) { return it }
                if let f = find(it.submenu) { return f }
            }
            return nil
        }
        guard let item = find(NSApp.mainMenu), let menu = item.menu, let target = item.target as? NSMenuItemValidation else {
            throw SelfTestFailure("主菜单里没有「框选截图」")
        }
        let tool0 = x.app.pointerTool
        defer { x.app.pointerTool = tool0 }
        x.app.pointerTool = .textSelect
        x.check(item.keyEquivalent == "s" && item.keyEquivalentModifierMask == [.option], "快捷键是 ⌥S（\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)）")
        menu.performActionForItem(at: menu.index(of: item))
        _ = target.validateMenuItem(item)
        x.check(x.app.pointerTool == .snip && item.state == .on, "按一下：换成框选截图工具、菜单上打勾")
        menu.performActionForItem(at: menu.index(of: item))
        _ = target.validateMenuItem(item)
        x.check(x.app.pointerTool == .textSelect && item.state == .off, "再按一下：回到选文字、勾去掉")
    }

    /// NATIVE-TABS §10.5.1 第 5 条（菜单那一半）：「显示 / 隐藏侧边栏」「显示 / 隐藏检查器」的标题跟着状态变；
    /// 只对 PDF 有意义的项（到第几页、加书签、画板模式）在笔记标签里变灰，「重命名笔记」只在笔记标签里能点。
    /// 走窗口自己的 `validateMenuItem`（主菜单那几项落到 key 窗口这一扇判断）。
    static func menuValidation(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let c = x.c, sidebar0 = c.sidebarItem.isCollapsed
        func item(_ a: Selector, in w: ReaderWindowController? = nil) -> (enabled: Bool, title: String) {
            let it = NSMenuItem(title: "", action: a, keyEquivalent: "")
            let ok = (w ?? c).validateMenuItem(it)
            return (ok, it.title)
        }
        defer { c.sidebarItem.isCollapsed = sidebar0 }
        c.sidebarItem.isCollapsed = false
        x.check(item(#selector(ReaderWindowController.toggleSidebarPane(_:))).title == L("Hide Sidebar"), "侧栏开着：菜单写「隐藏侧边栏」")
        c.sidebarItem.isCollapsed = true
        x.check(item(#selector(ReaderWindowController.toggleSidebarPane(_:))).title == L("Show Sidebar"), "侧栏收着：菜单写「显示侧边栏」")
        c.setInspector(open: true)
        x.check(item(#selector(ReaderWindowController.toggleInspectorPane(_:))).title == L("Hide Inspector"), "检查器开着：菜单写「隐藏检查器」")
        c.setInspector(open: false)
        x.check(item(#selector(ReaderWindowController.toggleInspectorPane(_:))).title == L("Show Inspector"), "检查器收着：菜单写「显示检查器」")
        await x.resetInspector()

        let pdfOnly = [#selector(ReaderWindowController.goToPage(_:)), #selector(ReaderWindowController.addBookmarkHere(_:)),
                       #selector(ReaderWindowController.toggleCanvasMode(_:))]
        x.check(pdfOnly.allSatisfy { item($0).enabled }, "PDF 标签：到第几页 / 加书签 / 画板模式能点")
        x.check(!item(#selector(ReaderWindowController.renameCurrentNote(_:))).enabled, "PDF 标签：「重命名笔记」灰")
        let ref = try x.ws.createNote(title: "自测菜单\(UUID().uuidString.prefix(4))")
        let (nc, _) = try delegate.show(.markdown(ref), in: x.ws, window: c, activate: false)
        defer {
            if nc !== c { x.dismiss(nc) } else if c.tabs.tab.docID != x.docId { c.tabs.tab.select(x.docId) }
            if let u = x.ws.noteURL(ref) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
            x.ws.refreshNotes()
            c.tabs.focusWindow()
        }
        _ = await x.wait(3) { nc.tabs.tab.noteRef == ref }
        x.check(nc.tabs.tab.noteRef == ref, "前提：笔记开在了一个标签里")
        x.check(pdfOnly.allSatisfy { !item($0, in: nc).enabled }, "笔记标签：到第几页 / 加书签 / 画板模式变灰")
        x.check(item(#selector(ReaderWindowController.renameCurrentNote(_:)), in: nc).enabled, "笔记标签：「重命名笔记」能点")
    }

    /// NATIVE-TABS §10.5.1 第 3 条：后台标签（恢复出来、还没上过屏）先不建界面；第一次选中它时，在选中变化那一刻
    /// （KVO「旧 → 新」，窗口画出来之前）界面已经建好、内容装上，窗口尺寸不变。闪不闪的观感那一小半归用户。
    static func backgroundTabRealize(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let win = x.c.window, let group = win.tabGroup else { throw SelfTestFailure("没有标签组") }
        guard let c2 = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了标签") }
        defer { group.selectedWindow = win; x.dismiss(c2); x.c.tabs.focusWindow() }
        await x.sleep(0.3)
        x.check(!c2.chromeRealized, "后台标签：还没建界面")
        let frame0 = win.frame
        var realizedAtSwitch: Bool?
        let obs = group.observe(\.selectedWindow, options: [.new]) { _, _ in
            MainActor.assumeIsolated { if realizedAtSwitch == nil { realizedAtSwitch = c2.chromeRealized } }
        }
        group.selectedWindow = c2.window
        obs.invalidate()
        x.check(c2.chromeRealized, "选中它：同一轮里界面就建好了（不等下一拍）")
        x.check(realizedAtSwitch == true, "在选中变化那一刻（窗口画出来之前）界面已经建好")
        x.check(c2.readerPaneStore != nil, "内容那一块（阅读区窗格）建好了")
        x.check(c2.window.map { abs($0.frame.width - frame0.width) < 0.5 && abs($0.frame.height - frame0.height) < 0.5 } == true,
                "窗口尺寸不变（\(Int(frame0.width))×\(Int(frame0.height)) → \(Int(c2.window?.frame.width ?? 0))×\(Int(c2.window?.frame.height ?? 0))）")
    }
}
#endif
