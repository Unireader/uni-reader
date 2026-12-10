import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 习题草稿纸靠租约占着（清理方案 P0-41）：原来要持有者记得调 `release()`，漏一次就一直挂在静态字典里。
final class ExerciseScratchLeaseTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testTheScratchIsReleasedWhenTheLastHolderLetsGo() throws {
        let ws = try temp.make()
        let app = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.appModel)
        let id = UUID().uuidString
        var pane: ExerciseScratchHost.Lease? = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))
        var pad: ExerciseScratchHost.Lease? = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))
        XCTAssertTrue(pane?.host === pad?.host, "同一道题：习题页与平板共用一份会话")
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 1)
        pane = nil
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 1, "还有人拿着：留着")
        pad = nil
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 0, "最后一个放手：自动放掉（不用谁记得调 release）")
        XCTAssertNil(ExerciseScratchHost.acquire(exerciseId: "不是 UUID", workspace: ws, app: app))
    }

    /// 以前小画板手写过的题（`EXERCISE-PLAN.md` 清单 197，原写「待用户实测」）：第一次开草稿纸时，那次作答的手写已经在纸上，
    /// 存一下草稿纸就有了画板那一行；作答里的手写原样留着。
    @MainActor func testEarlierHandwritingSeedsTheScratchPaperOnce() throws {
        let ws = try temp.make()
        let app = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.appModel)
        let p = ExercisePayload(stem: "写一写", options: [], answer: ["参考"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .subjective, number: "1", section: "", payload: p)], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let id = try XCTUnwrap(deck.items.first?.id)
        // 老作答里存的手写（小画板的 JSON，两笔）
        let json = #"{"width":600,"height":280,"strokes":[{"width":2,"points":[[10,10,0.5],[60,40,0.5]]},{"width":3,"points":[[100,50,0.5],[140,90,0.5],[180,60,0.5]]}]}"#
        let ink = try XCTUnwrap(ExerciseInk.decode(Data(json.utf8)))
        deck.present(exerciseId: id, mode: .practice, filter: nil, tag: nil)
        try deck.submit(ExerciseResponse(text: "答", ink: ink), elapsedMs: 100)
        XCTAssertNil(ws.board(id: try XCTUnwrap(UUID(uuidString: id))), "前提：这道题还没有草稿纸")

        var lease = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))
        XCTAssertEqual(lease.host.session.scratchStrokes.count, 2, "第一次开草稿纸：以前那次手写的两笔已在纸上")
        lease.host.flush()
        XCTAssertNotNil(ws.board(id: UUID(uuidString: id)!), "存一下：有了草稿纸（画板那一行）")
        let rows = try XCTUnwrap(ws.store?.exerciseAttempts(exerciseId: id))
        XCTAssertNotNil(rows.compactMap { ExerciseInk.decode($0.ink) }.first, "作答里的手写原样留着")
        lease = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))   // 换一个租约（旧的放掉）
        XCTAssertEqual(lease.host.session.scratchStrokes.count, 2, "再开：读的是草稿纸自己那份，不会再把老手写叠一遍")
    }
}
