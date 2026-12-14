import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 笔记里链到习题的 `unireader://…&ex=` 在「关联」页显示做没做、对不对（2026-12-12 用户要；`KNOWLEDGE-LINKS-PLAN.md §1`）：
/// 状态从工作区的作答记录来，做一道题 / 判一次对错就变；四种状态的图标互不相同，对错带颜色。
final class ExerciseLinkProgressTests: XCTestCase {
    @MainActor func testProgressFollowsAttempts() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let choice = ExercisePayload(stem: "选哪个", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        let subj = ExercisePayload(stem: "证明", options: [], answer: ["略"])
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: choice),
            ExerciseDraft(seq: 1, kind: .single, number: "2", section: "", payload: choice),
            ExerciseDraft(seq: 2, kind: .subjective, number: "3", section: "", payload: subj),
        ], source: "test")
        let items = ws.exercises(in: .all)
        XCTAssertEqual(items.count, 3)
        func numbered(_ n: String) throws -> Exercise { try XCTUnwrap(items.first { $0.number == n }) }
        let (a, b, c) = (try numbered("1"), try numbered("2"), try numbered("3"))

        var p = ws.exerciseProgress(ids: [a.id, b.id, c.id, "没有这道题"])
        XCTAssertEqual(p[a.id], .notDone)
        XCTAssertEqual(p[c.id], .notDone)
        XCTAssertNil(p["没有这道题"], "题不在了 → 不给状态（关联页按「找不到」显示）")

        _ = try ws.recordExerciseAttempt(id: a.id, kind: a.kind, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 10)
        _ = try ws.recordExerciseAttempt(id: b.id, kind: b.kind, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 10)
        let aid = try ws.recordExerciseAttempt(id: c.id, kind: c.kind, response: ExerciseResponse(text: "反证"), correct: nil, elapsedMs: 10)
        p = ws.exerciseProgress(ids: [a.id, b.id, c.id])
        XCTAssertEqual(p[a.id], .right)
        XCTAssertEqual(p[b.id], .wrong)
        XCTAssertEqual(p[c.id], .ungraded, "主观题答了还没判")

        XCTAssertTrue(try ws.judgeExerciseAttempt(id: aid, correct: true, by: ExerciseJudge.bySelf))
        XCTAssertEqual(ws.exerciseProgress(ids: [c.id])[c.id], .right, "自己判了对 → 对")
        _ = try ws.recordExerciseAttempt(id: a.id, kind: a.kind, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 10)
        XCTAssertEqual(ws.exerciseProgress(ids: [a.id])[a.id], .wrong, "对过、最近一次错 → 错（看最近一次）")
    }

    @MainActor func testMarksAreDistinct() {
        let marks = ExerciseProgress.allCases.map(ExerciseLinkMarks.mark)
        XCTAssertEqual(Set(marks.map(\.symbol)).count, ExerciseProgress.allCases.count, "四种状态四个图标")
        XCTAssertEqual(ExerciseLinkMarks.mark(.right).tint, .systemGreen)
        XCTAssertEqual(ExerciseLinkMarks.mark(.wrong).tint, .systemRed)
        for m in marks {
            XCTAssertNotNil(NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil), "系统图标存在：\(m.symbol)")
            XCTAssertNotEqual(m.tint, .secondaryLabelColor, "材质底上不用次要色（红线 4）")
            XCTAssertFalse(m.text.isEmpty)
        }
    }
}
