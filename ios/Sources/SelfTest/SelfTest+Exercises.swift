#if DEBUG
import MarkdownEngineNative
import UIKit
import UniCore
import UniStore

/// 习题：书库里列出来、选择 / 多选 / 填空 / 主观题、草稿、自己判、错题本、笔记、高亮、草稿纸、原题图、筛选、从链接打开、删除。
extension SelfTest {
    func exercises(_ split: WorkspaceSplitController) async throws {
        let ws = split.workspace, doc = ws.documents.first!.id
        let ids = try importSamples(ws, doc: doc)
        check(ws.exerciseSummary.total == 6 && ws.exerciseGroups().contains { $0.scope == .document(doc) }, "导入六道题，书库里有这本书的一组")
        split.open(exercises: .document(doc), push: false)
        guard await wait(5, { (split.detailTop as? ExerciseViewController)?.view.window != nil }), let vc = split.detailTop as? ExerciseViewController else {
            throw Stop(description: "习题没打开")
        }
        let deck = vc.deck
        func now() -> Exercise { deck.current! }
        func row() -> Exercise { ws.exercise(id: now().id)! }
        check(deck.items.map(\.id) == ids && now().id == ids[0], "停在第一道没做过的", "第 \(deck.index) 道；题组 \(deck.items.map { $0.number + "/" + $0.id.prefix(4) })，导入 \(ids.map { $0.prefix(4) })")

        // 单选：点了就交；答错进错题本，解析、笔记这时才露出来
        check(vc.explanation.isHidden && vc.noteButton.isHidden && vc.options.count == 4, "没做之前看不到解析和笔记")
        check(await wait { vc.originalView.image != nil && !vc.originalView.isHidden }, "原题图出来了")
        vc.toggle("B")
        check(deck.answer(for: now())?.correct == false && row().wrong, "单选点错：判错、进错题本")
        check(await wait { !vc.explanation.isHidden && !vc.noteButton.isHidden && !vc.mistakeButton.isHidden && !vc.retryButton.isHidden }, "判完露出解析、笔记、移出错题本")
        vc.toggle("A")
        check(deck.answer(for: now())?.chosen == ["B"], "交过了再点选项不动")
        try deck.setNote(id: now().id, "记一下：$\\lim$ 先约分")
        check(await wait { !vc.note.isHidden && vc.note.body.markdown.contains("先约分") }, "题目笔记显示出来")
        // 高亮：判完能划、能去掉
        let at = (vc.stemView.markdown as NSString).range(of: "重要极限")
        vc.markActions(now(), field: ExerciseMark.stem, range: at, in: vc.stemView).first?.performWithSender(nil, target: nil)
        check(await wait { row().marks == [ExerciseMark.make(field: ExerciseMark.stem, range: at, in: vc.stemView.markdown)] }, "题干上划高亮", "\(row().marks)")
        await pause(0.6)
        let column = vc.metaLabel.superview!
        let outside = column.subviews.filter { !$0.isHidden && ($0.convert($0.bounds, to: vc.view).minX < 0 || $0.convert($0.bounds, to: vc.view).maxX > vc.view.bounds.width + 0.5) }
        check(outside.isEmpty && column.bounds.width > 200, "整列都在屏幕里", "\(outside.map { "\(type(of: $0)) \($0.convert($0.bounds, to: vc.view))" })")
        shot("12a-选择题")
        besideLibrary(column, "习题")
        vc.retry()
        check(deck.answer(for: now()) == nil && vc.explanation.isHidden && vc.options.count == 4, "再做一次：解析又藏起来")
        vc.toggle("A")
        check(deck.answer(for: now())?.correct == true && row().wrong, "这回做对；错题本要自己移出")
        vc.removeMistake(); vc.toggleStar()
        check(await wait { !row().wrong && row().starred }, "移出错题本、收藏")

        // 多选：勾完再交
        vc.go(1)
        vc.toggle("A"); vc.toggle("B"); vc.toggle("B"); vc.toggle("C")
        check(vc.picked == ["A", "C"] && deck.answer(for: now()) == nil && !vc.submitButton.isHidden, "多选：勾着还没交")
        vc.submit()
        check(deck.answer(for: now())?.correct == true, "多选交了判对")

        // 填空：草稿翻走再回来还在；程序判得对的直接判
        vc.go(2)
        vc.blanks[0].text = "e"; vc.blanksEdited()
        vc.go(3); vc.go(2)
        check(vc.blanks.first?.text == "e", "填空没交就翻走，回来还在", vc.blanks.first?.text ?? "nil")
        vc.submit()
        check(deck.answer(for: now())?.correct == true && vc.reference.body.markdown.contains("e"), "填空判对，显示参考答案")

        await essay(vc)
        await cloze(vc)
        await exerciseScratch(vc, split: split)
        await links(split, vc: vc, doc: doc, ids: ids)
    }

