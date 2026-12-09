import Combine
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 画板会话的装配 / 清理 / 结清（`DocSession.installBoard` / `clearBoard` / `flushBoard`，清理方案 64.3）。
/// 原来画板标签和题目草稿纸各写一遍「快照先于数组」，这里盯住：
/// 1. 数组发出去（订阅对账）的那一刻快照已就位——装进来的不会被当成新增再写一遍；
/// 2. 换一篇 / 清掉时不会把上一篇的行当成「没了」删库；
/// 3. 没落库的（题目草稿纸从以前手写换算来的）不记快照，`flushBoard` 写进库。
final class BoardSessionTests: XCTestCase {
    private var temp: TestWorkspaces!

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor private func stroke(_ pad: UUID, x: Double) -> InkStroke {
        InkStroke(page: 0, color: InkColor(r: 0, g: 0, b: 0, a: 1), width: 2, type: .ballpoint,
                  points: [InkPoint(x, 10, 0.5), InkPoint(x + 20, 30, 0.5)], padId: pad)
    }

    @MainActor private func board(_ title: String, in ws: WorkspaceManager) throws -> BoardNote {
        let b = BoardNote(id: UUID(), title: title, pattern: .grid, groupName: "", createdAt: .now, updatedAt: .now)
        try ws.saveBoard(b)
        return b
    }

    @MainActor func testInstallSwitchAndClearKeepTheLibraryIntact() throws {
        let ws = try temp.make()
        let a = try board("甲", in: ws), b = try board("乙", in: ws)
        let session = DocSession()
        session.store = ws.store

        // 甲先写两笔进库
        session.installBoard(a)
        session.scratchStrokes = [stroke(a.id, x: 0), stroke(a.id, x: 50)]
        session.flushBoard(ws)
        XCTAssertEqual(ws.boardContents(id: a.id).strokes.count, 2)

        // 订阅看到的样子：数组发出时快照里就有它们
        var cleanWhenPublished: [Bool] = []
        let sub = session.$scratchStrokes.dropFirst().sink { [unowned session] value in
            cleanWhenPublished.append(session.persistedScratchStrokes.isClean(value))
        }
        defer { sub.cancel() }

        let (strokesA, imagesA) = ws.boardContents(id: a.id)
        session.installBoard(a, strokes: strokesA, images: imagesA)   // 重装甲
        session.installBoard(b)                                        // 换成乙
        session.clearBoard()                                           // 清掉
        XCTAssertEqual(cleanWhenPublished, [true, true, true], "装载 / 换篇 / 清掉：数组发出去时快照都已就位")

        session.flushBoard(ws)   // 清掉之后结清：什么都不该删
        XCTAssertEqual(ws.boardContents(id: a.id).strokes.count, 2, "上一篇的笔迹还在库里")
        XCTAssertNil(session.board)
        XCTAssertTrue(session.scratchPads.isEmpty && session.scratchStrokes.isEmpty && session.boardImages.isEmpty)
    }

    @MainActor func testUnsavedStrokesAreWrittenByFlush() throws {
        let ws = try temp.make()
        let b = try board("题目草稿纸", in: ws)
        let session = DocSession()
        session.store = ws.store
        let seeded = [stroke(b.id, x: 5)]
        session.installBoard(b, unsavedStrokes: seeded)
        XCTAssertEqual(session.scratchStrokes, seeded)
        XCTAssertFalse(session.persistedScratchStrokes.isClean(session.scratchStrokes), "没落库的不记快照")
        session.flushBoard(ws)
        XCTAssertEqual(ws.boardContents(id: b.id).strokes.map(\.id), seeded.map(\.id), "结清时写进库")
        XCTAssertTrue(session.persistedScratchStrokes.isClean(session.scratchStrokes))
    }

    @MainActor func testRenameThroughThePadUpdatesTheRowAndTitle() throws {
        let ws = try temp.make()
        let b = try board("旧名", in: ws)
        let session = DocSession()
        session.store = ws.store
        session.installBoard(b)
        XCTAssertEqual(session.title, b.displayName)
        session.scratchPads[0].title = "新名"
        session.scratchPads[0].updatedAt = .now
        session.flushBoard(ws)
        XCTAssertEqual(ws.board(id: b.id)?.title, "新名")
        XCTAssertEqual(session.title, ws.board(id: b.id)?.displayName, "标题跟着改")
    }
}
