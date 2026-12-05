import AppKit
import UniCore

extension NSView {
    /// `addCursorRect` 的唯一入口：矩形不能用（`.null` / 无穷 / NaN / 空）就跳过这一块（清理方案 P0-8，`CursorRect.usable`）。
    /// 🔴 别直接调 `addCursorRect(`——`scripts/lint-rules.sh` 的 `cursor-rect` 规则查它。
    func addSafeCursorRect(_ rect: NSRect, cursor: NSCursor) {
        guard let r = CursorRect.usable(rect) else { return }
        addCursorRect(r, cursor: cursor)
    }
}
