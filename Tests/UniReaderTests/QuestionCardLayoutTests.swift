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

    /// 拖标题挪位置、点标题收起（`EXERCISE-PLAN.md` 清单 195a，原写「待用户实测」）：拖完记下占纸的比例，新建卡片（重开）摆回那里；
    /// 点一下收成一行、记下，新建卡片也是收着的；换题卡片里换成那道的题干。平板那一半另算。
    @MainActor func testDragAndCollapseAreRememberedAndQuestionFollows() throws {
        let keys = ["exercise.scratch.card.x", "exercise.scratch.card.y", "exercise.scratch.card.collapsed"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } } }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        func exercise(_ stem: String) throws -> Exercise {
            let p = ExercisePayload(stem: stem, options: [], answer: [], answerSource: nil, blanks: nil, accept: nil)
            let row = LibExercise(id: UUID().uuidString, documentId: nil, page: 0, seq: 0, kind: ExerciseKind.subjective.rawValue, number: "1",
                                  section: "", payload: try p.data(), starred: false, wrong: false, source: "t", createdAt: .now, updatedAt: .now)
            return try XCTUnwrap(Exercise(row: row))
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let paper = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        win.contentView = paper
        func makeCard(_ e: Exercise) -> ExerciseQuestionCard {
            let c = ExerciseQuestionCard()
            paper.addSubview(c)
            c.set(e, label: "第 1 题")
            c.place(in: paper.bounds)
            return c
        }
        func mouse(_ c: NSView, _ t: NSEvent.EventType, _ p: NSPoint) {   // p：卡片里的点
            let e = NSEvent.mouseEvent(with: t, location: c.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch t { case .leftMouseDown: c.mouseDown(with: e); case .leftMouseDragged: c.mouseDragged(with: e); default: c.mouseUp(with: e) }
        }
        let a = try exercise("第一道题的题干。"), b = try exercise("第二道题，换了题干。")
        var card = makeCard(a)
        let o0 = card.frame.origin
        mouse(card, .leftMouseDown, NSPoint(x: 40, y: 15))
        mouse(card, .leftMouseDragged, NSPoint(x: 140, y: 95))
        mouse(card, .leftMouseUp, NSPoint(x: 140, y: 95))
        XCTAssertEqual(card.frame.minX, o0.x + 100, accuracy: 0.5, "拖标题：卡片跟着挪")
        XCTAssertEqual(card.frame.minY, o0.y + 80, accuracy: 0.5)
        let moved = card.frame.origin
        XCTAssertEqual(UserDefaults.standard.double(forKey: keys[0]), Double(moved.x / 800), accuracy: 1e-6, "记下占纸的比例")
        card.removeFromSuperview()
        card = makeCard(a)
        XCTAssertEqual(card.frame.minX, moved.x, accuracy: 0.5, "新建卡片（重开）：摆回挪到的地方")
        XCTAssertEqual(card.frame.minY, moved.y, accuracy: 0.5)

        let tall = card.frame.height
        mouse(card, .leftMouseDown, NSPoint(x: 40, y: 15))
        mouse(card, .leftMouseUp, NSPoint(x: 40, y: 15))
        card.place(in: paper.bounds)
        XCTAssertEqual(card.frame.height, 34, accuracy: 0.5, "点一下标题：收成一行")
        XCTAssertLessThan(card.frame.height, tall)
        card.removeFromSuperview()
        card = makeCard(a)
        XCTAssertEqual(card.frame.height, 34, accuracy: 0.5, "新建卡片：还是收着的")
        mouse(card, .leftMouseDown, NSPoint(x: 40, y: 15))
        mouse(card, .leftMouseUp, NSPoint(x: 40, y: 15))
        card.set(b, label: "第 2 题")
        card.place(in: paper.bounds)
        for _ in 0..<30 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }   // 只读视图换文字在下一拍
        func texts(_ v: NSView) -> [String] {
            v.subviews.flatMap { s -> [String] in
                if let m = s as? StaticMarkdownView { return [m.plainText] }
                return ((s as? NSTextField).map { [$0.stringValue] } ?? []) + texts(s)
            }
        }
        let shown = texts(card).joined(separator: "｜")
        XCTAssertTrue(shown.contains("第 2 题") && shown.contains("换了题干"), "换题：卡片换成那道的题号和题干（\(shown)）")
    }
}
