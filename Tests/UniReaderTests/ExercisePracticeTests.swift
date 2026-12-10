import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 离屏验证练习页 `ExercisePracticeView` 的作答区（`ExerciseFreeAnswerView`）跟着题型显隐（`EXERCISE-PLAN.md §29`）：
/// 填空 / 主观题有作答区；选择题没有输入控件，作答区整个藏起来，不占排版（清理方案第 56 项：
/// 2026-11-14 拿掉手写后，选择题还挂着空的作答区、白占一截间距）。
final class ExercisePracticeTests: XCTestCase {
    @MainActor func testAnswerAreaFollowsKind() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let choice = ExercisePayload(stem: "选哪个", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        let fill = ExercisePayload(stem: "填 ___", options: [], answer: ["1"], blanks: 1)
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: choice),
            ExerciseDraft(seq: 1, kind: .fill, number: "2", section: "", payload: fill),
        ], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        XCTAssertEqual(deck.items.map(\.kind), [.single, .fill])

        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }

        func answerArea() -> ExerciseFreeAnswerView? {
            func find(_ n: NSView) -> ExerciseFreeAnswerView? {
                (n as? ExerciseFreeAnswerView) ?? n.subviews.lazy.compactMap(find).first
            }
            return find(v)
        }
        // 换题走用户点「上一题 / 下一题」的同一条路（`go` → 题组发 `changes` → 练习页订着、`show`）
        v.show()
        XCTAssertEqual(deck.index, 0)
        XCTAssertEqual(answerArea()?.isHidden, true, "选择题：作答区藏起来")
        v.next()
        XCTAssertEqual(deck.index, 1)
        XCTAssertEqual(answerArea()?.isHidden, false, "填空题：作答区显示")
        v.prev()
        XCTAssertEqual(answerArea()?.isHidden, true, "从填空题翻回选择题：作答区又藏起来")
    }

    /// 正文按栏宽当场量高、一遍排定（清理方案 T13 / WF 二·D.6）：排一遍之后再排，题干、选项、解析一块都不挪；
    /// 原来先按旧宽量、等引擎回调再整列重排，第一遍的位置是错的。
    @MainActor func testOneLayoutPassSettles() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let long = String(repeating: "这是一道很长的题干，要折好几行才放得下。", count: 12)
        let p = ExercisePayload(stem: long, options: [.init(key: "A", text: String(repeating: "选项甲很长 ", count: 30)),
                                                      .init(key: "B", text: "乙")],
                                answer: ["A"], answerSource: "book", explanation: String(repeating: "解析 ", count: 80))
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)],
                                   source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        _ = try deck.submit(["B"], elapsedMs: 10)   // 答错：结果、解析都露出来
        v.layoutSubtreeIfNeeded()
        func frames() -> [NSRect] { v.stemView.superview?.subviews.filter { !$0.isHidden }.map(\.frame) ?? [] }
        let first = frames()
        XCTAssertGreaterThan(v.stemView.frame.height, 40, "长题干折成了几行")
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(frames(), first, "第二遍排版什么都没挪")
        let narrowStem = v.stemView.frame.height
        // 换个宽度：一遍就按新宽排好
        win.setContentSize(NSSize(width: 900, height: 700))
        v.layoutSubtreeIfNeeded()
        let wide = frames()
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(frames(), wide, "改了宽度后第二遍也不挪")
        XCTAssertLessThan(v.stemView.frame.height, narrowStem, "栏宽了，题干折的行少了")
    }
}
