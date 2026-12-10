#if DEBUG
import AppKit
import MarkdownEngineNative
import UniCore

/// 笔记里打 `[[` 的候选列表（`MARKDOWN-NOTES-PLAN.md §12` ①~④，原写「待用户实测」；原 spike 已删，之前一条测试都没有）。
/// 往真编辑区里打字（`insertText`，同输入法提交那条路）、按键交给编辑区的 `keyDown`（列表开着时先过 `keyInterceptor`）：
/// ① 列表在光标下方、贴着那一处；② 回车后正文是 `[[名字]]`、光标在后面；③ Esc 后接着打不再弹，换一处再打 `[[` 又弹；④ 切标签 / 关窗列表跟着没了。
@MainActor
enum LinkCompleteCases {
    static func linkComplete(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let target = try ws.createNote(title: "补全目标\(tag)")
        let note = try ws.createNote(title: "自测补全\(tag)")
        defer { for r in [target, note] { if let u = ws.noteURL(r) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }; ws.refreshNotes() }
        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        var closed = false
        defer { if !closed { x.dismiss(c) }; x.c.tabs.focusWindow() }
        c.tabs.tab.openMarkdown(note)
        var docs: [MarkdownDocView] = []
        _ = await x.wait(3) { docs = c.window.map(MarkdownDocView.selfTestEditors) ?? []; return !docs.isEmpty }
        guard let doc = docs.first, let win = c.window else { throw SelfTestFailure("编辑区没出来") }
        let ed = doc.selfTestEditor, links = doc.selfTestLinks
        doc.text = "第一行\n"
        await x.sleep(0.2)
        func caretToEnd() { ed.select(NSRange(location: (ed.engine.substring(NSRange(location: 0, length: 1_000_000)).0 as NSString).length, length: 0)) }
        func type(_ s: String) async { ed.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)); await x.sleep(0.15) }
        func key(_ code: UInt16, _ ch: String) async {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                        context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code) {
                ed.keyDown(with: e)
            }
            await x.sleep(0.15)
        }
        func source() -> String { ed.engine.substring(NSRange(location: 0, length: 1_000_000)).0 }

        // ①
        caretToEnd()
        await type("[[")
        await type("补全目标")
        _ = await x.wait(2) { links.selfTestPopupFrame != nil }
        let frame = links.selfTestPopupFrame, anchor = links.selfTestAnchor
        x.check(frame != nil, "打 [[补全目标：候选列表弹出来了")
        if let f = frame, let a = anchor {
            x.check(f.maxY <= a.minY + 1 && a.minY - f.maxY < 30 && abs(f.minX - a.minX) < 40,
                    "列表在光标下方、贴着那一处（列表顶 \(Int(f.maxY))、那一处底 \(Int(a.minY))；左边 \(Int(f.minX)) / \(Int(a.minX))）")
        }

        // ②
        await key(36, "\r")
        let src = source() as NSString
        let link = "[[补全目标\(tag)]]"
        let r = src.range(of: link)
        x.check(r.location != NSNotFound && links.selfTestPopupFrame == nil, "回车：正文成了 \(link)、列表收起（\(source().replacingOccurrences(of: "\n", with: "⏎"))）")
        x.check(ed.selectedRange().location == r.location + r.length, "光标在链接后面（\(ed.selectedRange().location) / \(r.location + r.length)）")
        x.check(!source().contains("]]]]"), "没有多出一对括号")

        // ③
        await type(" [[补全")
        _ = await x.wait(2) { links.selfTestPopupFrame != nil }
        let shownAgain = links.selfTestPopupFrame != nil
        await key(53, "\u{1b}")
        let hiddenByEsc = links.selfTestPopupFrame == nil
        await type("目")
        x.check(shownAgain && hiddenByEsc && links.selfTestPopupFrame == nil, "Esc 收起后接着打字不再弹")
        caretToEnd()
        await type("\n[[补全")
        _ = await x.wait(2) { links.selfTestPopupFrame != nil }
        x.check(links.selfTestPopupFrame != nil, "换一处再打 [[：又弹出来（正在打：\(links.selfTestAnchor != nil)；光标 \(ed.selectedRange().location)；正文 \(source().replacingOccurrences(of: "\n", with: "⏎"))）")

        // ④ 切到别的标签：列表跟着没了；切回来再打一次，关窗：也没了
        win.tabGroup?.selectedWindow = x.c.window
        _ = await x.wait(2) { links.selfTestPopupFrame == nil }
        x.check(links.selfTestPopupFrame == nil, "列表开着时切标签：列表没了")
        win.tabGroup?.selectedWindow = win
        await x.sleep(0.3)
        caretToEnd()
        await type("\n[[补全")
        _ = await x.wait(2) { links.selfTestPopupFrame != nil }
        let openBeforeClose = links.selfTestPopupFrame != nil
        x.dismiss(c)
        closed = true
        _ = await x.wait(2) { links.selfTestPopupFrame == nil }
        x.check(openBeforeClose && links.selfTestPopupFrame == nil, "列表开着时关窗：列表没了")
    }
}
#endif
