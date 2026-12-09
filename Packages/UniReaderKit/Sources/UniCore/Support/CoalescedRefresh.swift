import Foundation

/// 同一拍里要求刷新多次，下一拍只刷一次（清理方案 66.4 / T3 ⑥）。原来每个视图各写一份
/// 「`guard !queued; queued = true; DispatchQueue.main.async { queued = false; refresh() }`」。
/// 动作里引用视图自己时用 `[weak self]`（本对象由视图持有）。
@MainActor
public final class CoalescedRefresh {
    private let action: () -> Void
    private(set) var isPending = false

    public init(_ action: @escaping () -> Void) {
        self.action = action
    }

    /// 要求刷新：已经排上了就不再排。
    public func request() {
        guard !isPending else { return }
        isPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPending = false
            self.action()
        }
    }
}
