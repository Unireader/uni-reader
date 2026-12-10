import CoreGraphics

/// 页宽用的可用宽（清理方案第 78 项 / T15，原来阅读区 `ReaderView.fitAvail` 与参考窗 `RefPageStreamView.availWidth` 各写一份）。
/// 🔴 **按滚动视图外框算，不能用 tile 之后的视口宽**：页宽 = 视口宽会把横滚动条卡在要不要出现的边界上，其中一个稳定解是
/// 竖滚动条被页面盖住（原委见 `ReaderView.fitAvail`）。
public enum FitWidth {
    /// 外框宽 − 左右内边距 − 常驻竖滚动条那一列（覆盖式滚动条浮在内容上、不占，传 0）− 半点余量（页宽正好等于视口宽时，
    /// 一个浮点零头就能把横滚动条顶出来）。不小于 0。
    public static func available(frameWidth: CGFloat, insetLeft: CGFloat = 0, insetRight: CGFloat = 0, legacyScroller: CGFloat) -> CGFloat {
        max(0, frameWidth - insetLeft - insetRight - legacyScroller - 0.5)
    }
}
