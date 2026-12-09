#if DEBUG
import AppKit
import UniCore

/// 编辑菜单与单键走响应者链（清理方案第 67 项）：经阅读窗口的入口（撤销 / 重做的动作、`sendEvent` 的按键、
/// 剪切等五项落到窗口控制器）核对落到了对的地方——阅读区、开着的草稿纸、或文字框自己。
/// 自测副本的窗口不当 key 窗口，菜单快捷键按不出来，所以直接调窗口的入口（与菜单项走的是同一条）。
@MainActor
enum EditMenuCases {

    private static func key(_ chars: String, code: UInt16, in win: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: win.windowNumber, context: nil, characters: chars,
                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    static func editMenu(_ x: SelfTestContext) async throws {
        let app = x.app, tab = x.pdfTab, s = tab.session
        guard let win = x.c.window as? ReaderNSWindow else { throw SelfTestFailure("阅读窗口不是 ReaderNSWindow") }
        if tab.docID != x.docId { tab.select(x.docId) }
        if s.openPadID != nil { s.openPadID = nil }
        await x.sleep(0.3)
        let inkBefore = x.inkSnapshot()
        let mode0 = app.padMode
        defer { if app.padMode != mode0 { app.setPadMode(mode0) } }
        win.makeFirstResponder(nil)
        let undoItem = NSMenuItem(title: "", action: #selector(ReaderNSWindow.undo(_:)), keyEquivalent: "")
        let undo = #selector(ReaderNSWindow.undo(_:)), redo = #selector(ReaderNSWindow.redo(_:))

        // —— 阅读区 ——
        x.check(x.c.editSurface is ReaderView, "没开草稿纸：落点是阅读区")
        await x.drawStrokes(count: 1)
        let n1 = s.strokes.count
        x.check(win.validateMenuItem(undoItem) && undoItem.title != L("Undo"), "写了一笔：撤销可用，标题带上这一步（\(undoItem.title)）")
        x.check(win.tryToPerform(undo, with: nil), "撤销动作有人接")
        x.check(s.strokes.count == n1 - 1, "撤销：这一笔没了（\(n1) → \(s.strokes.count)）")
        _ = win.tryToPerform(redo, with: nil)
        x.check(s.strokes.count == n1, "重做：回来了")
        x.check(win.tryToPerform(#selector(NSText.copy(_:)), with: nil), "拷贝落到了窗口控制器（焦点在窗口本身）")

        win.sendEvent(key("e", code: 14, in: win))
        x.check(app.padMode == "erase", "按 E：切到橡皮（\(app.padMode)）")
        win.sendEvent(key("e", code: 14, in: win))
        x.check(app.padMode == "note", "再按 E：回到写字")

        // —— 文字框拿着焦点：单键、撤销都归它 ——
        let field = NSTextField(frame: NSRect(x: 20, y: 20, width: 120, height: 22))
        win.contentView?.addSubview(field)
        win.makeFirstResponder(field)
        x.check(win.typingHasFocus && win.undoBelongsToText, "文字框拿着焦点")
        win.sendEvent(key("e", code: 14, in: win))
        x.check(app.padMode == "note", "文字框里按 E：不切橡皮")
        _ = win.tryToPerform(undo, with: nil)
        x.check(s.strokes.count == n1, "文字框里撤销：不动阅读区的笔迹")
        field.removeFromSuperview()
        win.makeFirstResponder(nil)

        // —— 草稿纸开着：落点是纸，工具键仍可用 ——
        let pad = app.addScratchPad(in: s, page: s.currentPageIndex, nx: 0.5, ny: 0.5)
        defer {
            s.scratchStrokes.removeAll { $0.padId == pad.id }
            s.scratchPads.removeAll { $0.id == pad.id }
        }
        _ = await x.wait(2) { x.c.editSurface is ScratchPadNSView }
        x.check(x.c.editSurface is ScratchPadNSView, "开了草稿纸：落点是纸")
        app.scratchInkBegin(in: s, pad: pad.id, color: .defaultInk, width: 3, points: [InkPoint(100, 100, 0.5)])
        app.scratchInkAppend((1..<20).map { InkPoint(100 + Float($0) * 5, 100, 0.5) }, in: s)
        app.scratchInkEnd(in: s)
        let m1 = s.strokes(pad: pad.id).count
        _ = win.tryToPerform(undo, with: nil)
        x.check(m1 == 1 && s.strokes(pad: pad.id).isEmpty, "纸上写一笔再撤销：撤的是纸上的（\(m1) → \(s.strokes(pad: pad.id).count)）")
        x.check(s.strokes.count == n1, "阅读区的笔迹没动")
        win.sendEvent(key("e", code: 14, in: win))
        x.check(app.padMode == "erase", "纸开着按 E：工具键照样切橡皮")
        win.sendEvent(key("e", code: 14, in: win))
        win.sendEvent(key("\u{1b}", code: 53, in: win))
        _ = await x.wait(2) { s.openPadID == nil }
        x.check(s.openPadID == nil, "按 Esc：关纸")
        _ = await x.wait(2) { x.c.editSurface is ReaderView }
        x.check(x.c.editSurface is ReaderView, "关纸后落点回到阅读区")

        await x.removeInk(addedSince: inkBefore)
    }
}
#endif
