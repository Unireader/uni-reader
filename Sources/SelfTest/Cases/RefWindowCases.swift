#if DEBUG
import AppKit
import UniCore

/// 参考窗独立窗口第一次弹出的落点（`REF-WINDOW-PLAN.md §11.3` b，原写「待真机验」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 没有窗口位置记忆时，落在阅读窗右下角内侧（离右边、下边各 24 点）、尺寸 = 覆盖层记着的尺寸——看起来是覆盖层原地弹出来的；
/// 之后按位置记忆。
/// 只改自测副本自己的偏好设置（窗口位置记忆、参考窗形态），用完放回。
@MainActor
enum RefWindowCases {
    static func refWindowFirstPlacement(_ x: SelfTestContext) async throws {
        guard let host = x.c.window else { throw SelfTestFailure("没有阅读窗") }
        let d = UserDefaults.standard, frameKey = "NSWindow Frame RefWindow"
        let savedFrame = d.object(forKey: frameKey)
        let model = x.c.refWindow
        let mode0 = model.mode
        defer {
            if model.isOpen { model.close() }
            model.setMode(mode0)
            if let savedFrame { d.set(savedFrame, forKey: frameKey) } else { d.removeObject(forKey: frameKey) }
        }
        if model.isOpen { model.close() }
        await x.sleep(0.2)
        d.removeObject(forKey: frameKey)
        model.setMode(.window)
        x.c.toggleReference()
        _ = await x.wait(3) { x.c.refWindowController?.window?.isVisible == true }
        guard let win = x.c.refWindowController?.window else { throw SelfTestFailure("参考窗独立窗口没出来") }
        let f = win.frame, h = host.frame, size = model.size
        x.check(abs(f.width - size.width) < 1 && abs(f.height - size.height) < 1,
                "第一次弹出：尺寸 = 覆盖层记着的尺寸（\(Int(f.width))×\(Int(f.height))，应为 \(Int(size.width))×\(Int(size.height))）")
        x.check(abs(f.maxX - (h.maxX - 24)) < 1 && abs(f.minY - (h.minY + 24)) < 1,
                "落在阅读窗右下角内侧（右边差 \(Int(h.maxX - f.maxX))、下边差 \(Int(f.minY - h.minY))，应各 24）")

        // 之后按记忆：挪开、关掉、再打开 → 回到挪过的地方
        let moved = f.offsetBy(dx: -150, dy: 80)
        win.setFrame(moved, display: false)
        model.close()
        _ = await x.wait(2) { x.c.refWindowController == nil }
        x.c.toggleReference()
        _ = await x.wait(3) { x.c.refWindowController?.window?.isVisible == true }
        let again = x.c.refWindowController?.window?.frame ?? .zero
        x.check(abs(again.minX - moved.minX) < 1 && abs(again.minY - moved.minY) < 1, "再打开：回到上次挪到的地方（按位置记忆）")
    }
}
#endif
