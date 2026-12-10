import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 草稿纸 / 画板右下角的小地图（`ScratchMinimapView`）：笔迹骨架照样画得出来（短笔、长笔都在），大画板出图快。
/// 骨架原来把十几万个点连成一整条路径一次描，1640 条 / 16.8 万点的画板打开时主线程卡 5 秒多（2026-12-10 自测 `bigBoardOpen` 采样）；
/// 改成每条各描各的、点按出图像素抽稀之后，这里守着「画得出来」和「快」两头。
@MainActor
final class ScratchMinimapTests: XCTestCase {
    private func render(_ v: NSView) -> NSBitmapImageRep {
        v.layoutSubtreeIfNeeded()
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep
    }

    /// `a` 与 `b` 在 `r`（视图坐标，左上原点）里有多少像素明显不同。
    private func diff(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in r: CGRect, scale: CGFloat) -> Int {
        var n = 0
        let x0 = Int(r.minX * scale), x1 = Int(r.maxX * scale), y0 = Int(r.minY * scale), y1 = Int(r.maxY * scale)
        for y in max(0, y0)..<min(a.pixelsHigh, y1) {
            for x in max(0, x0)..<min(a.pixelsWide, x1) {
                guard let ca = a.colorAt(x: x, y: y), let cb = b.colorAt(x: x, y: y) else { continue }
                if abs(ca.brightnessComponent - cb.brightnessComponent) + abs(ca.alphaComponent - cb.alphaComponent) > 0.15 { n += 1 }
            }
        }
        return n
    }

    private func stroke(_ pts: [(Double, Double)]) -> InkStroke {
        InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint, points: pts.map { InkPoint($0.0, $0.1, 0.5) }, padId: UUID())
    }

    func testSkeletonDrawsShortAndLongStrokesAndIsFast() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 140), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let v = ScratchMinimapView(frame: NSRect(x: 0, y: 0, width: 240, height: 140))
        win.contentView?.addSubview(v)
        v.viewSize = CGSize(width: 10, height: 10)
        v.viewport = ScratchViewport()
        let empty = render(v)
        let scale = CGFloat(empty.pixelsWide) / v.bounds.width

        // 左上一笔很短（几个点挤在一起，抽稀后也得留下来），右下一笔很长很密
        let short = stroke([(0, 0), (1, 0.5), (2, 0.2), (40, 10)])
        let long = stroke((0..<6000).map { k in (600 + Double(k) * 0.15, 380 + sin(Double(k) / 40) * 20) })
        v.strokes = [short, long]
        let drawn = render(v)
        XCTAssertGreaterThan(diff(empty, drawn, in: CGRect(x: 0, y: 0, width: 60, height: 50), scale: scale), 4, "左上那一短笔画出来了")
        XCTAssertGreaterThan(diff(empty, drawn, in: CGRect(x: 120, y: 60, width: 120, height: 80), scale: scale), 40, "右下那一长笔画出来了")

        // 大画板：1640 条 × 103 点出一次骨架图（Debug 包）
        v.strokes = (0..<1640).map { i in
            let y0 = Double(i / 40) * 30, x0 = Double(i % 40) * 25
            return stroke((0..<103).map { k in (x0 + Double(k) * 0.2, y0 + sin(Double(k) / 8) * 6) })
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        _ = render(v)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        XCTAssertLessThan(ms, 400, "1640 条 / 16.9 万点出骨架图 \(Int(ms)) ms（Debug 线 400 ms；整条路径一次描时要好几秒）")
    }
}
