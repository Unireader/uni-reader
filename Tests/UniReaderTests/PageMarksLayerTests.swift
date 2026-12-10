import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 标记层的画法（`PageMarksLayer.draw`，清理方案 80.13 拆成几个画法函数）：离屏画进位图，按像素核对落点。
final class PageMarksLayerTests: XCTestCase {
    private let size = 200

    /// 画进 RGBA 位图，返回读像素的函数（坐标左上原点，与层里一致）。
    @MainActor private func render(_ layer: PageMarksLayer) -> (Int, Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        layer.frame = CGRect(x: 0, y: 0, width: size, height: size)
        layer.draw(in: ctx)
        let bytes = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: size * size * 4))
        let w = size
        return { x, y in
            let i = (y * w + x) * 4   // 位图内存第 0 行 = 画面顶上；层自己 yDown 成左上原点，两者正好对上
            return (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
        }
    }

    @MainActor func testEmptyLayerDrawsNothing() {
        let px = render(PageMarksLayer())
        XCTAssertEqual(px(100, 100).a, 0)
    }

    @MainActor func testFillUnderlineBoxAndMatch() {
        let l = PageMarksLayer()
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        l.marks = [
            .init(rects: [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.1)], style: .fill, color: red, fillOpacity: 1),
            .init(rects: [CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.1)], style: .underline, color: blue, fillOpacity: 1),
            .init(rects: [CGRect(x: 0.6, y: 0.6, width: 0.3, height: 0.2)], style: .box, color: blue, fillOpacity: 1),
        ]
        l.matchRects = [CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.1)]
        let px = render(l)
        let fill = px(50, 30)
        XCTAssertTrue(fill.r > 200 && fill.b < 50 && fill.a > 200, "铺色：红底（\(fill)）")
        XCTAssertEqual(px(50, 70).a, 0, "铺色之外不画")
        XCTAssertEqual(px(50, 90).a, 0, "下划线那行的字面上不铺色")
        let under = (98...103).map { px(50, $0) }.max { $0.a < $1.a }!
        XCTAssertTrue(under.b > 100 && under.a > 100, "下划线画在行框底边附近（\(under)）")
        XCTAssertEqual(px(150, 140).a, 0, "方框只画边、不填里面")
        let edge = (116...122).map { px($0, 140) }.max { $0.a < $1.a }!
        XCTAssertTrue(edge.b > 100, "方框左边有线（\(edge)）")
        let hit = px(150, 30)
        XCTAssertTrue(hit.a > 30 && hit.r > hit.b, "搜索命中：淡黄（\(hit)）")
    }
}
