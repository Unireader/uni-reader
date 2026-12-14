#if DEBUG
import AppKit
import UniCore
import UniStore

/// 练习页的几条接线（`EXERCISE-PLAN.md` §9.2 第 7、8 条，第 55、119 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 在别处点题目链接 → 练习页停在那道；先导题、后让 Agent 补答案 → 练习页当场换成新答案；Agent 收藏 → 星标亮；
/// 「到 PDF 原页」→ 有一个标签显示那本书、停在那一页。
@MainActor
enum ExercisePracticeCases {
    static func practiceWiring(_ x: SelfTestContext) async throws {
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            let r = try await x.app.mcp.catalog.call(name: name, arguments: a.merging(["workspace": ws.folder?.path ?? ""]) { l, _ in l }, context: ctx)
            return (r["structuredContent"] as? MCPObject) ?? [:]
        }
        let imp = try await call("import_exercises", ["document_id": x.docId, "chapters": "none", "exercises": [[
            "page": 30, "number": "练习\(tag)", "type": "single", "stem": "自测练习页接线",
            "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]], "region": [0.1, 0.4, 0.8, 0.2],
        ] as MCPObject]])
        guard let id = (imp["results"] as? [MCPObject])?.first?["id"] as? String else { throw SelfTestFailure("导题没成：\(imp)") }
        defer { try? ws.trashExercises(ids: [id]) }
        let listed = try await call("list_exercises", ["exercise_ids": [id]])
        guard let linkStr = ((listed["exercises"] as? [MCPObject])?.first?["exercise_link"] as? String), let link = URL(string: linkStr) else {
            throw SelfTestFailure("列不出题目链接")
        }

        // 119：点题目链接 → 练习页停在那道
        let before = Set(x.ws.readers.all.map(ObjectIdentifier.init))
        AppDelegate.deliverDeepLink(link)
        func practiceShowing() -> (ReaderWindowController, ExercisePracticeView, ExerciseTabView)? {
            for c in ws.readers.all { if let t = c.selfTestPage as? ExerciseTabView, t.selfTestPractice.deck.current?.id == id { return (c, t.selfTestPractice, t) } }
            return nil
        }
        _ = await x.wait(4) { practiceShowing() != nil }
        defer {
            for c in ws.readers.all where !before.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            if x.c.tabs.tab.docID != x.docId { x.c.tabs.tab.select(x.docId) }
            x.c.tabs.focusWindow()
        }
        guard let (_, practice, _) = practiceShowing() else { x.check(false, "点题目链接：练习页停在那道"); return }
        x.check(true, "点题目链接：练习页停在那道")
        let deck = practice.deck

        // 9.2-8：Agent 补答案 → 练习页当场换
        x.check(deck.current?.payload.answer.isEmpty == true, "前提：导进来时没有答案")
        _ = try await call("update_exercises", ["updates": [["id": id, "answer": "B", "answer_source": "agent"] as MCPObject]])
        _ = await x.wait(3) { deck.current?.payload.answer == ["B"] }
        x.check(deck.current?.id == id && deck.current?.payload.answer == ["B"], "Agent 补答案：练习页当场换成新答案、还停在这道")

        // 55：Agent 收藏 → 星标亮
        _ = try await call("update_exercises", ["updates": [["id": id, "starred": true] as MCPObject]])
        _ = await x.wait(3) { practice.starButton.title == L("Starred") }
        x.check(deck.current?.starred == true && practice.starButton.title == L("Starred"), "Agent 收藏：练习页星标亮（按钮成了「已收藏」）")

