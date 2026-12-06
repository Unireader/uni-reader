import CoreGraphics
import Foundation
import Testing
@testable import UniCore

/// 正在写的那一笔的外框（`LiveInkBox.box`，清理方案 §2.3 第 9 条从图层代码里拆出来）。图层怎么用它在界面测试 `LiveInkBoxTests`。
@Suite struct LiveInkBoxMathTests {
    private let wide = CGSize(width: 640, height: 900), margin: CGFloat = 20

    @Test func boxCoversThePointsWithPaddingAlignedToTheGrid() throws {
        let pts: [InkPoint] = [InkPoint(0.30, 0.40, 0.5), InkPoint(0.35, 0.42, 0.5)]
        let scale: CGFloat = 2
        let b = try #require(LiveInkBox.box(points: pts, strokeWidth: 4, wideSize: wide, margin: margin, scale: scale))
        let pw = wide.width - margin * 2
        let x0 = 0.30 * pw + margin, x1 = 0.35 * pw + margin, y0 = 0.40 * wide.height, y1 = 0.42 * wide.height
        let pad: CGFloat = 4 * 1.5 + 4
        #expect(b.minX <= x0 - pad && b.maxX >= x1 + pad && b.minY <= y0 - pad && b.maxY >= y1 + pad, "盖住点和外扩的一圈：\(b)")
        let cell = LiveInkBox.grid / scale
        for v in [b.minX, b.minY, b.width, b.height] {
            #expect(abs((v / cell).rounded() - v / cell) < 1e-9, "按屏幕像素对齐到 64 像素格（\(v)）")
        }
        #expect(b.width < wide.width / 2, "只占一小块，不是整行")
    }

    @Test func boxIsClippedToTheRow() throws {
        let b = try #require(LiveInkBox.box(points: [InkPoint(0, 0, 1), InkPoint(1, 1, 1)], strokeWidth: 10,
                                            wideSize: wide, margin: margin, scale: 1))
        #expect(b == CGRect(origin: .zero, size: wide), "写满整页：夹回这一行，不出界")
    }

    @Test func nothingToDrawFallsBackToTheWholeRow() {
        #expect(LiveInkBox.box(points: [], strokeWidth: 2, wideSize: wide, margin: margin, scale: 1) == nil, "没有点")
        #expect(LiveInkBox.box(points: [InkPoint(0.5, 0.5, 1)], strokeWidth: 2, wideSize: CGSize(width: 40, height: 900),
                               margin: margin, scale: 1) == nil, "行比两侧留白还窄")
    }
}
