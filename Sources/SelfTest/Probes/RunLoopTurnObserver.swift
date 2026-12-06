#if DEBUG
import Foundation

/// 主线程 runloop 上的一个观察者（`HandoffWatch` 与 `MainBusyMeter` 共用）：`start` 挂上、`stop` 摘下，
/// 🔴 对象释放时自己摘掉（清理方案 §2.6 / AM G.3：原来释放前忘了 `stop`，观察者留在主 runloop 上，下一拍就调进已释放的对象）。
/// 回调只持有 `handler`，不持有本对象；`handler` 里引用主人请用 `[weak …]`。
final class RunLoopTurnObserver {
    private(set) var observer: CFRunLoopObserver?
    private let activities: CFRunLoopActivity
    private let handler: (CFRunLoopActivity) -> Void

    /// `activities`：在 runloop 的哪些时刻回调（`.beforeWaiting` = 每一拍画完、要睡之前，CA 提交之后：观察者排在最后）。
    init(_ activities: CFRunLoopActivity, handler: @escaping (CFRunLoopActivity) -> Void) {
        self.activities = activities
        self.handler = handler
    }

    func start() {
        stop()
        let handler = handler
        let o = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, CFIndex.max) { _, activity in
            handler(activity)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        observer = o
    }

    func stop() {
        if let o = observer { CFRunLoopObserverInvalidate(o) }
        observer = nil
    }

    deinit { stop() }
}
#endif
