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
}
#endif
