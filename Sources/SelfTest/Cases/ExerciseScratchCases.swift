#if DEBUG
import AppKit
import UniCore
import UniStore

/// 练习页的草稿纸（`EXERCISE-PLAN.md §29` 清单 194、195、200，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 开草稿纸盖满练习区、能写；关闭收起；开着换题 → 换成那道的纸（空），翻回来写的还在；
/// 交卷后 `render_exercise_answer` 看到的是草稿纸。
@MainActor
enum ExerciseScratchCases {
    static func exerciseScratch(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4)), group = "自测草稿纸\(tag)"
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            try await x.app.mcp.catalog.call(name: name, arguments: a.merging(["workspace": ws.folder?.path ?? ""]) { l, _ in l }, context: ctx)
        }
        let q: (String) -> MCPObject = { ["number": $0, "type": "single", "stem": "选 A", "answer": "A", "answer_source": "book",
                                          "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]]] }
        let imp = (try await call("import_exercises", ["group": group, "exercises": [q("1"), q("2")]])["structuredContent"] as? MCPObject) ?? [:]
        let ids = ((imp["results"] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String }
        guard ids.count == 2 else { throw SelfTestFailure("导题没成") }
        defer { try? ws.trashExercises(ids: ids) }
        let (c, tab, deck) = try delegate.showExercises(.chapter(ExerciseScope.looseId, [group]), at: ids[0], mode: .practice, in: ws, activate: false)
        defer { if c !== x.c { x.dismiss(c) } else { tab.select(x.docId) }; x.c.tabs.focusWindow() }
        var page: ExerciseTabView?
        _ = await x.wait(3) { page = c.selfTestPage as? ExerciseTabView; return page != nil }
        guard let page else { throw SelfTestFailure("练习页没出来") }
        let pane = page.selfTestScratch, practice = page.selfTestPractice

        // 194：开草稿纸 → 盖满练习区、接上这道题的纸、能写
        page.selfTestSetScratch(true)
        _ = await x.wait(2) { pane.host?.exerciseId == ids[0] }
        x.check(!pane.isHidden && pane.frame.equalTo(practice.frame), "开草稿纸：盖满练习区（\(pane.frame) / \(practice.frame)）")
        guard let host = pane.host, let pad = host.session.board?.id else { throw SelfTestFailure("草稿纸没接上这道题") }
        host.session.scratchStrokes.append(InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                                                     points: (0..<12).map { InkPoint(100 + Double($0) * 8, 200, 0.5) }, padId: pad))
        host.flush()
        x.check(ExerciseScratchHost.hasContent(exerciseId: ids[0], workspace: ws), "在纸上写一笔：落了库（这道题有草稿纸了）")

        // 195：开着换题 → 那道的纸（空）；翻回来写的还在
        practice.next()
        _ = await x.wait(2) { pane.host?.exerciseId == ids[1] }
        x.check(pane.host?.exerciseId == ids[1] && pane.host?.session.scratchStrokes.isEmpty == true, "开着草稿纸换题：换成那道的纸、是空的")
        practice.go(0)
        _ = await x.wait(2) { pane.host?.exerciseId == ids[0] }
        x.check(pane.host?.exerciseId == ids[0] && pane.host?.session.scratchStrokes.count == 1, "翻回来：刚写的那一笔还在")

        // 200：交卷后 render_exercise_answer 看到的是草稿纸
        deck.present(exerciseId: ids[0], mode: .practice, filter: nil, tag: nil)
        try deck.submit(ExerciseResponse(keys: ["A"]), elapsedMs: 200)
        let attempts = (try await call("list_exercise_attempts", ["exercise_ids": [ids[0]]])["structuredContent"] as? MCPObject) ?? [:]
        guard let aid = ((attempts["attempts"] as? [MCPObject]) ?? []).first?["id"] as? String else { throw SelfTestFailure("列不出作答：\(attempts)") }
        let r = try await call("render_exercise_answer", ["attempt_id": aid])
        let sc = (r["structuredContent"] as? MCPObject) ?? [:]
        let hasImage = ((r["content"] as? [MCPObject]) ?? []).contains { $0["type"] as? String == "image" }
        x.check(sc["from"] as? String == "scratch_paper" && hasImage, "render_exercise_answer：出的是草稿纸那张图（from = \(sc["from"] ?? "-")）")

        // 194：关闭 → 收起
        pane.onClose()
        x.check(pane.isHidden, "点关闭：草稿纸收起")
    }
}
#endif
