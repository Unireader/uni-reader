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

    /// 显示一个弹窗：给了窗口就挂成那扇窗口的 sheet，否则整个 App 模态（`runModal`）。`then` 拿到按了哪个按钮。
    /// 清理方案 T14 / WC B1：原来约 25 处各写「if let win … beginSheetModal … else … runModal」。
    static func present(_ a: NSAlert, in window: NSWindow?, then: ((NSApplication.ModalResponse) -> Void)? = nil) {
        if let window {
            a.beginSheetModal(for: window, completionHandler: then)
        } else {
            let r = a.runModal()
            then?(r)
        }
    }

    /// 存 / 开文件面板：同上。
    static func present(_ p: NSSavePanel, in window: NSWindow?, then: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window { p.beginSheetModal(for: window, completionHandler: then) } else { then(p.runModal()) }
    }

    /// 二次确认：确认按钮在前（`destructive` = 标成破坏性的红字），取消在后；按了确认才调 `then`。
    static func confirm(_ title: String, message: String = "", confirm: String, destructive: Bool = false,
                        in window: NSWindow?, then: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        let ok = a.addButton(withTitle: confirm)
        ok.hasDestructiveAction = destructive
        a.addButton(withTitle: L("Cancel"))
        present(a, in: window) { if $0 == .alertFirstButtonReturn { then() } }
    }

    /// 让用户输入一行（改名、新建）：输入框预填 `initial`、全选；按确认且非空才调 `then`（去掉首尾空白）。
    static func askText(_ title: String, message: String = "", initial: String = "", placeholder: String = "",
                        confirm: String, in window: NSWindow?, then: @escaping (String) -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        let ok = a.addButton(withTitle: confirm)
        a.addButton(withTitle: L("Cancel"))
        let field = NSTextField(string: initial)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        // 回车 = 按确认（不接这一下回车会被输入框吃掉）
        field.target = ok
        field.action = #selector(NSButton.performClick(_:))
        a.accessoryView = field
        a.window.initialFirstResponder = field
        DispatchQueue.main.async { field.currentEditor()?.selectAll(nil) }
        present(a, in: window) { r in
            let t = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if r == .alertFirstButtonReturn, !t.isEmpty { then(t) }
        }
    }
}
