import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniCore
@testable import UniReader

/// 批注 / 图片说明编辑弹窗开着时，设置里改「编辑框字号」要当场跟着变（`TODO.md`「真 Bug」第一条，2026-12-02 记：
/// 整页笔记 `MarkdownDocView` 已经当场跟着变，弹窗没接，要关掉重开才生效）。
/// 量的是编辑区引擎的基础字号（`MDEngine.baseSize`，排版就按它），不是设置里存的数。
final class NoteEditorFontSizeTests: XCTestCase {
    private var spaces: TestWorkspaces!
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: NoteBubble.editorFontSizeKey)
        UserDefaults.standard.set(13, forKey: NoteBubble.editorFontSizeKey)
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: NoteBubble.editorFontSizeKey) }
        else { UserDefaults.standard.removeObject(forKey: NoteBubble.editorFontSizeKey) }
        MainActor.assumeIsolated { spaces?.cleanUp() }
        super.tearDown()
    }

    @MainActor private func host(_ vc: NSViewController) -> NSWindow {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false   // 代码建的窗口关了会自己释放一次，测试结束再释放就崩
        win.contentViewController = vc
        return win
    }

    @MainActor private func engineView(_ vc: NSViewController) -> MarkdownEditorView {
        func find(_ v: NSView) -> MarkdownEditorView? { (v as? MarkdownEditorView) ?? v.subviews.lazy.compactMap(find).first }
        return find(vc.view)!
    }

    /// 改了设置之后让订阅跑一拍（`Prefs.changes` 当场发，合并刷新的会晚一拍）。
    @MainActor private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    @MainActor func testNoteEditorFollowsFontSizeSetting() throws {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        let vc = NoteEditorController(.init(
            quote: "", initialText: "批注正文", initialTypeId: nil, hasRects: false, workspace: ws,
            noteTypes: [], usageCount: { _ in 0 },
            onSave: { _ in }, onDelete: nil, onChangeTypes: { _ in }, onCancel: {}))
        let win = host(vc)
        defer { win.close() }
        XCTAssertEqual(engineView(vc).engine.baseSize, 13, "打开时按设置的字号")

        UserDefaults.standard.set(18, forKey: NoteBubble.editorFontSizeKey)
        settle()
        XCTAssertEqual(engineView(vc).engine.baseSize, 18, "弹窗开着时改了字号：当场跟着变，不用重开")
    }

    @MainActor func testImageCaptionEditorFollowsFontSizeSetting() throws {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        let note = ImageNote(page: 0, anchor: .zero, image: "0", caption: "说明", source: .file(name: "a.png"))
        let vc = ImageNoteEditorController(note: note, info: nil, workspace: ws, onSave: { _, _ in },
                                           onDelete: {}, onView: {}, onCancel: {})
        let win = host(vc)
        defer { win.close() }
        XCTAssertEqual(engineView(vc).engine.baseSize, 13, "打开时按设置的字号")

        UserDefaults.standard.set(16, forKey: NoteBubble.editorFontSizeKey)
        settle()
        XCTAssertEqual(engineView(vc).engine.baseSize, 16, "图片说明框同一条规矩：当场跟着变")
    }
}
