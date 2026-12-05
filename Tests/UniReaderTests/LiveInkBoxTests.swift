import AppKit
import XCTest
import UniCore
@testable import UniReader

/// 正在写的那一笔只占外框（`PageLayerGroup.layoutLive`，2026-12-05）回归测试：
/// 小图层（paintBox）画出来的像素必须和整层画法在同一块里**逐像素一致**，四种笔型、有无画板页边都要对。
/// （由 `spike/live-ink-box-test.swift` 迁来，2026-12-05，清理方案第 51 项。）
final class LiveInkBoxTests: XCTestCase {
    @MainActor func testLiveInkBox() throws {
        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(cond, msg, file: file, line: line)
            if cond { pass += 1; print("  ✅ \(msg)") } else { fail += 1; print("  ❌ \(msg)") }
        }

        /// 照 CA 给图层的上下文画一遍（左下原点、按 scale 放大），出 RGBA 字节。
        func render(_ l: CALayer, scale: CGFloat) -> (w: Int, h: Int, px: [UInt8]) {
            let w = Int((l.bounds.width * scale).rounded()), h = Int((l.bounds.height * scale).rounded())
            var px = [UInt8](repeating: 0, count: w * h * 4)
            px.withUnsafeMutableBytes { buf in
                let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.scaleBy(x: scale, y: scale)
                l.draw(in: ctx)
            }
            return (w, h, px)
        }

        func stroke(_ type: PenBrushType, width: Double, pts: [(Double, Double, Double)]) -> InkStroke {
            InkStroke(page: 0, color: InkColor(r: 200, g: 30, b: 40, a: 0.9), width: width, type: type,
                      points: pts.map { InkPoint($0.0, $0.1, $0.2) }, layerId: UUID(), padId: nil)
        }

        let pageFrame = CGRect(x: 0, y: 1000, width: 600, height: 800)   // 页在文档里的位置（组的 frame）
        var wave: [(Double, Double, Double)] = []
        for i in 0..<120 { let t = Double(i) / 119; wave.append((0.2 + 0.4 * t, 0.3 + 0.05 * sin(t * 12), 0.3 + 0.6 * t)) }
        let cases: [(String, InkStroke, CGFloat)] = [
            ("圆珠笔 波浪线", stroke(.ballpoint, width: 2.5, pts: wave), 0),
            ("钢笔 波浪线", stroke(.fountain, width: 3, pts: wave), 0),
            ("马克笔 波浪线", stroke(.marker, width: 12, pts: wave), 0),
            ("铅笔 波浪线", stroke(.pencil, width: 2, pts: wave), 0),
            ("单点", stroke(.ballpoint, width: 4, pts: [(0.5, 0.5, 0.8)]), 0),
            ("画板页边：伸到页外", stroke(.ballpoint, width: 3, pts: [(-0.05, 0.1, 0.5), (0.1, 0.2, 0.5), (1.04, 0.3, 0.5)]), 40),
            ("贴着页边角", stroke(.fountain, width: 3, pts: [(0.0, 0.0, 0.5), (0.02, 0.01, 0.9)]), 0),
        ]
        // 2 = Retina 下 1 倍缩放；2.6 = 1.3 倍缩放（密度不是整数：外框起点按点取整会落在半个像素上，收笔那一下闪，2026-12-05）
        for scale: CGFloat in [2, 2.6] {
        print("—— 密度 \(scale)")
        for (name, st, margin) in cases {
            print("· \(name)")
            let g = PageLayerGroup()
            g.place(frame: pageFrame, margin: margin)
            g.live.strokes = [st]
            g.layoutLive(scale: scale)
            guard let box = g.live.paintBox else { check(false, "有外框"); continue }
            let ox0 = box.minX * scale, oy0 = box.minY * scale
            check(abs(ox0 - ox0.rounded()) < 1e-6 && abs(oy0 - oy0.rounded()) < 1e-6,
                  "外框起点在整像素上（\(String(format: "%.3f", ox0)), \(String(format: "%.3f", oy0))）")
            let wide = CGRect(x: -margin, y: 0, width: pageFrame.width + margin * 2, height: pageFrame.height)
            let want = box.offsetBy(dx: wide.minX, dy: 0), f = g.live.frame
            check(abs(f.minX - want.minX) < 1e-6 && abs(f.minY - want.minY) < 1e-6 && abs(f.width - want.width) < 1e-6
                  && abs(f.height - want.height) < 1e-6, "图层 frame = 外框（组坐标）")
            check(box.width * box.height < wide.width * wide.height, "外框比整层小（\(Int(box.width))×\(Int(box.height)) / \(Int(wide.width))×\(Int(wide.height))）")
            // 参照：整层画法
            let ref = PageInkLayer()
            ref.frame = wide
            ref.margin = margin
            ref.strokes = [st]
            let full = render(ref, scale: scale), part = render(g.live, scale: scale)
            // 整层图里抠出外框那一块
            let ox = Int((box.minX * scale).rounded()), oyTop = Int((box.minY * scale).rounded())
            var diff = 0, worst = 0
            for y in 0..<part.h {
                for x in 0..<part.w {
                    let fy = oyTop + y   // 位图内存第 0 行是顶行；画法已翻成 y 向下，两张图逐行对齐只差外框的偏移
                    for c in 0..<4 {
                        let a = part.px[(y * part.w + x) * 4 + c], b = full.px[(fy * full.w + ox + x) * 4 + c]
                        let d = abs(Int(a) - Int(b))
                        worst = max(worst, d)
                        if d > 1 { diff += 1 }
                    }
                }
            }
            // 外框外面不能有墨迹（透明度 > 1：边缘差 1 是坐标平移后的浮点舍入，看不出来）
            var inkTotal = 0, outside = 0
            let bx0 = ox, bx1 = ox + part.w, by0 = oyTop, by1 = oyTop + part.h
            for i in stride(from: 3, to: full.px.count, by: 4) where full.px[i] > 1 {
                inkTotal += 1
                let p = i / 4, x = p % full.w, y = p / full.w
                if x < bx0 || x >= bx1 || y < by0 || y >= by1 { outside += 1 }
            }
            // 起点在整像素上时两层逐像素对齐；剩下的是坐标平移后的浮点舍入（边缘个别像素差几级，看不出来）
            check(worst <= 8, "外框内与整层画法一致（最大差 \(worst) 级 / 255，差 >1 级的通道 \(diff) 个）")
            check(outside == 0 && inkTotal > 0, "外框外没有墨迹（整层 \(inkTotal) 像素有墨，框外 \(outside)）")
        }
        }

        print("· 清空后回到整层")
        let g = PageLayerGroup()
        g.place(frame: pageFrame, margin: 0)
        g.live.strokes = [stroke(.ballpoint, width: 2, pts: wave)]
        g.layoutLive(scale: 2)
        g.live.strokes = []
        g.layoutLive(scale: 2)
        check(g.live.paintBox == nil && g.live.frame == CGRect(origin: .zero, size: pageFrame.size), "没有笔了 → 图层回到整层、不带外框")

        print("\n\(pass) 通过，\(fail) 失败")
    }
}
