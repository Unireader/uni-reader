#if DEBUG
import Foundation

/// 主线程 runloop 每一拍从醒来到再睡之间的时长（含 CA 提交：观察者排在最后）。
/// 累计 = 这段时间主线程一共忙了多久；最长一拍 = 最大的那次卡顿。
final class MainBusyMeter {
    private var wake: CFAbsoluteTime = 0
    private(set) var busy: Double = 0
    private(set) var longest: Double = 0
    private(set) var turns = 0
    private lazy var observer = RunLoopTurnObserver(.allActivities) { [weak self] activity in self?.tick(activity) }

    func start() {
        wake = CFAbsoluteTimeGetCurrent()
        observer.start()
    }

    func stop() { observer.stop() }

    /// 界面测试用：眼下挂在 runloop 上的那个观察者。
    var runLoopObserver: CFRunLoopObserver? { observer.observer }

    private func tick(_ activity: CFRunLoopActivity) {
        let now = CFAbsoluteTimeGetCurrent()
        if activity == .afterWaiting {
            wake = now
        } else if activity == .beforeWaiting, wake > 0 {
            let d = now - wake
            busy += d
            longest = max(longest, d)
            turns += 1
            wake = 0
        }
    }
}
#endif
