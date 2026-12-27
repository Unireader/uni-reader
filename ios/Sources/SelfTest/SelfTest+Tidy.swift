#if DEBUG
import UIKit
import UniCore

/// 整理：笔记换目录、目录改名、几道题一起改。
extension SelfTest {
    func tidy(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace, fm = FileManager.default
        guard let root = ws.folder?.appendingPathComponent("Notes") else { return }
        func ref(_ p: String) -> NoteRef { NoteRef(sourceID: NoteRoot.workspaceID, relPath: p) }
        func text(_ p: String) -> String { (try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8)) ?? "" }
        try fm.createDirectory(at: root.appendingPathComponent("attachments"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("attachments/a.png"))
        try "# 甲".write(to: root.appendingPathComponent("甲.md"), atomically: true, encoding: .utf8)
        _ = try ws.createNoteFolder(named: "资料")

        // 挪一篇：开着、有没存的字
        split.open(note: ref("甲.md"), push: false)
        _ = await wait { (split.detailTop as? MarkdownNoteViewController)?.isViewLoaded == true }
        guard let vc = split.detailTop as? MarkdownNoteViewController else { throw Stop(description: "笔记没打开") }
        vc.editor.select(NSRange(location: (vc.editor.text as NSString).length, length: 0))
        vc.editor.insertText("\n\n没存的字")
        let picker = NoteFolderPicker(workspace: ws, source: NoteRoot.workspaceID, current: "") { _ in }
        picker.loadViewIfNeeded()
        check(picker.paths.contains("") && picker.paths.contains("资料") && !picker.paths.contains("attachments"), "选目录：空目录也列，只放图片的不列", picker.paths.joined(separator: "、"))
        MarkdownDocView.move(ref("甲.md"), to: "资料", in: ws, from: split)
        check(!fm.fileExists(atPath: root.appendingPathComponent("甲.md").path) && text("资料/甲.md").contains("没存的字"), "挪进目录，没存的字也在", text("资料/甲.md"))
        check(vc.ref.relPath == "资料/甲.md" && split.detailTop === vc, "开着的跟过去", vc.ref.relPath)

        // 目录改名：里面的跟着，按路径写的链接跟着改
        try "见 [[资料/甲]] 和 [[甲]]".write(to: root.appendingPathComponent("乙.md"), atomically: true, encoding: .utf8)
        ws.refreshNotes()
        MarkdownDocView.moveFolder("资料", source: NoteRoot.workspaceID, name: "归档", in: ws, from: split)
        check(fm.fileExists(atPath: root.appendingPathComponent("归档/甲.md").path) && vc.ref.relPath == "归档/甲.md", "目录改名：里面的笔记跟着", vc.ref.relPath)
        await pause(0.4)
        check(ws.wiki.note(for: "资料/甲") == ref("归档/甲.md") && ws.wiki.note(for: "甲") == ref("归档/甲.md") && text("乙.md") == "见 [[资料/甲]] 和 [[甲]]",
              "还指得到的链接不动正文", text("乙.md"))
        // 改名后指不到了的才改
        MarkdownDocView.rename(ref("归档/甲.md"), to: "丙", in: ws, from: split)
        check(await wait { text("乙.md") == "见 [[归档/丙]] 和 [[丙]]" }, "指不到了的跟着改：写路径的换路径，写名字的换名字", text("乙.md"))
        let inner = NoteFolderPicker(workspace: ws, source: NoteRoot.workspaceID, current: "", moving: "归档") { _ in }
        inner.loadViewIfNeeded()
        check(!inner.paths.contains("归档"), "挪目录时不能选它自己")

        try await batch(split, doc: doc)
    }

