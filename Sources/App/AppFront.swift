import AppKit

/// 把 App / 窗口拿到前面的**唯一入口**（lint 规则 `front-only-here` 查：别处不许直接调 `NSApp.activate` / `makeKeyAndOrderFront`）。
///
/// 平时与直接调系统接口一样。**测试里不打扰用户**（用户 2026-12-10 定）：自测副本（`scripts/selftest.sh`）与界面测试宿主
/// （`scripts/uitest.sh`）不激活 App、不抢键盘焦点，窗口放在比普通窗口低一层的位置——照常上屏、照常画，
/// 但始终压在用户所有窗口的后面。
@MainActor
enum AppFront {
    /// 眼下是不是在测试副本里跑（不抢前台）。
    static var quiet: Bool {
        #if DEBUG
        return SelfTest.isActive || TestHost.isHosting
        #else
        return false
        #endif
    }

    /// 测试里窗口放的层：比普通窗口低一层，在所有 App 的普通窗口后面、桌面前面。
    static let backLevel = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)

    /// 把 App 切到前台（测试里什么都不做）。
    static func activate() {
        guard !quiet else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 窗口上屏前调：测试里先把它放到最后面那层（新建的窗口、加进标签组的窗口都要过这一道）。
    /// 界面测试里用例自己建、没走这里的窗口，由测试包的 `TestWindowGuard` 在上屏那一下兜住。
    static func place(_ w: NSWindow?) {
        guard quiet, let w, w.level != backLevel else { return }
        w.level = backLevel
    }

    /// 让窗口上屏并成为 key（`makeKeyAndOrderFront`）；测试里放在最后面那层再上屏。
    static func show(_ w: NSWindow?) {
        guard let w else { return }
        place(w)
        w.makeKeyAndOrderFront(nil)
    }

    /// `NSWindowController.showWindow`（先按需载入窗口），测试里同样放在最后面。
    static func show(_ c: NSWindowController) {
        place(c.window)
        c.showWindow(nil)
    }

    /// 只上屏、不当 key（`orderFront`）。
    static func orderFront(_ w: NSWindow?) {
        guard let w else { return }
        place(w)
        w.orderFront(nil)
    }
}
