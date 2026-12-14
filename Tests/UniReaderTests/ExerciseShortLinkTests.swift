import AppKit
import XCTest
@testable import UniCore
import UniStore
@testable import UniReader

/// 习题短链接（2026-12-12 用户定写法 A + 带工作区 UUID）：`unireader://open?wsid=<工作区 UUID>&ex=<题 id 前 8 位>`。
/// 生成走 `WorkspaceManager.exerciseLink`（练习页拷贝、Agent、MCP 共用），认题走 `exercise(id:)`（也认前缀，只认唯一的）。
final class ExerciseShortLinkTests: XCTestCase {
    @MainActor func testShortLinkAndPrefixLookup() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "题", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)], source: "test")
        let e = try XCTUnwrap(ws.exercises(in: .all).first)
        let link = ws.exerciseLink(e.id)
        let wsid = try XCTUnwrap(ws.store?.workspaceId, "要用到短链接时补上工作区 UUID")
        XCTAssertEqual(link.absoluteString, "unireader://open?wsid=\(wsid)&ex=\(e.id.prefix(8))")
        XCTAssertLessThan(link.absoluteString.count, 80, "原来 250 多字")
        XCTAssertEqual(ws.deepLink(exercise: e.id), link, "deepLink(exercise:) 也是短写法（MCP exercise_link、网页查询走它）")
        XCTAssertEqual(ws.exerciseLink(e.id, redo: true).redo, true)
        XCTAssertEqual(ws.exercise(id: String(e.id.prefix(8)))?.id, e.id, "8 位前缀认得出")
        XCTAssertEqual(ws.exercise(id: String(e.id.prefix(8)).lowercased())?.id, e.id, "不分大小写")
        XCTAssertNil(ws.exercise(id: String(e.id.prefix(7))), "不到 8 位不认")

        // 两道题前 8 位撞了：前缀认不出（不猜），生成的链接自动加长
        let store = try XCTUnwrap(ws.store)
        var row = try XCTUnwrap(try store.exercise(id: e.id))
        row.id = "ABCDEF12-0000-4000-8000-000000000001"
        try store.upsertExercise(row)
        row.id = "ABCDEF12-1111-4000-8000-000000000002"
        try store.upsertExercise(row)
        XCTAssertNil(ws.exercise(id: "ABCDEF12"), "撞了：不认")
        let longer = ws.exerciseLink("ABCDEF12-0000-4000-8000-000000000001")
        XCTAssertEqual(longer.exerciseId, "ABCDEF12-000", "加长到 12 位")
        XCTAssertEqual(ws.exercise(id: longer.exerciseId!)?.id, "ABCDEF12-0000-4000-8000-000000000001", "加长后认得出")
        XCTAssertEqual(ws.exerciseProgress(ids: [String(e.id.prefix(8))])[String(e.id.prefix(8))], .notDone, "状态按给的前缀作键")
    }
}
