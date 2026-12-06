import CoreGraphics
import Foundation

/// 正在写的那一笔只画它占的那一块（`PageLayerGroup.layoutLive` 用；2026-12-05 起整页图层只画外框）：
/// 点的外接框外扩一圈（最粗的笔型满压的半宽再留几点），按屏幕像素对齐到 64 像素格（框随笔变大时少换几次尺寸），
/// 再夹回这一行（含左右留白）的范围里。清理方案 §2.3 第 9 条从图层代码里拆出来，模块测试 `LiveInkBoxMathTests`。
public enum LiveInkBox {
    /// 对齐格（屏幕像素）。
    public static let grid: CGFloat = 64

    /// - Parameters:
    ///   - points: 这一笔的点（页内归一化 0~1）。
    ///   - strokeWidth: 线宽（点）。
    ///   - wideSize: 这一行的尺寸（页宽 + 左右各 `margin` 的留白，高 = 页高）。
    ///   - margin: 页两侧的留白（点）。
    ///   - scale: 屏幕放大倍率（对齐格按像素算）。
    /// - Returns: 在这一行坐标里的外框；nil = 没有可画的（没有点、行太窄、夹完不剩）——调用方整行画。
    public static func box(points: [InkPoint], strokeWidth: Double, wideSize: CGSize, margin: CGFloat, scale: CGFloat) -> CGRect? {
        guard !points.isEmpty, wideSize.width > margin * 2 + 1 else { return nil }
        let pw = wideSize.width - margin * 2, ph = wideSize.height
        var x0 = CGFloat.infinity, y0 = CGFloat.infinity, x1 = -CGFloat.infinity, y1 = -CGFloat.infinity
        for p in points {
            let x = CGFloat(p.x) * pw + margin, y = CGFloat(p.y) * ph
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        }
        // 外扩：最粗的笔型（钢笔）满压 ≈ 0.3 + 1.3 × 线宽，半宽之外再留几点余量
        let pad = CGFloat(strokeWidth) * 1.5 + 4, s = max(scale, 0.01)
        func down(_ v: CGFloat) -> CGFloat { (v * s / grid).rounded(.down) * grid / s }
        func up(_ v: CGFloat) -> CGFloat { (v * s / grid).rounded(.up) * grid / s }
        let bx = down(x0 - pad), by = down(y0 - pad)
        let full = CGRect(x: bx, y: by, width: up(x1 + pad) - bx, height: up(y1 + pad) - by)
            .intersection(CGRect(origin: .zero, size: wideSize))
        guard !full.isNull, full.width >= 1, full.height >= 1 else { return nil }
        return full
    }
}
