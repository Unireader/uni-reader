import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 写操作没做成时要让人知道（清理方案 P0-7）：原来失败统一写进 `WorkspaceManager.lastError`，界面上没有任何地方读它，
/// 删书 / 删画板归档失败、恢复失败时界面一声不吭。现在会失败的操作一律 `throws`，原因是给用户看的话；
/// 发起操作的窗口用 `Alerts.report` 以 sheet 显示。这里在测试宿主的临时家目录里建工作区，用只读目录 / 坏快照造失败。
final class WorkspaceFailureTests: XCTestCase {
    private var cleanups: [() -> Void] = []

    override func tearDown() {
        for c in cleanups.reversed() { c() }
        cleanups = []
        super.tearDown()
    }

    /// 临时家目录里的一个新工作区。
    @MainActor private func makeWorkspace() throws -> WorkspaceManager {
        let folder = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("ws-failure-\(UInt64.random(in: 0..<1_000_000_000)).\(WorkspaceManager.packageExtension)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ws = try WorkspaceManager(folder: folder)
        cleanups.append {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Trash.folder(in: folder).path)
            try? FileManager.default.removeItem(at: folder)
        }
        return ws
    }

    /// 回收站目录建好后设成只读：归档写不进去。
    @MainActor private func lockTrash(_ ws: WorkspaceManager) throws {
        let dir = Trash.folder(in: try XCTUnwrap(ws.folder))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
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

    @MainActor func testReportShowsTheReasonOnTheWindow() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        Alerts.report(WorkspaceError.archiveFailed(title: "王道"), in: win)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let sheet = try XCTUnwrap(win.attachedSheet, "原因以 sheet 挂在发起操作的窗口上（不挡住别的窗口）")
        let texts = sheet.contentView.map(allTexts) ?? []
        XCTAssertTrue(texts.contains { $0.contains("王道") }, "sheet 上写着原因（\(texts)）")
        win.endSheet(sheet)
    }

    private func allTexts(_ v: NSView) -> [String] {
        ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(allTexts)
    }
}
