import AppKit
import UniCore

/// 把一次没做成的操作告诉用户（清理方案 P0-7）：在发起它的那扇窗口上以 sheet 显示——标题「这一步没能完成」，正文是原因。
/// 窗口给不出（视图还没进窗口）就挂在当前的主窗口上；一扇窗口都没有才响一声、写日志。
/// 原来各处各写一份 `NSAlert`（有的 `runModal` 挡住整个 App），而更多地方失败了根本不说；会失败的操作现在都 `throws`，调用方接住了就调这里。
@MainActor
enum Alerts {
    static func report(_ error: Error, in window: NSWindow?) {
        report(message: error.localizedDescription, in: window)
    }

    static func report(message: String, in window: NSWindow?) {
        let a = NSAlert()
        a.messageText = L("Could not complete that")
        a.informativeText = message
        a.addButton(withTitle: L("OK"))
        guard let win = window ?? NSApp.keyWindow ?? NSApp.mainWindow else {
            NSSound.beep()
            DiagLog.ws("[ALERT] 没有窗口可挂，只记日志：\(message)")
            return
        }
        a.beginSheetModal(for: win)
    }
}