    /// 框原题区域：拖角、挪动、接一页、存下来。
    private func region(_ vc: ExerciseViewController) async throws {
        guard let e = vc.deck.items.first(where: { $0.page != nil && $0.documentId != nil }) else { throw Stop(description: "没有带页码的题") }
        vc.go(vc.deck.items.firstIndex { $0.id == e.id } ?? 0)
        vc.setRegion(e)
        func picker() -> ExerciseRegionViewController? { (vc.presentedViewController as? UINavigationController)?.topViewController as? ExerciseRegionViewController }
        check(await wait { (picker()?.canvases.first?.bounds.width ?? 0) > 0 && picker()?.viewIfLoaded?.window != nil }, "打开框选原题")
        guard let p = picker() else { return }
        let c = p.canvases[0], w = c.bounds.width, h = c.bounds.height
        c.region = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.2)
        check(!c.grab(at: CGPoint(x: w * 0.9, y: h * 0.8)), "按在框外：留给滚动")
        check(c.grab(at: CGPoint(x: w * 0.6, y: h * 0.4)), "按在右下角")
        c.drag(by: CGPoint(x: w * 0.2, y: h * 0.1))
        _ = c.grab(at: CGPoint(x: w * 0.5, y: h * 0.35))
        c.drag(by: CGPoint(x: -w * 0.1, y: 0))
        c.onChange()
        let r = p.draft.result.region
        check(zip(r, [0.1, 0.2, 0.6, 0.3]).allSatisfy { abs($0 - $1) < 0.001 }, "拖角改大小、拖中间挪动", "\(r)")
        await pause(0.5)
        shot("28-框选原题")
        p.setPages(2)
        check(await wait { p.canvases[1].image != nil }, "接上的一页出图")
        await pause(0.5)
        shot("28b-框选两页")
        p.toggleSkip(0)
        p.toggleSkip(1)
        check(p.navigationItem.rightBarButtonItem?.isEnabled == false, "两页都不显示：不能存")
        p.toggleSkip(0)
        p.save()
        check(await wait { vc.workspace.exercise(id: e.id)?.payload.nextRegions?.count == 1 }, "存下来")
        let saved = vc.workspace.exercise(id: e.id)?.payload
        check(saved?.region == [0.1, 0.2, 0.6, 0.3] && saved?.skipPages == [1], "框与不显示的页", "\(saved?.region ?? []) \(saved?.skipPages ?? [])")
        check(await wait { vc.presentedViewController == nil && vc.originalView.image != nil && !vc.originalView.isHidden }, "关掉后原题图跟着显示")
        await pause(0.4)
        shot("28c-框好的原题")
    }

    private func batch(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace
        split.open(exercises: .document(doc), push: false)
        _ = await wait { (split.detailTop as? ExerciseViewController)?.view.window != nil }
        guard let vc = split.detailTop as? ExerciseViewController else { throw Stop(description: "习题没打开") }
        try await region(vc)
        vc.showList()
        func list() -> ExerciseListViewController? { (vc.presentedViewController as? UINavigationController)?.topViewController as? ExerciseListViewController }
        check(await wait { list()?.viewIfLoaded?.window != nil }, "打开题目列表")
        guard let l = list() else { return }
        let ids = Array(vc.deck.items.map(\.id).prefix(3))
        l.setEditing(true, animated: false)
        l.setChosen(Set(ids))
        await pause(0.6)
        shot("27-选几道题")
        check(l.chosen.count == 3 && l.title == String(format: L("%d questions selected"), 3), "选了三道", l.title ?? "")
        func act(_ title: String) -> Bool {
            func find(_ m: [UIMenuElement]) -> UIAction? {
                for x in m {
                    if let a = x as? UIAction, a.title == title { return a }
                    if let s = x as? UIMenu, let a = find(s.children) { return a }
                }
                return nil
            }
            guard let a = find(l.batchMenu()) else { return false }
            a.performWithSender(nil, target: nil)
            return true
        }
        func all(_ f: (Exercise) -> Bool) -> Bool { ids.allSatisfy { ws.exercise(id: $0).map(f) == true } }
        check(act(L("Star")) && all(\.starred), "一起收藏")
        check(await wait { l.chosen.count == 3 && act(L("Unstar")) }, "改完选着的还在，菜单换成取消收藏")
        check(all { !$0.starred }, "一起取消收藏")
        try vc.deck.setTags(ids: ids, ["真题"], mode: .add)
        check(await wait { act("真题") } && all { $0.tags.isEmpty }, "按标签一起去掉")
        ExerciseBatch(items: ids.compactMap { ws.exercise(id: $0) }, deck: vc.deck, workspace: ws, host: l).setChapter(.path(["第九章"]), toc: [])
        check(all { $0.chapter == ["第九章"] }, "一起设章节")
        check(!act(L("Move to Group")) && !l.batchMenu().isEmpty, "关联着书的题没有「移到分组」")
        try ws.detachExercises(ids: ids)
        try ws.setExerciseGroup(ids: ids, "杂题")
        check(all { $0.documentId == nil && $0.group == "杂题" }, "解除关联后能进分组")
        check(await wait { l.chosen.isEmpty || vc.deck.items.contains { ids.contains($0.id) } }, "不在这一组的不再算选着")
        l.setEditing(false, animated: false)
        vc.dismiss(animated: false)
        await pause(0.3)
    }
}
#endif
