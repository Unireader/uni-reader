import CoreGraphics
import Testing
@testable import UniCore

@Suite struct PadSelectionTests {
    private func stroke(_ pts: [(Double, Double)]) -> InkStroke {
        InkStroke(page: 0, color: .defaultInk, width: 4, type: .ballpoint, points: pts.map { InkPoint($0.0, $0.1, 0.5) }, layerId: InkLayer.defaultID)
    }

    /// 和 Mac 收到后一样：单精度走一遍线，再用 `LassoRegion` 判。
    private func region(_ poly: [Double]) -> LassoRegion { LassoRegion(["poly": poly.map { Double(Float($0)) }]) }

    private func check(_ all: [InkStroke], picked: Set<Int>, half: Float, sourceLocation: SourceLocation = #_sourceLocation) {
        let sel = picked.sorted().map { all[$0] }, rest = all.indices.filter { !picked.contains($0) }.map { all[$0] }
        let r = region(PadSelection.polygon(strokes: sel, others: rest, half: half))
        #expect(Set(all.indices.filter { r.hits(all[$0]) }) == picked, sourceLocation: sourceLocation)
    }

    @Test func hitsExactlyTheSelected() {
        // 横竖交错、密密麻麻的一页：随便挑哪几笔都只圈住它们
        var g = SystemRandomNumberGenerator()
        for scale in [1.0, 5000.0] {
            let all = (0..<60).map { i in
                stroke((0..<40).map { k in
                    let t = Double(k) / 40
                    return i % 2 == 0 ? (t * scale, Double(i) / 60 * scale) : (Double(i) / 60 * scale, t * scale)
                })
            }
            for n in [1, 2, 7, 30, 60] {
                check(all, picked: Set(all.indices.shuffled(using: &g).prefix(n)), half: scale == 1 ? 2e-5 : 0.02)
            }
        }
    }

    @Test func avoidsPointsSharedWithOthers() {
        let a = stroke([(0.1, 0.1), (0.2, 0.2)]), b = stroke([(0.1, 0.1), (0.3, 0.1)])
        check([a, b], picked: [0], half: 2e-5)
        check([a, b], picked: [1], half: 2e-5)
    }

    @Test func farAndNegativeCanvasCoordinates() {
        check([stroke([(-80_000, 90_000)]), stroke([(-80_001, 90_000)]), stroke([(3, -4)])], picked: [0, 2], half: 0.02)
    }

    @Test func notesByCenterAndEmpty() {
        #expect(PadSelection.polygon(strokes: [], others: [], half: 1).isEmpty)
        let n = TextNote(page: 0, anchor: CGRect(x: 0.4, y: 0.5, width: 0, height: 0), quote: "", text: "", rects: [])
        let far = TextNote(page: 0, anchor: CGRect(x: 0.4, y: 0.6, width: 0, height: 0), quote: "", text: "", rects: [])
        let r = region(PadSelection.polygon(strokes: [stroke([(0.1, 0.1)])], others: [], centers: [CGPoint(x: 0.4, y: 0.5)], half: 2e-5))
        #expect(r.hits(n) && !r.hits(far) && r.hits(stroke([(0.1, 0.1)])) && !r.hits(stroke([(0.25, 0.3)])))
    }
}
