import Foundation

/// 页图出多宽（清理方案第 78 项 / T15，RD B7）：阅读区、参考窗、草稿纸页底图原来各写一套。
/// - `exact`：按需要的像素宽出（夹在下限与上限之间）——阅读区用：页宽正好对上屏幕像素，不经缩放、最清楚；
///   每停一档就是一套新图，靠「只留最近 4 档」清旧的（`ReaderView.adoptBaseWidth`）。
/// - `steps`：往上取到阶梯里第一档（超过最高档就用最高档）——参考窗、草稿纸页底图用，与平板取页图同一张阶梯
///   （`ladder`，`LANServer.pageWidthSteps` 就是它），同一本书在这几处的图能互相命中缓存。
public enum PageWidthPolicy: Equatable, Sendable {
    case exact(min: Int, cap: Int)
    case steps([Int])

    /// 平板取页图、参考窗、草稿纸页底图共用的阶梯（像素宽）。
    public static let ladder = [480, 720, 1080, 1440, 2160, 2880]

    /// 需要 `need` 像素宽时出多宽。
    public func width(for need: Double) -> Int {
        let n = Int(need.rounded())
        switch self {
        case .exact(let lo, let cap): return min(cap, max(lo, n))
        case .steps(let s): return s.first { $0 >= max(1, n) } ?? s.last ?? max(1, n)
        }
    }
}

/// 页图出完回来时写不写（迟到守门，原来阅读区与参考窗各写一遍）：
/// 是这一页眼下要的那一版 → 写；不是（宽度已变，连续缩放中）→ 只在这一页空着时先顶上，等正解替换——但颜色（夜间）
/// 与增强参数必须和眼下相符，宁可空一下也不能把亮色图压在夜间模式上。眼下不要这一页了（`current` 为 nil）→ 不写。
public enum PageSlotRule {
    public static func accept(done: RenderKey, current: RenderKey?, pageEmpty: Bool) -> Bool {
        guard let current else { return false }
        if done == current { return true }
        return pageEmpty && done.doc == current.doc && done.page == current.page
            && done.night == current.night && done.enhance == current.enhance && !done.isTile
    }
}
