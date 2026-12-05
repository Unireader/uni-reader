import Foundation

/// 光标区域的矩形先过这一关再交给 AppKit（清理方案 P0-8）。
/// `insetBy` 把窄矩形变成 `CGRect.null`（原点无穷大），视图还没尺寸时换算出 NaN；`addCursorRect` 收到这些就抛异常、整个 App 退出
/// （PITFALLS「光标区域」，2026-11-14 崩溃）。卡片 / 选框窄到放不下抓手是正常情形，所以只是跳过这一块，不当成错误。
public enum CursorRect {
    /// 有限且非空的矩形原样返回，否则 nil。
    public static func usable(_ r: CGRect) -> CGRect? {
        guard !r.isNull, !r.isInfinite,
              r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite,
              r.width > 0, r.height > 0 else { return nil }
        return r
    }
}
