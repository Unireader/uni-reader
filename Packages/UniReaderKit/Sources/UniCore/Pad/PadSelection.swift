import CoreGraphics

/// 输入板上的框选：线上的笔迹没有编号，移动 / 缩放 / 剪切只能带一个多边形，由 Mac 重新判定圈住了谁（`PROTOCOL.md §4.1`）。
/// 直接发用户画的那一圈不可靠——选中的挪到别的字上再挪一次，圈里就多了别人。所以按「选中的是哪几样」反过来造一个多边形：
/// 每样取自己的一个点，围一个极小的方块，方块之间用来回各走一遍的线连着（进出抵消，不圈住任何东西）。
public enum PadSelection {
    /// - others: 同一页 / 同一张纸上没选中的，选点时避开和它们重合的点。
    /// - centers: 选中的批注的锚点中心。
    /// - half: 方块半边长（页内用 2e-5，画布用 0.02）；坐标大时自动放宽到单精度分得清的程度。
    /// 返回摊平的 `[x0, y0, x1, y1, …]`（都是单精度能精确表示的数）；什么都没选 = 空。
    public static func polygon(strokes: [InkStroke], others: [InkStroke], centers: [CGPoint] = [], half: Float) -> [Double] {
        var taken = Set<SIMD2<Float>>()
        for s in others { for p in s.points { taken.insert(SIMD2(p.x, p.y)) } }
        var at = strokes.compactMap { s -> SIMD2<Float>? in
            (s.points.first { !taken.contains(SIMD2($0.x, $0.y)) } ?? s.points.first).map { SIMD2($0.x, $0.y) }
        }
        at += centers.map { SIMD2(Float($0.x), Float($0.y)) }
        var out: [Double] = [], corners: [SIMD2<Float>] = []
        func add(_ p: SIMD2<Float>) { out.append(Double(p.x)); out.append(Double(p.y)) }
        for p in at {
            let h = max(half, max(abs(p.x), abs(p.y)) * 5e-7)
            let a = SIMD2(p.x - h, p.y - h)
            corners.append(a)
            for q in [a, SIMD2(p.x + h, p.y - h), SIMD2(p.x + h, p.y + h), SIMD2(p.x - h, p.y + h), a] { add(q) }
        }
        for a in corners.dropLast().reversed() { add(a) }   // 沿原路走回去
        return out
    }
}
