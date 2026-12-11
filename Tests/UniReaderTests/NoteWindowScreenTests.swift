import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 笔记小窗能拖到别的显示器（`TODO.md`「真 Bug」第三条，2026-09-24 用户报）：
/// `NoteWindowController.show(attachedTo:)` 把小窗挂成阅读窗的子窗口（`addChildWindow`），
/// 系统对子窗口有条限制——只能停在父窗口所在那块显示器上，拖到第二块屏会被弹回来。
///
/// 量的是根因：小窗上屏之后是不是挂在阅读窗底下。没法量「拖过去被弹回来」本身：系统只在用户拖动时把子窗口拉回父窗口那块屏，
/// 用代码 `setFrameOrigin` 摆到另一块屏不会被拉回（2026-12-11 接两块屏实测过，那样写的测试在没修时也通过，量不出问题，已删）。
/// 修法有两种（`TODO.md` 那条写着，要用户挑）：① 全换成浮动层级、不再当子窗口；② 同屏时照旧当子窗口，被拖到别的屏才摘掉。
/// 选了 ② 时，第一条要改成「摆到别的屏之后不再是子窗口」。
@MainActor
final class NoteWindowScreenTests: XCTestCase {
    private var spaces: TestWorkspaces!

    override func tearDown() {
        MainActor.assumeIsolated { spaces?.cleanUp() }
        super.tearDown()
    }

    private func makeNoteWindow() throws -> (NoteWindowController, NSWindow) {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        let ref = try ws.createNote(named: "小窗测试", text: "正文", in: NoteRoot.workspaceID, folder: "")
        let note = NoteWindowController(ref: ref, workspace: ws)
        let reader = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        reader.isReleasedWhenClosed = false
        AppFront.show(reader)
        return (note, reader)
    }

    func testNoteWindowIsNotTiedToTheReaderWindowsScreen() throws {
        let (note, reader) = try makeNoteWindow()
        defer { note.dismiss(); reader.close() }
        note.show(attachedTo: reader)
        let win = try XCTUnwrap(note.window)
        XCTAssertTrue(win.isVisible, "小窗上屏了")
        XCTAssertFalse(win.parent === reader,
                       "小窗挂成了阅读窗的子窗口：子窗口只能停在父窗口那块显示器上，拖不到第二块屏")
    }
}
