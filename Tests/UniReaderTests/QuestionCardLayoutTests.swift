import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 草稿纸上浮着的题目卡片（`EXERCISE-PLAN.md §29`）：标题条在顶部。
/// 原来卡片的内容放在不翻转的材质视图里、却按左上原点摆，标题画到了卡片底部，而拖动 / 点按标题按顶部 34pt 算
/// （清理方案 P0-43 换系统玻璃外壳时发现，内容改放翻转容器）。
final class QuestionCardLayoutTests: XCTestCase {
    @MainActor func testTitleSitsInTheTopStripWhereClicksAndDragsGo() throws {
        UserDefaults.standard.removeObject(forKey: "exercise.scratch.card.collapsed")   // 展开着（收起时只剩标题条，看不出上下）
        let p = ExercisePayload(stem: "设函数 f(x) 在 [a, b] 上连续，证明它在 [a, b] 上有界。", options: [], answer: [], answerSource: nil,
                                blanks: nil, accept: nil)
        let row = LibExercise(id: UUID().uuidString, documentId: nil, page: 0, seq: 0, kind: ExerciseKind.subjective.rawValue, number: "5",
                              section: "", payload: try p.data(), starred: false, wrong: false, source: "t",
                              createdAt: .now, updatedAt: .now)
        let e = try XCTUnwrap(Exercise(row: row))
        let paper = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let card = ExerciseQuestionCard()
        paper.addSubview(card)
        card.set(e, label: "第 5 题")
        card.place(in: paper.bounds)
        card.layoutSubtreeIfNeeded()

        func labels(in v: NSView) -> [NSTextField] { v.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels(in: $0) } }
        let title = try XCTUnwrap(labels(in: card).first { $0.stringValue == "第 5 题" })
        let r = card.convert(title.bounds, from: title)
        XCTAssertGreaterThan(card.bounds.height, 34 + 20, "展开着：卡片比标题条高")
        XCTAssertLessThanOrEqual(r.maxY, 34, "标题画在顶部 34pt 的标题条里（拖动 / 点按按这一条算），实际在 \(r)")
        XCTAssertGreaterThanOrEqual(r.minY, 0)
    }
}
