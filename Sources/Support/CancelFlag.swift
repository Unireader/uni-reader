import Foundation

/// 跨线程的「别做了」标记：发起方 `cancel()`，干活的线程隔一阵看一眼 `isCancelled`。
/// 原来文字搜索（`TextSearch.Token`）与扫描页对齐（`ScanAlignCancelFlag`）各写了一份一字不差的（清理方案 T12 / AL B3）。
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}
