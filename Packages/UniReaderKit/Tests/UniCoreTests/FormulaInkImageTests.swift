import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import UniCore

/// 选中的笔迹画成给模型看的图（`HANDWRITING-MATH-PLAN.md §9.2`）：尺寸、留边、白底黑笔、点也画得出。
@Suite struct FormulaInkImageTests {
    private func decode(_ data: Data) throws -> (w: Int, h: Int, px: [UInt8]) {
        let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = try #require(CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return (img.width, img.height, px)
    }
    /// 从上往下数第 y 行、第 x 列是不是黑的。
    private func dark(_ i: (w: Int, h: Int, px: [UInt8]), _ x: Int, _ y: Int) -> Bool { i.px[(y * i.w + x) * 4] < 96 }

    @Test func wideSelectionFillsTheLongSideAndKeepsAMargin() throws {
        // 页宽 600、高 800；一横一竖摆成个「十」的左半边：宽 300、高 100 的范围
        let strokes = [
            InkStroke(page: 0, color: .defaultInk, width: 9, points: [InkPoint(0.1, 0.5, 1), InkPoint(0.6, 0.5, 1)]),
            InkStroke(page: 0, color: InkColor(r: 255, g: 0, b: 0, a: 0.3), width: 1, points: [InkPoint(0.1, 0.4375, 1), InkPoint(0.1, 0.5625, 1)]),
        ]
        let data = try #require(FormulaInkImage.png(strokes: strokes, pageSize: CGSize(width: 600, height: 800)))
        let img = try decode(data)
        #expect(img.w == 1024, "长边撑满 1024")
        // 内容宽 300 → 944 像素，同一比例下高 100 → 约 315，加上下留边 80
        #expect(abs(img.h - 395) <= 2, "高按同一比例（\(img.h)）")
        #expect(!dark(img, 2, 2) && !dark(img, img.w - 3, img.h - 3), "四角是白底")
        #expect(dark(img, img.w / 2, img.h / 2), "横线画出来了，而且是黑的（不带原来的浅红色）")
        #expect(dark(img, 40, img.h / 2 - 100), "竖线在左边留边处")
        #expect(!dark(img, 20, img.h / 2), "留边里没有笔迹")
    }

    @Test func aSingleDotIsDrawnAndNotBlownUpForever() throws {
        let data = try #require(FormulaInkImage.png(polylines: [[CGPoint(x: 5, y: 5)]]))
        let img = try decode(data)
        #expect(img.w == 80 && img.h == 80, "只有一个点：就是两边的留边")
        #expect(dark(img, 40, 40))
        // 很小的一划：最多放大 8 倍，不撑到 1024
        let small = try decode(try #require(FormulaInkImage.png(polylines: [[CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)]])))
        #expect(small.w == 160, "10 个单位放大 8 倍 + 留边")
    }

    @Test func nothingToDrawGivesNothing() {
        #expect(FormulaInkImage.png(polylines: []) == nil)
        #expect(FormulaInkImage.png(polylines: [[]]) == nil)
        #expect(FormulaInkImage.png(strokes: [InkStroke(page: 0, color: .defaultInk, width: 1, points: [InkPoint(0.5, 0.5, 1)])], pageSize: .zero) == nil)
    }
}
