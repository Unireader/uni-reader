#if DEBUG
import MarkdownEngineNative
import UIKit
import UniCore

/// Markdown 笔记与批注的排版显示、笔记里的链接。
extension SelfTest {
    static let noteText = """
    ---
    tags: [自测]
    ---
    # 极限

    正文里有**加粗**、`代码`和公式 $\\lim_{x \\to 0} \\frac{\\sin x}{x} = 1$，见 [[样书#page=12]] 与 [[导数]]，还有 [[不存在的笔记]]。

    $$\\int_0^1 x^2 \\, dx = \\frac{1}{3}$$

    | 函数 | 极限 | 说明 |
    |---|---|---|
    | $\\frac{\\sin x}{x}$ | 1 | 重要极限，手机上这一列放不下就改成卡片 |
    | $(1 + x)^{1/x}$ | $e$ | 第二个重要极限 |

    ```swift
    let e = 2.718281828
    ```

    ![[导数]]
    """

    /// 返回时停在书库、没有开着的书。
    func notes(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace, fm = FileManager.default
        guard let root = ws.folder?.appendingPathComponent("Notes") else { return }
        try fm.createDirectory(at: root.appendingPathComponent("数学"), withIntermediateDirectories: true)
        try Self.noteText.write(to: root.appendingPathComponent("数学/极限.md"), atomically: true, encoding: .utf8)
        try "# 导数\n\n变化率，用极限定义。".write(to: root.appendingPathComponent("导数.md"), atomically: true, encoding: .utf8)
        ws.refreshNotes()
        check(ws.allNotes.count == 2, "扫到两篇笔记", "\(ws.allNotes.count)")
        check(LibraryViewController.dirName("dir:ws:数学") == "数学" && LibraryViewController.dirName("dir:ws:数学/第 1 章: 极限") == "第 1 章: 极限", "笔记目录的名字")
        let ref = NoteRef(sourceID: NoteRoot.workspaceID, relPath: "数学/极限.md")

        split.open(note: ref, push: false)
        // 手机上书的推入动画还没播完时，系统把换内容推迟到动画结束：要等，不能开完马上看
        _ = await wait { split.detailTop is MarkdownNoteViewController }
        guard let vc = split.detailTop as? MarkdownNoteViewController else { throw Stop(description: "笔记没打开") }
        check(await wait { vc.isViewLoaded && vc.editor.bounds.height > 300 }, "笔记排好版")
        let e = vc.editor!
        check(e.text == Self.noteText && !vc.hasUnsaved, "显示的就是文件里的原文，打开不算改过")
        await pause(0.5)
        shot("9a-笔记")
        besideLibrary(e, "笔记")

        // 外面改了文件（同步拉来的也走这里）
        let more = Self.noteText + "\n\n末尾加一段。"
        try more.write(to: root.appendingPathComponent("数学/极限.md"), atomically: true, encoding: .utf8)
        ws.emit(.notesChangedOnDisk(paths: []))
        check(await wait { e.text == more }, "文件变了，开着的跟着换")

        // 打字：停手就存；工具条的加粗；撤销
        let file = root.appendingPathComponent("数学/极限.md")
        func disk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        e.select(NSRange(location: (e.text as NSString).length, length: 0))
        _ = e.becomeFirstResponder()
        e.insertText("\n\n手机上写的")
        check(vc.hasUnsaved && MarkdownDocView.unsavedRefs(of: ws) == [ref] && ws.openNoteSyncSkip().count == 1, "刚打的字：算没存，同步这一轮绕开它")
        check(await wait(3) { disk().hasSuffix("手机上写的") && !vc.hasUnsaved }, "停手后自动存进文件")
        let n = (e.text as NSString).length
        e.select(NSRange(location: n - 5, length: 2))
        let c = MarkdownFormat.wrap(e.text, e.selectedRange(), open: "**", close: "**")
        e.replace(c.range, with: c.replacement); e.select(c.selection)
        check(e.text.hasSuffix("**手机**上写的") && e.selectedText == "手机", "加粗选中的字，选区还在", String(e.text.suffix(12)))
        if e.engine.undo() { e.engineDidChange() }
        check(e.text.hasSuffix("手机上写的") && !e.text.hasSuffix("**手机**上写的"), "撤销加粗")
        // 本机有没存的字时，外面改了文件：以本机为准
        e.select(NSRange(location: (e.text as NSString).length, length: 0))
        e.insertText("，还没存")
        try "别处改的".write(to: file, atomically: true, encoding: .utf8)
        ws.emit(.notesChangedOnDisk(paths: []))
        await pause(0.1)
        check(e.text.hasSuffix("还没存"), "有没存的字：外面的改动不冲掉它")
        vc.flush()
        check(disk().hasSuffix("还没存"), "离开前立刻补存")
        await pause(0.4)
        shot("9c-笔记编辑")
        check(!e.spellCheck, "拼写检查关着（用户定）")
        // 页内查找：系统的查找栏，找到的那处选中
        e.select(NSRange(location: 0, length: 0))
        e.showFindBar()
        check(await wait { e.findInteraction?.isFindNavigatorVisible == true }, "查找栏打开")
        await pause(0.4)
        e.findInteraction?.searchText = "手机上写的"   // 只换栏里的字；用户打字时才会自己搜，这里替它搜
        let find = e.findInteraction?.activeFindSession
        find?.performSearch(query: "手机上写的", options: nil)
        check(await wait { find?.resultCount == 1 }, "查到一处", "\(find?.resultCount ?? -1) 处")
        if e.selectedText != "手机上写的" { find?.highlightNextResult(in: .forward) }
        check(await wait { e.selectedText == "手机上写的" }, "查到的那处选中", e.selectedText)
        await pause(0.4)
        shot("9e-笔记查找")
        e.findInteraction?.dismissFindNavigator()
        check(await wait { e.findInteraction?.isFindNavigatorVisible == false }, "查找栏收起")
        await linkList(vc)
        _ = e.resignFirstResponder()

        // 点 [[样书#page=12]]：打开那本书、停在第 12 页，返回还是这篇笔记
        func tapLink(_ target: String) -> Bool {
            let b = e.bounds
            for y in stride(from: 4, to: b.height, by: 6) {
                for x in stride(from: 4, to: b.width, by: 8) {
                    let p = CGPoint(x: x, y: y)
                    if let l = e.engine.link(at: p), l.target.hasPrefix(target) { return e.onLinkClick?(l) ?? false }
                }
            }
            return false
        }
        check(tapLink("样书"), "找得到书页链接")
        check(await wait(8) { split.reader?.session.currentPageIndex == 11 && split.reader?.reader?.didSetup == true }, "点书页链接：打开书、停在第 12 页", "第 \(split.reader?.session.currentPageIndex ?? -1) 页（0 起）")
        check(split.reader?.isShowing(documentId: doc) == true && split.detailStack.first === vc, "底下还是那篇笔记")
        await pause(0.4)
        split.reader?.navigationController?.popViewController(animated: false)
        check(await wait { split.reader == nil && split.detailTop === vc }, "返回：回到笔记，书合上了")
        check(tapLink("导数"), "找得到笔记链接")
        check(await wait { (split.detailTop as? MarkdownNoteViewController)?.ref.relPath == "导数.md" }, "点笔记链接：打开那一篇")
        await pause(0.5)

        // 改名：开着的跟过去，别的笔记里的链接联动改
        let old = NoteRef(sourceID: NoteRoot.workspaceID, relPath: "导数.md")
        MarkdownDocView.rename(old, to: "微分", in: ws, from: split)
        check((split.detailTop as? MarkdownNoteViewController)?.ref.relPath == "微分.md", "改名：开着的跟到新名字")
        check(await wait { disk().contains("[[微分]]") && disk().contains("![[微分]]") && !disk().contains("[[导数]]") }, "改名：别的笔记里的链接跟着改")
        check(await wait { e.text.contains("[[微分]]") && !vc.hasUnsaved }, "开着的那篇也换成新链接")
        // 删除：进 .trash；开着的不会又存回来
        let new = NoteRef(sourceID: NoteRoot.workspaceID, relPath: "微分.md")
        (split.detailTop as? MarkdownNoteViewController)?.editor.insertText("x")
        try ws.deleteNote(new)
        (split.detailTop as? MarkdownNoteViewController)?.flush()
        check(!fm.fileExists(atPath: root.appendingPathComponent("微分.md").path) && fm.fileExists(atPath: root.appendingPathComponent(".trash/微分.md").path) && ws.allNotes.count == 1,
              "删除：进了 .trash，开着的界面不会把它存回来")
    }

