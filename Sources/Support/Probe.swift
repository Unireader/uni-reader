import Foundation

/// 自测模式（`Sources/SelfTest/`，只在 Debug 包里有，见 `docs/SELFTEST.md`）用的计数器：
/// 在热路径上记「这件事发生了几次 / 累计多少」，自测脚本前后各取一次，断言「写一笔不该让窗口标题刷新几百次」这类事。
///
/// 平时（正式包、普通 Debug 运行）`enabled` 恒为假，`hit` 第一行就返回；只有自测模式启动时打开。
/// 键用固定的字符串字面量（`"pane.refresh"`），一处埋点一个键，含义写在埋点那一行旁边。
enum Probe {
    /// 只在 `SelfTest.configure()` 里置真（启动早期、主线程），之后不再改。
    static var enabled = false
    private static let lock = NSLock()
    private static var counts: [String: Int] = [:]
    private static var notes: [String] = []

    @inline(__always) static func hit(_ key: String, _ n: Int = 1) {
        guard enabled else { return }
        lock.lock()
        counts[key, default: 0] += n
        lock.unlock()
    }

    /// 给一段代码计时：打开时记次数（`key`）与累计微秒（`key.us`）；平时直接跑 `body`。
    @inline(__always) @discardableResult
    static func time<T>(_ key: String, _ body: () throws -> T) rethrows -> T {
        guard enabled else { return try body() }
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { hit(key); hit(key + ".us", Int((CFAbsoluteTimeGetCurrent() - t0) * 1_000_000)) }
        return try body()
    }

    /// 记一行细节（自测失败时打出来看「为什么来了这一次」）。文字只在打开时才拼，平时零开销。最多留 200 行。
    static func note(_ text: @autoclosure () -> String) {
        guard enabled else { return }
        let t = text()
        lock.lock()
        if notes.count < 200 { notes.append(t) }
        lock.unlock()
    }

    /// 取走到目前为止记的细节并清空。
    static func takeNotes() -> [String] {
        lock.lock()
        defer { notes = []; lock.unlock() }
        return notes
    }

    /// 取走到目前为止的计数并清零。
    static func take() -> [String: Int] {
        lock.lock()
        defer { counts = [:]; lock.unlock() }
        return counts
    }
}
