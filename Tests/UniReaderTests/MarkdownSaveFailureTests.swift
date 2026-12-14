import AppKit
import XCTest
@testable import UniReader
import UniCore

/// Markdown 笔记写不进去时要让人知道（清理方案 P0-7）：原来自动存盘失败（盘满、没权限）只写日志，用户以为存上了，关窗就丢字；
/// 新建 / 改名 / 删除 / 建目录失败也只写进没人读的 `lastError`。现在：存盘失败 → 窗格顶上一条提示 +「重试」，正文留在编辑器里，
/// 关窗前再问一次；别的操作抛错、由发起它的窗口说原因。用只读目录造失败。
final class MarkdownSaveFailureTests: XCTestCase {
    private var temp: TestWorkspaces!
    /// 这一个用例开的窗口：结束时关掉、挂着的 sheet 先收起（2026-12-13 用户报：挂过 sheet 的窗口被系统拿上屏、测完没关，
    /// 后面的用例占着主线程，鼠标移上去转彩虹圈）。
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            for w in windows {
                if let s = w.attachedSheet { w.endSheet(s) }
                w.close()
            }
            windows = []
            temp.cleanUp()
        }
        super.tearDown()
    }

    /// 一篇笔记、开着它的编辑区（挂在一扇窗口里）、笔记所在的目录。
    @MainActor private func openNote() throws -> (WorkspaceManager, NoteRef, MarkdownDocView, NSWindow, URL) {
        let ws = try temp.make()
        let ref = try ws.createNote(title: "极限")
        let dir = try XCTUnwrap(ws.noteURL(ref)).deletingLastPathComponent()
        let view = MarkdownDocView(ref: ref, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        view.frame = win.contentLayoutRect
        win.contentView = view
        AppFront.orderFront(win)   // 放到最后面那层：挂 sheet 时系统会把它拿上屏，别压在用户窗口上面（测试不抢前台）
        windows.append(win)
        return (ws, ref, view, win, dir)
    }

    @MainActor func testAutosaveFailureShowsTheReasonKeepsTheTextAndRetryRecovers() throws {
        let (ws, ref, view, _, dir) = try openNote()
        try temp.lock(dir)
        view.text = "极限的定义：对任意 ε > 0"
        view.flush()
        XCTAssertNotNil(view.saveError, "存盘失败记下了原因")
        let message = try XCTUnwrap(view.failureMessage, "窗格顶上挂出提示条")
        XCTAssertTrue(message.contains(try XCTUnwrap(view.saveError).localizedDescription), "提示条写着原因（\(message)）")
        XCTAssertEqual(view.text, "极限的定义：对任意 ε > 0", "没存上的正文留在编辑器里")
        XCTAssertEqual(ws.noteBody(ref), "", "盘上还是原来的")
        XCTAssertTrue(view.hasUnsavedFailure)

        try temp.unlock(dir)
        let retry = try XCTUnwrap(ViewTree.button(L("Retry"), in: view), "提示条上有「重试」")
        retry.performClick(nil)
        XCTAssertNil(view.failureMessage, "重试存上了：提示条收起")
        XCTAssertEqual(ws.noteBody(ref), "极限的定义：对任意 ε > 0", "盘上是新的正文")
        XCTAssertFalse(view.hasUnsavedFailure)
    }

    @MainActor func testClosingAWindowWithAnUnsavedNoteAsksFirst() throws {
        let (_, _, view, win, dir) = try openNote()
        try temp.lock(dir)
        view.text = "还没存上的一段"
        var closed = false
        XCTAssertFalse(MarkdownDocView.askBeforeClosing(win) { closed = true }, "有没存上的：先问，不直接关")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let sheet = try XCTUnwrap(win.attachedSheet, "以 sheet 挂在这扇窗口上")
        let texts = sheet.contentView.map(ViewTree.texts) ?? []
        XCTAssertTrue(texts.contains { $0.contains("极限") }, "列出了哪篇没存上（\(texts)）")
        XCTAssertFalse(closed, "还没选：不关")
        let discard = try XCTUnwrap(sheet.contentView.flatMap { ViewTree.button(L("Close Without Saving"), in: $0) })
        discard.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(closed, "选了「不存储并关闭」才关")
        XCTAssertFalse(view.hasUnsavedFailure, "选了不要：之后不再问")
        XCTAssertTrue(MarkdownDocView.askBeforeClosing(win) { }, "再关一次：直接关")
    }

    @MainActor func testNothingToAskWhenEverythingIsSaved() throws {
        let (ws, ref, view, win, _) = try openNote()
        view.text = "存得上的正文"
        XCTAssertTrue(MarkdownDocView.askBeforeClosing(win) { }, "能存上：关窗前当场存一次，不问")
        XCTAssertEqual(ws.noteBody(ref), "存得上的正文", "关窗前当场存了")
    }

    @MainActor func testNoteOperationsThatFailThrowAReason() throws {
        let ws = try temp.make()
        let a = try ws.createNote(title: "甲")
        _ = try ws.createNote(title: "乙")
        XCTAssertThrowsError(try ws.renameNote(a, to: "乙")) { e in
            XCTAssertEqual(e as? WorkspaceError, .invalid(L("A note with that name already exists in this folder.")), "改名撞名：说清楚")
        }
        XCTAssertThrowsError(try ws.createNoteFolder(named: ".hidden")) { e in
            XCTAssertEqual(e as? WorkspaceError, .invalid(L("Folder names can’t start with a dot or be “trash”.")))
        }
        let dir = try XCTUnwrap(ws.noteURL(a)).deletingLastPathComponent()
        try temp.lock(dir)
        XCTAssertThrowsError(try ws.createNote(title: "丙"), "目录写不进去：新建报错")
        XCTAssertThrowsError(try ws.deleteNote(a), "目录只读：删不掉，报错")
        XCTAssertThrowsError(try ws.saveNoteBody(a, text: "x"), "目录只读：存不进去，报错")
    }
}
