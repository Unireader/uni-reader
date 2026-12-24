#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif

/// 停手一阵才存一次 + 退出 App 时补存（清理方案 T14 / WF 一·D3、二·B.2：整页笔记与题目笔记原来各写一份——
/// 一份用 Combine `debounce`，一份用 `DispatchWorkItem`，退出补存也各订一遍通知）。
/// 「离开窗口时存」各自的时机不同（视图离开窗口 / 按 Esc），由使用方在那时调 `flush()`。
@MainActor
final class AutosaveScheduler {
    private let delay: TimeInterval
    private let save: () -> Void
    private var pending: DispatchWorkItem?
    private var quitObserver: NSObjectProtocol?

    /// `save` 每次到点 / `flush()` / 退出时调一次；有没有要存的由它自己判断（和上次存的一样就别写）。
    init(delay: TimeInterval, save: @escaping () -> Void) {
        self.delay = delay
        self.save = save
#if os(macOS)
        let leaving = NSApplication.willTerminateNotification
#else
        let leaving = UIApplication.didEnterBackgroundNotification   // 退到后台随时可能被系统结束
#endif
        quitObserver = NotificationCenter.default.addObserver(forName: leaving,
                                                              object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    deinit {
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
    }

    /// 改了一下：从现在起重新计时。
    func touch() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// 现在就存（取消排着的那一下）。
    func flush() {
        cancel()
        save()
    }

    /// 不存了（排着的那一下作废）。
    func cancel() {
        pending?.cancel()
        pending = nil
    }

    /// 还有排着没存的。
    var isPending: Bool { pending != nil }
}
