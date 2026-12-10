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

        // 9.2-7：到 PDF 原页
        practice.sourceButton.performClick(nil)
        _ = await x.wait(4) { ws.readers.all.contains { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == 29 } }
        let shown = ws.readers.all.first { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == 29 }
        x.check(shown != nil, "到 PDF 原页：有一个标签显示那本书、停在第 30 页")
    }
}
#endif
