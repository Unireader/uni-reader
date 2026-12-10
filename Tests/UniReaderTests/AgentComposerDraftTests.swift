import AppKit
import XCTest
@testable import UniReader

/// Agent 输入框草稿几个标签共用（`NATIVE-TABS-PLAN.md` §9.6 第 a 条、§10.5.1 第 4 条的草稿那一半，原写「待用户实测」）：
/// 同一工作区两扇并排的窗口，一扇里打字另一扇当场跟上；对面正在用输入法组字时不覆盖；后台（看不见）的那份不刷，
/// 切过去（`adoptDraft`，同 `AgentChatNSView.catchUp`）时装上；新开的输入框接着没发出去的字。
@MainActor
final class AgentComposerDraftTests: XCTestCase {
    private func window(_ v: NSView) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 160), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        v.frame = w.contentView!.bounds
        w.contentView?.addSubview(v)
        return w
    }

    func testDraftFollowsAcrossTabsButNotWhileComposingOrHidden() {
        let chat = AgentChat(cwd: FileManager.default.temporaryDirectory)
        let a = AgentComposerView(chat: chat), b = AgentComposerView(chat: chat), hidden = AgentComposerView(chat: chat)
        let wa = window(a), wb = window(b), wh = window(hidden)
        defer { [wa, wb, wh].forEach { $0.close() } }
        hidden.isHidden = true   // 后台标签里的那份（看不见）

        a.selfTestTextView.insertText("请帮我看", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(chat.composerDraft, "请帮我看", "一扇里打字：记进共用草稿")
        XCTAssertEqual(b.selfTestTextView.string, "请帮我看", "并排的另一扇：当场跟上")
        XCTAssertEqual(hidden.selfTestTextView.string, "", "后台（看不见）的那份：先不刷")
        hidden.isHidden = false
        hidden.adoptDraft()
        XCTAssertEqual(hidden.selfTestTextView.string, "请帮我看", "切过去：装上共用草稿")

        b.selfTestTextView.setMarkedText("di", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 4, length: 0))
        XCTAssertTrue(b.selfTestTextView.hasMarkedText(), "前提：另一扇正在组字")
        a.selfTestTextView.insertText("第三题", replacementRange: NSRange(location: 4, length: 0))
        XCTAssertTrue(b.selfTestTextView.hasMarkedText() && b.selfTestTextView.string.hasSuffix("di"), "对面组字中：不覆盖（\(b.selfTestTextView.string)）")
        // 组完字（上屏）：这一扇的字记进共用草稿，后写的为准，另一扇跟上（一个人不会两扇同时打字，这里只保证输入法不被冲掉）
        b.selfTestTextView.insertText("低", replacementRange: b.selfTestTextView.markedRange())
        XCTAssertFalse(b.selfTestTextView.hasMarkedText())
        XCTAssertEqual(chat.composerDraft, b.selfTestTextView.string, "上屏后：这一扇的字记进共用草稿")
        XCTAssertEqual(a.selfTestTextView.string, b.selfTestTextView.string, "另一扇跟上（\(a.selfTestTextView.string)）")

        let fresh = AgentComposerView(chat: chat)
        XCTAssertEqual(fresh.selfTestTextView.string, chat.composerDraft, "新开的标签：接着没发出去的字")
    }
}
