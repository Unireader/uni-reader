import AppKit
import XCTest
@testable import UniReader

/// 快捷键默认表（`REQUIREMENTS.md §1.5` 写的那张，R-SET-02）：默认值与文档一致；同一作用域里没有两个动作撞同一个键。
final class ShortcutDefaultsTests: XCTestCase {
    /// 文档里写的默认值（改了默认值就同时改 `REQUIREMENTS.md §1.5` 与这里）。
    private let documented: [ShortcutAction: String] = [
        .quickOpen: "⌘P", .toggleSidebar: "⌘B", .toggleInspector: "⌘I", .zoomIn: "⌘=", .zoomOut: "⌘-", .zoomFit: "⌘0",
        .addBookmark: "⌘D", .jumpBack: "⌘[", .jumpForward: "⌘]", .jumpHistory: "⌥⌘J", .gotoPage: "⌃G",
        .nightMode: "⌥⌘N", .canvasMode: "⌥⌘C", .revealInSidebar: "⇧⌘J", .refWindow: "⌥⌘R",
        .penSlot1: "⌥1", .penSlot2: "⌥2", .penSlot3: "⌥3", .penSlot4: "⌥4", .eraser: "⌥E", .pageTurn: "⌥V", .write: "⌥B",
        .writingLock: "⌥⌘L", .agentPanel: "⇧⌘K", .snipToAI: "⌥S",
        .highlightSelection: "H", .underlineSelection: "⇧H", .boxSelection: "⌥H", .strikeSelection: "⌃H", .noteFromSelection: "N",
        .keyEraser: "E", .keyWrite: "B", .keyPageTurn: "V", .keyLasso: "L", .keyLocalInk: "I", .keyTextSelect: "T",
    ]

    @MainActor func testDefaultsMatchRequirements() {
        XCTAssertEqual(Set(documented.keys), Set(ShortcutAction.allCases), "文档表与动作清单不一致：有动作没写进 REQUIREMENTS.md §1.5")
        for a in ShortcutAction.allCases {
            XCTAssertEqual(a.defaultCombo.display, documented[a], "\(a) 的默认值与文档不符")
        }
    }

    @MainActor func testNoTwoActionsShareAKeyInOneScope() {
        var seen: [String: ShortcutAction] = [:]
        for a in ShortcutAction.allCases {
            let k = "\(a.scope)|\(a.defaultCombo.display)"
            XCTAssertNil(seen[k], "\(a) 与 \(seen[k].map { "\($0)" } ?? "") 默认撞同一个键 \(a.defaultCombo.display)")
            seen[k] = a
        }
    }
}
