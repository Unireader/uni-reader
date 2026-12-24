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
        guard let vc = split.detailTop as? MarkdownNoteViewController else { throw Stop(description: "笔记没打开") }
        check(await wait { vc.isViewLoaded && vc.body.bounds.height > 300 }, "笔记排好版", "高 \(vc.viewIfLoaded.map { _ in vc.body.bounds.height } ?? 0)")
        check(vc.body.markdown == Self.noteText, "显示的就是文件里的原文")
        await pause(0.5)
        shot("9a-笔记")

        // 外面改了文件（同步拉来的也走这里）
        let more = Self.noteText + "\n\n末尾加一段。"
        try more.write(to: root.appendingPathComponent("数学/极限.md"), atomically: true, encoding: .utf8)
        ws.emit(.notesChangedOnDisk(paths: []))
        check(await wait { vc.body.markdown == more }, "文件变了，开着的跟着换")

        // 点 [[样书#page=12]]：打开那本书、停在第 12 页，返回还是这篇笔记
        func tapLink(_ target: String) -> Bool {
            let b = vc.body.bounds
            for y in stride(from: 4, to: b.height, by: 6) {
                for x in stride(from: 4, to: b.width, by: 8) {
                    let p = CGPoint(x: x, y: y)
                    if vc.body.engine.link(at: p)?.target.hasPrefix(target) == true { return vc.body.tap(at: p) }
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
    }

    /// 点图钉 → 排好版的批注 → 编辑 → 存。
    func annotation(_ vc: ReaderViewController) async {
        let s = vc.session
        guard let n = s.textNotes.first else { check(false, "有一条批注"); return }
        let md = "**定义**：当 $x \\to 0$ 时…\n\n- 第一条\n- 第二条，见 [[样书#page=3]]"
        s.inkEdit("Note", kind: .note) { s.textNotes[0].text = md }
        vc.showNote(n.id)
        func top() -> UIViewController? { (vc.presentedViewController as? UINavigationController)?.topViewController }
        check(await wait { (top() as? NoteViewController)?.viewIfLoaded?.window != nil }, "点图钉：弹出批注")
        await pause(0.4)
        shot("9b-批注")
        guard let note = top() as? NoteViewController else { return }
        check(note.body.markdown == md && note.body.bounds.height > 40, "批注正文排好版", "高 \(note.body.bounds.height)")
        s.inkEdit("Note", kind: .note) { s.textNotes[0].text = md + "\n\n别处改的" }
        check(await wait { note.body.markdown.hasSuffix("别处改的") }, "批注在别处改了，面板跟着换")
        // 点批注里的书页链接：面板收起、跳到第 3 页
        let b = note.body.bounds
        var hit = false
        search: for y in stride(from: 2, to: b.height, by: 5) {
            for x in stride(from: 2, to: b.width, by: 8) where note.body.engine.link(at: CGPoint(x: x, y: y)) != nil {
                hit = note.body.tap(at: CGPoint(x: x, y: y))
                break search
            }
        }
        check(hit, "找得到批注里的链接")
        check(await wait { vc.presentedViewController == nil && s.currentPageIndex == 2 }, "点批注里的书页链接：面板收起、跳到第 3 页", "第 \(s.currentPageIndex) 页（0 起）")
        s.jump(page: 9, frac: 0, kind: .list)
        _ = await wait { s.currentPageIndex == 9 && vc.reader?.follower.isActive == false }
        await pause(0.3)
    }
}
#endif
