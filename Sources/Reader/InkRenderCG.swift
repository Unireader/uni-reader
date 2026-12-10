import CoreGraphics
import Foundation
import UniCore

/// 笔迹绘制的 **CoreGraphics 版**（AppKit 阅读区用，`APPKIT-REWRITE-PLAN.md` §3）。
///
/// 四种笔型（ballpoint / fountain 压感 + 锥度、marker 恒宽平头 multiply、pencil 三道波动叠加）、
/// 中点二次曲线平滑、补末段、`strokedPath` 攒轮廓一次 fill（半透明笔不在接缝处叠深）。
/// 参数唯一来源是 `InkRender` / `PenBrushType`（与安卓端同一组）。
///
/// 坐标：调用方给映射 `map`（归一化页点 → 目标上下文里的点），上下文的 y 轴方向由调用方负责
/// （阅读区页层是 flipped 的，左上原点）。
enum InkRenderCG {

    /// 一笔。`inkScale` = 线宽倍率（阅读区传 1：页层在文档坐标里按 fit 宽画，缩放由滚动视图整体放大；
    /// 草稿纸传它自己的 zoom）。
    static func drawStroke(_ st: InkStroke, in ctx: CGContext, inkScale: CGFloat, map: (InkPoint) -> CGPoint) {
        guard !st.points.isEmpty else { return }
        let raw = st.points
        let pts = raw.map(map)
        let type = st.type, w = st.width
        func color(_ a: Double) -> CGColor {
            CGColor(srgbRed: st.color.r / 255, green: st.color.g / 255, blue: st.color.b / 255, alpha: a)
        }

        ctx.saveGState()
        defer { ctx.restoreGState() }

        if pts.count == 1 {
            let a = type == .pencil ? st.color.a * 0.6 : st.color.a
            let r = CGFloat(type.strokeWidth(pressure: raw[0].dz, base: w)) * inkScale / 2
            ctx.setFillColor(color(a))
            ctx.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2))
            return
        }

        switch type {
        case .marker: drawMarker(st, pts, in: ctx, inkScale: inkScale, color: color)
        case .pencil: drawPencil(st, raw: raw, pts, in: ctx, inkScale: inkScale, color: color)
        default: drawPen(st, raw: raw, pts, in: ctx, inkScale: inkScale, color: color)   // ballpoint / fountain
        }
    }

    /// 马克笔：恒宽平头、正片叠底，平滑后一笔描完。
    private static func drawMarker(_ st: InkStroke, _ pts: [CGPoint], in ctx: CGContext, inkScale: CGFloat,
                                   color: (Double) -> CGColor) {
        let w = st.width
        let path = smoothPath(pts)
        ctx.setBlendMode(.multiply)
        ctx.setStrokeColor(color(st.color.a))
        ctx.setLineWidth(CGFloat(w) * inkScale)
        ctx.setLineCap(.square)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
    }

    /// 铅笔：三道带波动的细线叠加，每道攒成一个轮廓再填（半透明不在接缝处叠深）。
    private static func drawPencil(_ st: InkStroke, raw: [InkPoint], _ pts: [CGPoint], in ctx: CGContext, inkScale: CGFloat,
                                   color: (Double) -> CGColor) {
        let type = st.type, w = st.width
        for pass in PenBrushType.pencilPasses {
            let combined = CGMutablePath()
            var prev: CGPoint?
            var dist: Double = 0
            for i in 0..<pts.count {
                if i > 0 {
                    let dx = Double(pts[i].x - pts[i - 1].x), dy = Double(pts[i].y - pts[i - 1].y)
                    dist += (dx * dx + dy * dy).squareRoot()
                }
                let lw = type.strokeWidth(pressure: raw[i].dz, base: w)
                let (nx, ny) = InkRender.perp(pts, i)
                let rnd = InkRender.jitter(raw[i].dx, raw[i].dy + pass.phase)
                let wobW = min(lw, PenBrushType.pencilWobbleRefWidth)
                let wob = (sin(dist * PenBrushType.pencilWobbleFreq + pass.phase) * pass.amp
                           + rnd * pass.amp * 0.7) * wobW * Double(inkScale)
                let cur = CGPoint(x: pts[i].x + nx * CGFloat(wob), y: pts[i].y + ny * CGFloat(wob))
                if let p0 = prev {
                    let seg = CGMutablePath()
                    seg.move(to: p0); seg.addLine(to: cur)
                    combined.addPath(seg.copy(strokingWithWidth: CGFloat(max(0.7, lw * pass.wScale)) * inkScale,
                                              lineCap: .round, lineJoin: .round, miterLimit: 10))
                }
                prev = cur
            }
            ctx.setFillColor(color(st.color.a * pass.alpha))
            ctx.addPath(combined)
            ctx.fillPath(using: .winding)
        }
    }

    /// 圆珠笔 / 钢笔：压感线宽 + 钢笔锥度，中点二次曲线平滑，补末段，攒成一个轮廓再填。
    private static func drawPen(_ st: InkStroke, raw: [InkPoint], _ pts: [CGPoint], in ctx: CGContext, inkScale: CGFloat,
                                color: (Double) -> CGColor) {
        let type = st.type, w = st.width
        let n = pts.count
        let col = color(st.color.a)
        let combined = CGMutablePath()
        var lastMid = pts[0], lastPt = pts[0]
        for i in 1..<n {
            let mid = CGPoint(x: (lastPt.x + pts[i].x) / 2, y: (lastPt.y + pts[i].y) / 2)
            let lw = CGFloat(type.strokeWidth(pressure: raw[i].dz, base: w)
                             * type.fountainTaper(index: i, count: n)) * inkScale
            let p = CGMutablePath()
            p.move(to: lastMid); p.addQuadCurve(to: mid, control: lastPt)
            combined.addPath(p.copy(strokingWithWidth: lw, lineCap: .round, lineJoin: .round, miterLimit: 10))
            lastMid = mid; lastPt = pts[i]
        }
        // 补末段：中点平滑链止于倒数两点的中点，末点从没连上
        let tailW = type.strokeWidth(pressure: raw[n - 1].dz, base: w)
        let lw = CGFloat(tailW * type.fountainTaper(index: n - 1, count: n)) * inkScale
        let tail = CGMutablePath()
        tail.move(to: lastMid); tail.addLine(to: lastPt)
        combined.addPath(tail.copy(strokingWithWidth: lw, lineCap: .round, lineJoin: .round, miterLimit: 10))
        ctx.setFillColor(col)
        ctx.addPath(combined)
        ctx.fillPath(using: .winding)
    }

    /// 中点二次曲线平滑链 + 补末段（marker 用）。
    static func smoothPath(_ pts: [CGPoint]) -> CGMutablePath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        var last = first
        for i in 1..<pts.count {
            let mid = CGPoint(x: (last.x + pts[i].x) / 2, y: (last.y + pts[i].y) / 2)
            path.addQuadCurve(to: mid, control: last)
            last = pts[i]
        }
        path.addLine(to: last)
        return path
    }
}