        // 2026-12-12：题目链接是短写法；打开时藏不藏以前的作答（redo=1 重新做；没写 = 错题才藏）
        let exParam = URLComponents(string: linkStr)?.queryItems?.first { $0.name == "ex" }?.value
        x.check(linkStr.contains("wsid=") && !linkStr.contains("ws=") && exParam?.count == 8 && linkStr.count < 90,
                "题目链接是短写法（工作区 UUID + 题 id 前 8 位，\(linkStr.count) 字）")
        func shownAnswer(_ eid: String) -> Bool { deck.items.first { $0.id == eid }.map { deck.answer(for: $0) != nil } ?? false }
        _ = try ws.recordExerciseAttempt(id: id, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: true, elapsedMs: 5)
        AppDelegate.deliverDeepLink(link)
        _ = await x.wait(3) { shownAnswer(id) }
        x.check(shownAnswer(id), "做对过的题、链接没写 redo：显示上次作答")
        AppDelegate.deliverDeepLink(URL(string: linkStr + "&redo=1")!)
        _ = await x.wait(3) { !shownAnswer(id) }
        x.check(!shownAnswer(id) && deck.current?.id == id, "redo=1：停在这道、不显示做过的答案")
        let imp2 = try await call("import_exercises", ["document_id": x.docId, "chapters": "none", "exercises": [[
            "page": 30, "number": "错题\(tag)", "type": "single", "stem": "自测错题链接", "answer": "A", "answer_source": "book",
            "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]],
        ] as MCPObject]])
        if let id2 = (imp2["results"] as? [MCPObject])?.first?["id"] as? String {
            defer { try? ws.trashExercises(ids: [id2]) }
            _ = try ws.recordExerciseAttempt(id: id2, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 5)
            AppDelegate.deliverDeepLink(ws.exerciseLink(id2).url)
            _ = await x.wait(3) { deck.current?.id == id2 }
            x.check(deck.current?.id == id2 && !shownAnswer(id2), "错题、链接没写 redo：默认不显示做过的答案")
        } else {
            x.check(false, "导第二道题没成：\(imp2)")
        }

        // 9.2-7：到 PDF 原页
        practice.sourceButton.performClick(nil)
        _ = await x.wait(4) { ws.readers.all.contains { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == 29 } }
        let shown = ws.readers.all.first { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == 29 }
        x.check(shown != nil, "到 PDF 原页：有一个标签显示那本书、停在第 30 页")
    }

    /// 102：列表右键「设置原题区域…」→ 弹出框选表（真页图）；框好保存 → 题目的原题框换成新的。
    static func listSetRegion(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4)), group = "自测框选\(tag)"
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
            "workspace": ws.folder?.path ?? "", "document_id": x.docId, "chapters": "none",
            "exercises": [["page": 12, "number": group, "type": "subjective", "stem": "框选", "region": [0.1, 0.1, 0.5, 0.2]] as MCPObject],
        ], context: ctx)
        guard let id = (((r["structuredContent"] as? MCPObject)?["results"] as? [MCPObject])?.first?["id"] as? String) else { throw SelfTestFailure("导题没成") }
        defer { try? ws.trashExercises(ids: [id]) }
        guard let e = ws.exercise(id: id) else { throw SelfTestFailure("库里没这道题") }
        let (c, tab, _) = try delegate.showExercises(.all, at: id, mode: .list, in: ws, activate: false)
        defer {
            if let w = c.window, let s = w.attachedSheet { w.endSheet(s, returnCode: .cancel) }
            if c !== x.c { x.dismiss(c) } else { tab.select(x.docId) }
            x.c.tabs.focusWindow()
        }
        var page: ExerciseTabView?
        _ = await x.wait(3) { page = c.selfTestPage as? ExerciseTabView; return page != nil }
        guard let page, let win = c.window else { throw SelfTestFailure("习题列表没出来") }
        let list = page.selfTestList, deck = page.selfTestPractice.deck
        guard let row = deck.items.firstIndex(where: { $0.id == e.id }) else { throw SelfTestFailure("列表里没这道题") }
        let menu = list.selfTestMenu(selecting: [row])
        guard let it = menu.items.first(where: { $0.title == L("Set Question Area…") }), let a = it.action else {
            x.check(false, "有页码的题：右键里有「设置原题区域…」"); return
        }
        x.check(true, "有页码的题：右键里有「设置原题区域…」")
        NSApp.sendAction(a, to: it.target, from: it)
        _ = await x.wait(4) { win.attachedSheet != nil }
        func canvases(_ v: NSView) -> [ExerciseRegionCanvas] { ((v as? ExerciseRegionCanvas).map { [$0] } ?? []) + v.subviews.flatMap(canvases) }
        guard let sheet = win.attachedSheet, let canvas = sheet.contentView.flatMap({ canvases($0).first }) else {
            x.check(false, "点它：弹出框选表"); return
        }
        x.check(canvas.image != nil && canvas.region.map { abs($0.minX - 0.1) < 0.01 && abs($0.width - 0.5) < 0.01 } == true,
                "点它：弹出框选表，页图出来了、带着原来的框")
        canvas.region = CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.25)
        canvas.onChange()
        win.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        _ = await x.wait(2) { ws.exercise(id: id)?.payload.region?.first.map { abs($0 - 0.2) < 1e-6 } == true }
        let saved = ws.exercise(id: id)?.payload.region ?? []
        x.check(saved.count == 4 && abs(saved[0] - 0.2) < 1e-6 && abs(saved[2] - 0.6) < 1e-6, "框好保存：题目的原题框换成新的（\(saved)）")
    }
}
#endif
