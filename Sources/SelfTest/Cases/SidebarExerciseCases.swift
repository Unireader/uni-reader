#if DEBUG
import AppKit
import UniCore

/// 侧栏习题段的显示（`EXERCISE-PLAN.md` 第 66、68 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 书那一行行尾「已做/共」、悬停「已做 x 题，共 y 题」，错题本只有题数；侧栏滚下去后导题，停在原处不跳回顶。
@MainActor
enum SidebarExerciseCases {
    static func exerciseRows(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("侧栏不在") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func importOne(_ n: String) async throws -> String? {
            let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
                "workspace": ws.folder?.path ?? "", "document_id": x.docId, "chapters": "none",
                "exercises": [["page": 60, "number": n, "type": "single", "stem": "选 A",
                               "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]], "answer": "A", "answer_source": "book"] as MCPObject],
            ], context: ctx)
            return (((r["structuredContent"] as? MCPObject)?["results"] as? [MCPObject])?.first?["id"] as? String)
        }
        var made: [String] = []
        defer { try? ws.trashExercises(ids: made) }
        for k in 1...3 { if let id = try await importOne("行尾\(tag)-\(k)") { made.append(id) } }
        // 做一道对、一道错
        let deck = ExerciseDeck.shared(scope: .document(x.docId), workspace: ws, entering: false)
        deck.present(exerciseId: made[0], mode: nil, filter: nil, tag: nil)
        try deck.submit(ExerciseResponse(keys: ["A"]), elapsedMs: 100)
        deck.present(exerciseId: made[1], mode: nil, filter: nil, tag: nil)
        try deck.submit(ExerciseResponse(keys: ["B"]), elapsedMs: 100)
        await x.sleep(0.5)

        let bookRow = ExerciseScope.document(x.docId).rowID
        let total = ws.exercises(in: .document(x.docId)).count
        let done = (sb.selfTestExerciseDone(rowID: bookRow) ?? nil) ?? -1
        let cell = sb.selfTestExerciseRowCount(rowID: bookRow)
        x.check(cell?.text == "\(done)/\(total)" && done >= 2, "书那一行行尾「已做/共」（\(cell?.text ?? "-")，应为 \(done)/\(total)）")
        x.check(cell?.tip == String(format: L("Done %d of %d"), done, total), "悬停：已做 x 题，共 y 题（\(cell?.tip ?? "无")）")
        let wrong = sb.selfTestExerciseRowCount(rowID: ExerciseScope(.mistakes).rowID)
        x.check(wrong.map { !$0.text.contains("/") && Int($0.text) != nil && $0.tip == nil } == true,
                "错题本只有题数、没有悬停（\(wrong?.text ?? "-")）")

        // 68：滚下去后导题，停在原处（先建一批笔记把侧栏撑得能滚）
        let fillers = try (0..<40).map { try ws.createNote(title: "自测撑高\(tag)-\($0)") }
        defer { for r in fillers { if let u = ws.noteURL(r) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }; ws.refreshNotes() }
        await x.sleep(0.6)
        sb.selfTestScroll(toY: 10_000)
        await x.sleep(0.2)
        let y0 = sb.selfTestScrollY
        if let id = try await importOne("行尾\(tag)-4") { made.append(id) }
        await x.sleep(0.6)
        x.check(y0 > 0 && abs(sb.selfTestScrollY - y0) < 1, "侧栏滚下去后导题：停在原处（\(Int(y0)) → \(Int(sb.selfTestScrollY))）")
        sb.selfTestScroll(toY: 0)
    }
}
#endif
