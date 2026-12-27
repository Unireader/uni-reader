import Foundation
import Testing
@testable import UniCore

/// 框原题区域的规则（Mac 与 iOS 共用）。
@Suite struct ExerciseRegionDraftTests {
    @Test func opensWhatWasSaved() {
        let d = ExerciseRegionDraft(page: 4, pageCount: 30, region: [0.1, 0.2, 0.5, 0.3], next: [[0, 0, 1, 0.5]], skip: [0])
        #expect(d.maxPages == 4 && d.shown == 2 && d.skipped == [true, false, false, false])
        let r = d.result
        #expect(r.region == [0.1, 0.2, 0.5, 0.3] && r.next == [[0, 0, 1, 0.5]] && r.skip == [0])
        // 没有起始页的框：后面几页与「不显示」都不算
        let none = ExerciseRegionDraft(page: 4, pageCount: 30, region: nil, next: [[0, 0, 1, 1]], skip: [0])
        #expect(none.shown == 1 && none.boxes.allSatisfy { $0 == nil } && !none.skipped.contains(true) && !none.canSave)
    }

    @Test func pagesStopAtTheEnd() {
        #expect(ExerciseRegionDraft(page: 28, pageCount: 30, region: nil, next: nil, skip: nil).maxPages == 2)
        #expect(ExerciseRegionDraft(page: 29, pageCount: 30, region: nil, next: nil, skip: nil).maxPages == 1)
        #expect(ExerciseRegionDraft(page: 5, pageCount: 0, region: nil, next: nil, skip: nil).maxPages == 1)
    }

    @Test func addingPagesKeepsBoxes() {
        var d = ExerciseRegionDraft(page: 0, pageCount: 30, region: [0.1, 0.6, 0.7, 0.4], next: nil, skip: nil)
        d.setShown(2)
        #expect(d.boxes[1] == CGRect(x: 0.1, y: 0.03, width: 0.7, height: 0.3))
        let mine = CGRect(x: 0, y: 0, width: 1, height: 0.2)
        d.boxes[1] = mine
        d.setShown(1)
        #expect(d.result.next == nil)
        d.setShown(9)
        #expect(d.shown == 4 && d.boxes[1] == mine)
    }

    @Test func needsOnePageWithABox() {
        var d = ExerciseRegionDraft(page: 0, pageCount: 2, region: nil, next: nil, skip: nil)
        d.setShown(2)
        #expect(!d.canSave)            // 起始页没框
        d.skipped[0] = true
        #expect(d.canSave && d.result.region == [0, 0, 1, 1] && d.result.skip == [0])
        d.skipped[1] = true
        #expect(!d.canSave)            // 一页都不显示
        d.setShown(1)
        #expect(!d.canSave)
        d.boxes[0] = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        #expect(d.canSave && d.result.skip == nil)   // 只有一页时「不显示」不算数
    }

    @Test func dragging() throws {
        let start = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), box = CGRect(x: 100, y: 100, width: 200, height: 200)
        func drag(_ x: CGFloat, _ y: CGFloat) -> ExerciseRegionDrag? { ExerciseRegionDrag(at: CGPoint(x: x, y: y), box: box, slack: 20, start: start) }
        #expect(drag(50, 200) == nil)
        let move = try #require(drag(200, 200))
        #expect(move.moved(0.1, -0.1) == CGRect(x: 0.35, y: 0.15, width: 0.5, height: 0.5))
        #expect(move.moved(9, 9) == CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        let corner = try #require(drag(310, 90))     // 右上角，框外一点也算
        #expect(corner.right && corner.top && !corner.left && !corner.bottom)
        #expect(corner.moved(0.125, -0.125) == CGRect(x: 0.25, y: 0.125, width: 0.625, height: 0.625))
        #expect(corner.moved(9, -9) == CGRect(x: 0.25, y: 0, width: 0.75, height: 0.75))
        let edge = try #require(drag(100, 200))      // 左边：上下不动，拖过头不翻面
        let r = edge.moved(9, 9)
        #expect(r.minY == 0.25 && r.height == 0.5 && r.maxX == 0.75 && abs(r.width - ExerciseRegionDrag.minSide) < 1e-9)
        // 很小的框：中间仍能按住挪动
        let tiny = try #require(ExerciseRegionDrag(at: CGPoint(x: 10, y: 10), box: CGRect(x: 0, y: 0, width: 20, height: 20), slack: 22, start: start))
        #expect(!tiny.left && !tiny.right && !tiny.top && !tiny.bottom)
    }
}
