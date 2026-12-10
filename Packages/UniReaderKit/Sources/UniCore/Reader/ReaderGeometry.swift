import CoreGraphics

/// 阅读区出图 / 实化 / 居中的几条纯规则（清理方案第 78 项 / T15，RD F3 F4 F5 F9：原来都写在视图里，只有自测间接覆盖）。

/// 出图优先级（F5）：`bounds` 内全部页，按离 `center` 由近及远（同距离先上后下）。
/// 🔴 `center` 先夹进 `bounds`（2026-07-27 白屏根因：不夹取时返回空数组，整批页永远发不出请求）。
public enum RenderOrder {
    public static func centerOut(center: Int, bounds: ClosedRange<Int>) -> [Int] {
        let c = min(max(center, bounds.lowerBound), bounds.upperBound)
        var order = [c]
        order.reserveCapacity(bounds.count)
        var d = 1
        while order.count < bounds.count, d <= bounds.count {
            if bounds.contains(c - d) { order.append(c - d) }
            if bounds.contains(c + d) { order.append(c + d) }
            d += 1
        }
        return order
    }
}

/// 实化范围（F4）：哪些页建图层（`visible` = 视口上下各加一屏所覆盖的页，后台窗口不加）。
public enum RealizeRange {
    /// 缩放中只扩不缩，但带上界（两个方向的坑都踩过，2026-08-29）：会收缩 → 刚还在屏幕上的页当场拆掉、下一帧又建回来（闪）；
    /// 无上界 → 缩小时并集一路涨到 74 页。所以合并结果超过「视口那一段 + 8 页」就不合并、直接跟视口。不在缩放 = 视口那一段。
    public static func next(visible: ClosedRange<Int>, current: ClosedRange<Int>, zooming: Bool) -> ClosedRange<Int> {
        guard zooming else { return visible }
        let merged = min(visible.lowerBound, current.lowerBound)...max(visible.upperBound, current.upperBound)
        return merged.count <= visible.count + 8 ? merged : visible
    }

    /// 留图范围（迟到的出图结果按它守门）：前台窗口前后各多留 2 页，后台窗口只留看得见的。
    public static func keep(visible: ClosedRange<Int>, active: Bool) -> ClosedRange<Int> {
        let m = active ? 2 : 0
        return max(0, visible.lowerBound - m)...(visible.upperBound + m)
    }
}

/// 高清贴片（F3）：放大超过基图上限后，视口那块另出一张清楚的。
public enum TilePlanner {
    /// 要出的那块（页内归一化）：视口 ∩ 页，四周外扩 15%，量化到 1/64，**往外取整**（左上往下、右下往上；四舍五入会把外扩
    /// 吃掉，放大到 3 倍多时稍一平移就得重出，2026-12-05），再夹进 0…1。视口与页不相交 = nil。
    public static func plan(visible vis: CGRect, page pf: CGRect) -> CGRect? {
        let r = vis.insetBy(dx: -vis.width * 0.15, dy: -vis.height * 0.15).intersection(pf)
        guard !r.isNull, r.width > 0.5, r.height > 0.5 else { return nil }
        func lo(_ v: CGFloat) -> CGFloat { (v * 64 + 1e-6).rounded(.down) / 64 }
        func hi(_ v: CGFloat) -> CGFloat { (v * 64 - 1e-6).rounded(.up) / 64 }
        let x0 = lo((r.minX - pf.minX) / pf.width), y0 = lo((r.minY - pf.minY) / pf.height)
        let x1 = hi((r.maxX - pf.minX) / pf.width), y1 = hi((r.maxY - pf.minY) / pf.height)
        let norm = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return norm.width > 0 && norm.height > 0 ? norm : nil
    }

    /// 已有的那张还能不能接着用：视口外扩 5% 仍在它里面，且它的像素宽与眼下该有的差不超过 2。
    /// （原来要求归一化矩形完全相等，平移超过 1/64 页就整块重渲，外扩的那 15% 等于白算，2026-12-05。）
    /// `pagePixelWidth` = 整页眼下该有的像素宽（页宽 × 屏幕倍率）。
    public static func canReuse(existing norm: CGRect, existingPixelWidth: Int, visible vis: CGRect, page pf: CGRect,
                                pagePixelWidth: CGFloat) -> Bool {
        let core = vis.insetBy(dx: -vis.width * 0.05, dy: -vis.height * 0.05).intersection(pf)
        guard !core.isNull, core.width > 0.5, core.height > 0.5 else { return false }
        let cn = CGRect(x: (core.minX - pf.minX) / pf.width, y: (core.minY - pf.minY) / pf.height,
                        width: core.width / pf.width, height: core.height / pf.height)
        let px = Int((norm.width * pagePixelWidth).rounded())
        return norm.insetBy(dx: -0.0005, dy: -0.0005).contains(cn) && abs(existingPixelWidth - px) <= 2
    }
}

/// 窄内容居中（F9，`ReaderClipView.constrainBoundsRect`）：内容比可见区窄时，可见区的左边该停在哪（够宽 = nil，不管）。
/// 🔴 clip view 自己的 `contentInsets` 已经是文档坐标，不要再除以倍率（曾经多除一次，缩小到 fit 以下居中永远不生效，2026-09-19）。
public enum CenterNarrow {
    public static func originX(boundsWidth: CGFloat, insetLeft: CGFloat, insetRight: CGFloat,
                               docMinX: CGFloat, docWidth: CGFloat) -> CGFloat? {
        let avail = boundsWidth - insetLeft - insetRight
        guard docWidth < avail else { return nil }
        return docMinX - insetLeft - (avail - docWidth) / 2
    }
}