    func importSamples(_ ws: WorkspaceManager, doc: String) throws -> [String] {
        func option(_ k: String, _ t: String) -> ExerciseOption { ExerciseOption(key: k, text: t) }
        var cloze = ExercisePayload(stem: "", options: [option("A", "however"), option("B", "because")], answer: ["B"])
        cloze.passage = try JSONDecoder().decode(ExercisePassage.self, from: Data(#"{"id":"p1","type":"cloze","title":"Text 1","text":"He stayed {{1}} it rained. She left {{2}} noon."}"#.utf8))
        cloze.blank = "1"
        var second = cloze
        second.options = [option("A", "at"), option("B", "on")]; second.answer = ["A"]; second.blank = "2"
        let drafts = [
            ExerciseDraft(page: 2, seq: 0, kind: .single, number: "1", section: "", payload: ExercisePayload(
                stem: "两个重要极限之一：$\\lim\\limits_{x\\to 0}\\dfrac{\\sin x}{x}=$", options: [option("A", "$1$"), option("B", "$0$"), option("C", "$\\infty$"), option("D", "不存在")],
                answer: ["A"], answerSource: "agent", explanation: "这是**第一个重要极限**，由夹逼准则得到。", region: [0.1, 0.1, 0.8, 0.2], figure: true), chapter: ["第一章"]),
            ExerciseDraft(page: 2, seq: 1, kind: .multiple, number: "2", section: "", payload: ExercisePayload(
                stem: "下列哪些是奇函数？", options: [option("A", "$\\sin x$"), option("B", "$\\cos x$"), option("C", "$x^3$")], answer: ["A", "C"]), chapter: ["第一章"]),
            ExerciseDraft(page: 3, seq: 2, kind: .fill, number: "3", section: "", payload: ExercisePayload(
                stem: "$\\lim\\limits_{x\\to 0}(1+x)^{1/x}=$ ____", options: [], answer: ["e"], blanks: 1), chapter: ["第二章"]),
            ExerciseDraft(page: 3, seq: 3, kind: .subjective, number: "4", section: "", payload: ExercisePayload(
                stem: "证明：可导必连续。", options: [], answer: ["由导数定义，$\\Delta y=f'(x)\\Delta x+o(\\Delta x)\\to 0$。"]), chapter: ["第二章"]),
            ExerciseDraft(page: 4, seq: 4, kind: .single, number: "5", section: "", payload: cloze),
            ExerciseDraft(page: 4, seq: 5, kind: .single, number: "6", section: "", payload: second),
        ]
        return try ws.importExercises(documentId: doc, drafts, source: "selftest").map(\.id)
    }

    /// 主观题：在升起的编辑区里写，收起留草稿，交了自己判。
    private func essay(_ vc: ExerciseViewController) async {
        let deck = vc.deck
        vc.go(3)
        vc.writeAnswer()
        check(await wait { vc.sheetFor?.sheet.editor?.isFirstResponder == true }, "主观题：编辑区升起来")
        guard let a = vc.sheetFor?.sheet else { return }
        a.editor.insertText("先写一半 $f'(x)$")
        await pause(0.5)
        shot("12b-写作答")
        a.dismiss(animated: false)
        check(await wait { vc.presentedViewController == nil && deck.drafts[vc.deck.current!.id]?.text == "先写一半 $f'(x)$" && !vc.draftView.isHidden }, "收起：草稿留着、题下面看得到")
        vc.writeAnswer()
        check(await wait { vc.sheetFor?.sheet !== a && vc.sheetFor?.sheet.editor?.isFirstResponder == true && vc.sheetFor?.sheet.editor?.text == "先写一半 $f'(x)$" }, "再打开接着写")
        guard let b = vc.sheetFor?.sheet else { return }
        b.editor.insertText("，证毕。")
        b.finish()
        let e = deck.current!
        check(await wait { vc.presentedViewController == nil }, "交了：编辑区收起")
        check(deck.answer(for: e)?.correct == nil && deck.answer(for: e)?.response.text.hasSuffix("证毕。") == true && deck.drafts[e.id] == nil && vc.rightButton.superview?.isHidden == false, "主观题交了：等自己判，草稿清掉")
        vc.judge(true)
        check(deck.answer(for: e)?.correct == true && !vc.flipButton.isHidden && !vc.mine.isHidden, "自己判对，能改判")
        await pause(0.4)
        shot("12c-主观题")
    }

    /// 完形填空：文章里点空号跳题、做过的空填上选的词。
    private func cloze(_ vc: ExerciseViewController) async {
        vc.go(4)
        check(!vc.passageView.isHidden && vc.stemView.isHidden, "完形填空：显示文章")
        vc.toggle("B")
        check(vc.passageView.markdown.contains("because"), "做过的空填上选的词")
        vc.goBlank("2")
        check(vc.deck.index == 5, "点空号跳到那一空的题")
        // 并排：窄屏叠着，宽了左右各一栏（把界面当场摆成那么宽来看）
        let frame = vc.view.frame
        for (w, side) in [(CGFloat(1000), true), (CGFloat(500), false)] {
            vc.view.frame.size.width = w + vc.view.safeAreaInsets.left + vc.view.safeAreaInsets.right
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
            check(vc.sideBySide == side, side ? "够宽：文章和题目左右并排" : "窄了：文章叠在题目上面", "宽 \(vc.view.safeAreaLayoutGuide.layoutFrame.width)")
            let a = vc.passageView.convert(vc.passageView.bounds, to: vc.view), b = vc.optionStack.convert(vc.optionStack.bounds, to: vc.view)
            check(side ? a.maxX <= b.minX && a.width > 300 : a.maxY <= b.minY && a.width > 300, side ? "两栏不重叠" : "上下不重叠", "文章 \(a)，选项 \(b)")
            check(!vc.passageView.isHidden && vc.passageView.window != nil, "文章看得见")
            if side { shot("12g-文章并排") }
        }
        vc.view.frame = frame
        vc.view.layoutIfNeeded()
    }

    /// 题目草稿纸：写了落库、不进画板列表，再开还在。
    private func exerciseScratch(_ vc: ExerciseViewController, split: WorkspaceSplitController) async {
        let ws = split.workspace, id = vc.deck.current!.id, boards = ws.boards.count
        vc.openScratch()
        func pad() -> ExerciseScratchViewController? { split.detailTop as? ExerciseScratchViewController }
        guard await wait(5, { pad()?.canvas.didPlace == true && pad()?.view.window != nil }), let p = pad() else { check(false, "打开题目草稿纸"); return }
        await pause(0.4)
        let c = p.canvas, y = c.bounds.height * 0.6
        c.tool = .write
        _ = c.beginStroke([(CGPoint(x: 60, y: y), 0.5, false)])
        for k in 1...30 { c.moveStroke([(CGPoint(x: 60 + CGFloat(k) * 6, y: y + sin(CGFloat(k) / 3) * 10), 0.5, false)]) }
        c.endStroke(cancelled: false)
        await pause(0.4)
        shot("12d-题目草稿纸")
        c.tool = .read
        check(ws.board(id: UUID(uuidString: id)!) != nil && ws.boards.count == boards, "草稿纸落库，不混进画板列表")
        vc.navigationController?.popViewController(animated: false)
        check(await wait { ExerciseScratchHost.open(in: ws).isEmpty && split.detailTop === vc }, "返回：草稿纸放手，回到这道题")
        vc.openScratch()
        check(await wait { pad()?.canvas.strokes.count == 1 }, "再打开：笔迹还在", "\(pad()?.canvas.strokes.count ?? -1)")
        await pause(0.4)
        vc.navigationController?.popViewController(animated: false)
        _ = await wait { split.detailTop === vc }
    }

    private func links(_ split: WorkspaceSplitController, vc: ExerciseViewController, doc: String, ids: [String]) async {
        let ws = split.workspace, deck = vc.deck
        await pause(0.4)
        // 打开所在页，返回还回到题目
        split.open(documentId: doc, page: 2, fromLink: true)
        check(await wait(8) { split.reader?.reader != nil } && split.detailStack.first === vc, "打开所在页：题目留在底下")
        await pause(0.5)
        split.reader?.navigationController?.popViewController(animated: false)
        check(await wait { split.detailTop === vc && ws.readers.tabs.isEmpty }, "返回：回到题目，书合上了")
        await pause(0.4)
        // 筛选
        deck.setFilter(.unanswered)
        check(deck.items.map(\.id) == [ids[5]], "只看没做过：剩一道", "\(deck.items.count)")
        vc.toggle("B")
        check(ws.exercise(id: ids[5])?.wrong == true, "又错一道")
        deck.setFilter(.lastWrong)
        check(deck.items.map(\.id) == [ids[5]] && deck.answer(for: deck.items[0]) == nil, "重做上次做错的：只有这一道、等着重做")
        deck.setFilter(.all)
        check(deck.items.count == 6, "去掉筛选：六道都在")
        vc.showList()
        await pause(0.8)
        let table = (vc.presentedViewController as? UINavigationController)?.topViewController?.view as? UITableView
        func texts(_ v: UIView) -> [MarkdownStaticView] { v.subviews.flatMap { ($0 as? MarkdownStaticView).map { [$0] } ?? texts($0) } }
        let stems = (table?.visibleCells ?? []).flatMap(texts).filter { !$0.isHidden }
        check(stems.count >= 2 && stems.allSatisfy { $0.bounds.height > 15 && $0.bounds.height + 1 >= $0.height(forWidth: $0.bounds.width) }, "题目列表：题干都完整露出来", "\(stems.map(\.bounds.size))")
        shot("12e-题目列表")
        vc.presentedViewController?.dismiss(animated: false)
        await pause(0.3)
        // 从链接打开：到它所在的那一组、停在那一道
        split.open(LinkTarget.exercise(id: ids[2]))
        check(await wait { (split.detailTop as? ExerciseViewController)?.deck.current?.id == ids[2] }, "从链接打开：停在那一道")
        await pause(0.4)
        // 删除
        try? ws.trashExercises(ids: [ids[1]])
        check(await wait { ws.exerciseSummary.total == 5 && deck.items.count == 5 }, "删掉一道：开着的这一组也少了")
        split.show(.primary)
        await pause(0.8)
        shot("12f-书库")
    }
}
#endif
