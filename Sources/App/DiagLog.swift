import Foundation

/// 诊断日志：**文件在不在就是开关**，平时零开销（清理方案 §2.3 第 13 条：原来 `wsLog` / `wsTime` / `PadLog` 定义在 App 入口文件
/// `UniReaderApp.swift` 里）。两条通道：工作区打开链路 `ws`（`[WS-OPEN]`）与平板链路 `pad`（`[PAD]`）。
/// 其余几支（`ZoomProbe`、`ScrollerLog`、`ProgressLog`、MCP、Agent 滚动）的去留与合并归第 2 阶段的诊断代码那一项（决策 13）。
enum DiagLog {

    // MARK: ws 通道

    /// 工作区打开链路的诊断日志（`[WS-OPEN]` 前缀）。**文件通道默认关闭**——只在日志文件已存在时才追加：
    /// ```
    /// touch ~/Library/Logs/UniReader-ws.log    # 开启
    /// rm    ~/Library/Logs/UniReader-ws.log    # 关闭
    /// ```
    /// 为什么要自建通道而不用系统日志：双击启动的 app 不挂在 Xcode 控制台下（`print` 看不到），
    /// 而 unified logging（`log show`/`log stream`）在这台机器上**抓不到本 app 的任何输出**
    /// （2026-07-29 实测：按进程过滤零条记录，连系统框架的日志都没有）。这条链路又横跨
    /// LaunchServices → AppDelegate → 通知/冷启动缓冲 → RootView → ContentView，任一环静默断掉都只
    /// 表现为「双击没反应」，已为此改错三轮——留个随时可开、平时零开销的观察窗口。答案往往是
    /// **日志里该有却没有的那一行**。
    static let wsURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/UniReader-ws.log")

    static func ws(_ msg: String) {
        NSLog("[WS-OPEN] %@", msg)   // Xcode 里跑时直接可见
        guard let h = try? FileHandle(forWritingTo: wsURL) else { return }   // 文件不存在 = 通道关闭
        defer { try? h.close() }
        let line = "\(Date.now.formatted(date: .omitted, time: .standard)) [\(ProcessInfo.processInfo.processIdentifier)] \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }

    /// 启动分段计时，写 `ws` 那条通道（`touch ~/Library/Logs/UniReader-ws.log` 开）。
    ///
    /// 冷启动「卡一下、第二次就不卡」的排查全指望它：先分清慢在**我们自己的主线程 IO**
    /// （开库/读书库/加载 PDF——工作区常在移动硬盘上，首次没有 page cache）还是 **exec 之前**
    /// （Gatekeeper 首次扫描新构建的二进制、dyld 冷绑定，与代码无关）。
    /// 后者的判据：下面这些分段加起来很短，而人感觉卡了好几秒。
    @discardableResult
    static func time<T>(_ tag: String, _ body: () throws -> T) rethrows -> T {
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { ws(String(format: "耗时 %@ %.0fms", tag, (CFAbsoluteTimeGetCurrent() - t0) * 1000)) }
        return try body()
    }

    // MARK: pad 通道

    /// 平板链路的耗时日志（`[PAD]` 前缀）：页图渲染 + **每收一笔的主线程账**（对账/落库/广播）。
    /// 开关口径同 `ws`——**文件在不在就是开关**：
    /// ```
    /// touch ~/Library/Logs/UniReader-pad.log    # 开启
    /// rm    ~/Library/Logs/UniReader-pad.log    # 关闭
    /// ```
    /// 为什么单开一支而不并进 `ws`：这条是**每张页图都写一行**的高频通道，混进工作区打开链路的
    /// 日志里会把那份冲没；而且它量的就是渲染延迟本身，所以：
    /// - **不发 `NSLog`**（unified logging 在这台机器上抓不到，还白付一次格式化）；
    /// - **写盘甩到独立队列**——`LANServer` 那条服务 queue 是串行的，日志 I/O 落在上面等于把
    ///   被测对象也算进读数里；
    /// - 关着的时候只剩一次「每秒最多一遍」的 `fileExists`，热路径上零开销。

    static let padURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/UniReader-pad.log")

    private static let queue = DispatchQueue(label: "com.xvan.UniReader.padlog", qos: .utility)
    private static var handle: FileHandle?      // 只在 queue 上碰
    /// 以下两个由 [gate] 保护：调用方不止一条线程（`LANServer` 服务 queue 的页图账 +
    /// 主线程的收笔对账账），裸静态变量在这里就是数据竞争。
    private static var checkedAt: CFAbsoluteTime = 0
    private static var isOn = false
    private static let gate = NSLock()

    /// 每张页图 / 每次收笔都会问一遍，故探盘节流到 1s 一次（开关是给人用的，秒级生效足够）。
    /// 不是 private：要先算一堆东西才拼得出那行日志的地方（`ReaderView.refreshLive` 的 `[LIVE]`）先问它。
    static var padEnabled: Bool {
        gate.lock(); defer { gate.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        if now - checkedAt > 1 {
            checkedAt = now
            let on = FileManager.default.fileExists(atPath: padURL.path)
            if on != isOn {
                isOn = on
                queue.async { handle = nil }   // 关掉/被 rm 过 → 下次写重新开句柄
            }
        }
        return isOn
    }

    static func pad(_ msg: @autoclosure () -> String) {
        guard padEnabled else { return }
        let line = "\(Date.now.formatted(date: .omitted, time: .standard)) [PAD] \(msg())\n"
        queue.async {
            if handle == nil {
                handle = try? FileHandle(forWritingTo: padURL)
                _ = try? handle?.seekToEnd()
            }
            guard let h = handle, let d = line.data(using: .utf8) else { return }
            try? h.write(contentsOf: d)
        }
    }

    /// 秒 → 毫秒的统一格式（日志里的数都是 `12.3ms` 这个样子）
    static func ms(_ seconds: CFAbsoluteTime) -> String { String(format: "%.1fms", seconds * 1000) }
}
