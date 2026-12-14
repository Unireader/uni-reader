import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 写操作没做成时要让人知道（清理方案 P0-7）：原来失败统一写进 `WorkspaceManager.lastError`，界面上没有任何地方读它，
/// 删书 / 删画板归档失败、恢复失败时界面一声不吭。现在会失败的操作一律 `throws`，原因是给用户看的话；
/// 发起操作的窗口用 `Alerts.report` 以 sheet 显示。这里在测试宿主的临时家目录里建工作区，用只读目录 / 坏快照造失败。
final class WorkspaceFailureTests: XCTestCase {
    private var temp: TestWorkspaces!

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor private func makeWorkspace() throws -> WorkspaceManager { try temp.make() }

    /// 回收站目录建好后设成只读：归档写不进去。
    @MainActor private func lockTrash(_ ws: WorkspaceManager) throws {
        try temp.lock(Trash.folder(in: try XCTUnwrap(ws.folder)))
    }

    @MainActor func testTrashDocumentThatCannotBeArchivedThrowsAndKeepsTheBook() throws {
        let ws = try makeWorkspace()
        let store = try XCTUnwrap(ws.store)
        let doc = try store.findOrCreate(hash: "h-failure", title: "王道操作系统", pageCount: 10, path: "a.pdf").document
        ws.refresh()
        try lockTrash(ws)
        XCTAssertThrowsError(try ws.trashDocument(id: doc.id)) { e in
            XCTAssertEqual(e as? WorkspaceError, .archiveFailed(title: "王道操作系统"), "原因：归档没做成")
        }
        XCTAssertNotNil(try store.document(id: doc.id), "归档没做成就一行都不删（红线⑪）")
    }

    @MainActor func testTrashBoardThatCannotBeArchivedThrowsAndKeepsTheBoard() throws {
        let ws = try makeWorkspace()
        let board = try ws.createBoard(title: "极限草稿")
        try lockTrash(ws)
        XCTAssertThrowsError(try ws.trashBoard(id: board.id)) { e in
            XCTAssertEqual(e as? WorkspaceError, .archiveFailed(title: "极限草稿"))
        }
        XCTAssertTrue(ws.boards.contains { $0.id == board.id }, "画板还在")
    }

    @MainActor func testRestoreFromABrokenSnapshotThrows() throws {
        let ws = try makeWorkspace()
        let board = try ws.createBoard(title: "要恢复的")
        try ws.trashBoard(id: board.id)
        let entry = try XCTUnwrap(ws.trashEntries.first, "删掉的画板进了回收站")
        try Data("坏掉的快照".utf8).write(to: entry.snapshotURL)
        XCTAssertThrowsError(try ws.restoreFromTrash(entry), "快照坏了：恢复报错")
        XCTAssertTrue(FileManager.default.fileExists(atPath: entry.url.path), "恢复没做成：回收站里那条还在")
    }

    @MainActor func testPurgeThatCannotRemoveTheEntryThrows() throws {
        let ws = try makeWorkspace()
        let board = try ws.createBoard(title: "要彻底删的")
        try ws.trashBoard(id: board.id)
        let entry = try XCTUnwrap(ws.trashEntries.first)
        try lockTrash(ws)   // 条目所在的目录只读：删不掉
        XCTAssertThrowsError(try ws.purgeTrash(entry), "彻底删除没做成：报错")
    }

    /// 一道放进分组的选择题（不关联 PDF）。
    @MainActor private func addExercise(_ ws: WorkspaceManager) throws -> Exercise {
        let input = ExerciseInput(page: nil, type: "single", number: "1", section: nil, stem: "1 + 1 = ?",
                                  options: [(key: "A", text: "2"), (key: "B", text: "3")], answer: "A", answerSource: "book",
                                  explanation: nil, region: nil, figure: nil)
        let draft = try ExerciseImport.validate(input, seq: 0).get()
        _ = try ws.importExercises(documentId: nil, group: "练习", [draft], source: "test")
        return try XCTUnwrap(ws.exercises(in: .all).first)
    }

    @MainActor func testTrashExercisesThatCannotBeArchivedThrowsAndKeepsThem() throws {
        let ws = try makeWorkspace()
        let e = try addExercise(ws)
        try lockTrash(ws)
        XCTAssertThrowsError(try ws.trashExercises(ids: [e.id])) { err in
            guard case .archiveFailed = err as? WorkspaceError else { return XCTFail("原因应是归档没做成：\(err)") }
        }
        XCTAssertNotNil(ws.exercise(id: e.id), "题还在")
    }

    @MainActor func testAnAnswerTheLibraryRefusesIsReportedAndNotShownAsDone() throws {
        let ws = try makeWorkspace()
        let e = try addExercise(ws)
        let store = try XCTUnwrap(ws.store)
        try store.connection.run("""
            CREATE TEMP TRIGGER test_refuse_attempt BEFORE INSERT ON exercise_attempt
            BEGIN SELECT RAISE(ABORT, 'test: write refused'); END
            """)
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        XCTAssertThrowsError(try deck.submit(["A"], elapsedMs: 1000, id: e.id), "作答记不进库：交卷报错")
        XCTAssertNil(deck.answer(for: e), "没记进库就不显示成做过（不然重开就没了）")
        try store.connection.run("DROP TRIGGER temp.test_refuse_attempt")
        XCTAssertNotNil(try deck.submit(["A"], elapsedMs: 1000, id: e.id), "库收了：交卷成功")
        XCTAssertEqual(deck.answer(for: e)?.correct, true)
    }

    @MainActor func testReportShowsTheReasonOnTheWindow() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        AppFront.orderFront(win)   // 挂 sheet 时系统会把它拿上屏：放最后面那层，测完关掉（别留在屏上，后面的用例占着主线程会转彩虹圈）
        defer {
            if let s = win.attachedSheet { win.endSheet(s) }
            win.close()
        }
        Alerts.report(WorkspaceError.archiveFailed(title: "王道"), in: win)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let sheet = try XCTUnwrap(win.attachedSheet, "原因以 sheet 挂在发起操作的窗口上（不挡住别的窗口）")
        let texts = sheet.contentView.map(ViewTree.texts) ?? []
        XCTAssertTrue(texts.contains { $0.contains("王道") }, "sheet 上写着原因（\(texts)）")
        win.endSheet(sheet)
    }
}