    /// 点图钉 → 弹出来就能写 → 收起就存。
    func annotation(_ vc: ReaderViewController) async {
        let s = vc.session
        guard let n = s.textNotes.first else { check(false, "有一条批注"); return }
        let md = "**定义**：当 $x \\to 0$ 时…\n\n- 第一条\n- 第二条，见 [[样书#page=3]]"
        s.inkEdit("Note", kind: .note) { s.textNotes[0].text = md }
        vc.showNote(n.id)
        func panel() -> NoteEditorViewController? { (vc.presentedViewController as? UINavigationController)?.topViewController as? NoteEditorViewController }
        check(await wait { panel()?.viewIfLoaded?.window != nil }, "点图钉：弹出批注")
        await pause(0.4)
        shot("9b-批注")
        guard let p = panel(), let e = p.editor else { return }
        check(e.text == md && e.engine.isEditable && !e.isFirstResponder, "弹出来就能改，没点文字前不弹键盘")
        s.inkEdit("Note", kind: .note) { s.textNotes[0].text = md + "\n\n别处改的" }
        check(await wait { e.text.hasSuffix("别处改的") }, "批注在别处改了，面板跟着换")
        // 接着写，收起就存；一次打开算一步撤销
        check(!e.engine.revealMarkers, "没在写的时候不露出记号")
        _ = e.becomeFirstResponder()
        e.select(NSRange(location: (e.text as NSString).length, length: 0))
        check(await wait { e.engine.revealMarkers }, "点进去写：光标处露出记号")
        e.insertText("\n\n编辑过的")
        await pause(0.4)
        shot("9d-批注编辑")
        let edited = md + "\n\n别处改的\n\n编辑过的"
        vc.dismiss(animated: false)
        check(await wait { s.textNotes[0].text == edited && vc.presentedViewController == nil }, "收起：写的字存下了", s.textNotes[0].text)
        vc.reader?.undoStep(redo: false)
        check(s.textNotes[0].text == md + "\n\n别处改的", "撤销：退回打开前的样子", s.textNotes[0].text)
        vc.reader?.undoStep(redo: true)
        // 没改过就收起：不多记一步
        let stamp = s.textNotes[0].updatedAt
        vc.showNote(n.id)
        _ = await wait { panel()?.viewIfLoaded?.window != nil }
        await pause(0.4)
        // 点批注里的书页链接：面板收起、跳到第 3 页
        guard let e2 = panel()?.editor else { return }
        let b = e2.bounds
        var hit = false
        search: for y in stride(from: 2, to: b.height, by: 5) {
            for x in stride(from: 2, to: b.width, by: 8) {
                if let l = e2.engine.link(at: CGPoint(x: x, y: y)) {
                    hit = e2.onLinkClick?(l) ?? false
                    break search
                }
            }
        }
        check(hit, "找得到批注里的链接")
        check(await wait { vc.presentedViewController == nil && s.currentPageIndex == 2 }, "点批注里的书页链接：面板收起、跳到第 3 页", "第 \(s.currentPageIndex) 页（0 起）")
        check(s.textNotes[0].updatedAt == stamp, "只看没改：不算改过")
        s.jump(page: 9, frac: 0, kind: .list)
        _ = await wait { s.currentPageIndex == 9 && vc.reader?.follower.isActive == false }
        await pause(0.3)
    }
}
#endif
