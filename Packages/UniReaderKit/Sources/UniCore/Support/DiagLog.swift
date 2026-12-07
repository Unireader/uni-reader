import Foundation

/// 诊断日志：一个通道一个文件，**文件在不在就是开关**，平时零开销（清理方案第 61 项、决策 13：原来 `wsLog` / `PadLog` /
/// `ProgressLog` / `mcpLog` 各写一套，还有几支只为排一次问题加的几何打点，合成这一处；后者随问题修好删了）。
/// ```
/// touch ~/Library/Logs/UniReader-ws.log    # 开 ws 通道
/// rm    ~/Library/Logs/UniReader-ws.log    # 关
/// ```
/// 为什么自建通道而不用系统日志：双击启动的 App 不挂在 Xcode 控制台下（`print` 看不到），而 unified logging
/// （`log show` / `log stream`）在这台机器上**抓不到本 App 的任何输出**（2026-07-29 实测：按进程过滤零条记录）。
/// 偶发、事后才发现的问题（「双击没反应」「阅读进度跑飞」）没法靠复现调试，只能把现场记下来——
/// 答案往往是**日志里该有却没有的那一行**。
///
/// - 关着时：每秒最多一次 `fileExists`（开关是给人用的，秒级生效足够），消息的文字不拼。
/// - 开着时：写盘甩到一条独立的后台队列，不占调用方的线程（平板那条通道量的就是服务队列上的延迟，日志 I/O 不能算进读数里）。
/// - 调用方不止主线程（平板服务队列、后台落库、离线副本合并），状态都在锁里。
public enum DiagLog {

    enum Channel: String, CaseIterable, Sendable {
        /// 工作区打开链路（启动 / 开工作区 / 窗口 / 标签 / 侧栏 / 打开耗时 `OpenTrace`）。
        case ws
        /// 平板链路：页图渲染 + 每收一笔的主线程账（对账 / 落库 / 广播）。**每张页图一行**，所以单开一个文件，别常开。
        case pad
        /// 阅读进度：谁在什么时候把哪篇的进度写成 / 读成了什么（`DocTabModel.saveProgress`、落库读库、恢复、锚点、离线副本合并）。
        case progress
        /// MCP 服务：每个请求一行（方法 / 工具名 / 耗时 / 结果），**不记工具返回的正文**。
        case mcp

        /// 日志文件名：`UniReader-<通道>.log`。
        var fileName: String { "UniReader-\(rawValue).log" }

        /// 行前缀。
        var tag: String {
            switch self {
            case .ws: return "[WS-OPEN]"
            case .pad: return "[PAD]"
            case .progress: return "[PROG]"
            case .mcp: return "[MCP]"
            }
        }

        /// 低频的两条顺带 `NSLog`：在 Xcode 里跑时直接看得到。高频的两条不发（白付一次格式化）。
        var alsoNSLog: Bool { self == .ws || self == .mcp }
    }

    // MARK: 写

    public static func ws(_ msg: @autoclosure () -> String) { write(.ws, msg()) }
    public static func pad(_ msg: @autoclosure () -> String) { write(.pad, msg()) }
    public static func progress(_ msg: @autoclosure () -> String) { write(.progress, msg()) }
    public static func mcp(_ msg: @autoclosure () -> String) { write(.mcp, msg()) }

    /// 要先算一堆东西才拼得出那行日志的地方先问它（进度那条要先读一遍库）。
    public static var progressEnabled: Bool { isOn(.progress) }

    /// 分段计时，写 ws 通道：`耗时 <tag> 12ms`。冷启动「卡一下、第二次就不卡」靠它分清慢在我们自己的主线程 IO
    /// （开库 / 读书库 / 加载 PDF，工作区常在移动硬盘上）还是 exec 之前（Gatekeeper、dyld，与代码无关：分段加起来很短而人感觉卡了几秒）。
    @discardableResult
    public static func time<T>(_ tag: String, _ body: () throws -> T) rethrows -> T {
        guard isOn(.ws) else { return try body() }
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { ws(String(format: "耗时 %@ %.0fms", tag, (CFAbsoluteTimeGetCurrent() - t0) * 1000)) }
        return try body()
    }

    // MARK: 统一格式（日志靠肉眼扫，格式一眼对得上）

    /// 秒 → `12.3ms`。
    public static func ms(_ seconds: CFAbsoluteTime) -> String { String(format: "%.1fms", seconds * 1000) }

    /// 阅读位置：`p12+0.340`（页码对人 1 起，与界面一致；传内部 0 起的值）。
    public static func pos(_ page: Int, _ frac: Double) -> String { String(format: "p%d+%.3f", page + 1, frac) }

    /// 文档：`3f9a21c8「王道计组」`（id 取前 8 位够区分）。
    public static func doc(_ id: String?, _ title: String) -> String {
        "\(id.map { String($0.prefix(8)) } ?? "无")「\(title)」"
    }

    // MARK: 开关与写盘

    /// 日志目录。只有测试改它（换成临时目录），改了之后各通道重新探一次。
    static var directory: URL {
        get { gate.lock(); defer { gate.unlock() }; return dir }
        set { gate.lock(); dir = newValue; state = [:]; gate.unlock(); queue.sync { handles = [:] } }
    }

    static func url(_ c: Channel) -> URL { directory.appendingPathComponent(c.fileName) }

    /// 这个通道开着没有（文件在不在，每秒最多探一次）。
    static func isOn(_ c: Channel) -> Bool {
        gate.lock(); defer { gate.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        var s = state[c] ?? (checkedAt: -.infinity, on: false)
        if now - s.checkedAt > 1 {
            s.checkedAt = now
            let on = FileManager.default.fileExists(atPath: dir.appendingPathComponent(c.fileName).path)
            if on != s.on {
                s.on = on
                queue.async { handles[c] = nil }   // 关掉 / 被 rm 过 → 下次写重新开句柄
            }
            state[c] = s
        }
        return s.on
    }

    static func write(_ c: Channel, _ msg: @autoclosure () -> String) {
        guard isOn(c) else { return }
        let text = msg()
        if c.alsoNSLog { NSLog("%@ %@", c.tag, text) }
        let line = "\(Date.now.formatted(date: .omitted, time: .standard)) [\(pid)] \(c.tag) \(text)\n"
        let target = url(c)
        queue.async {
            if handles[c] == nil {
                handles[c] = try? FileHandle(forWritingTo: target)
                _ = try? handles[c]?.seekToEnd()
            }
            try? handles[c]?.write(contentsOf: Data(line.utf8))
        }
    }

    /// 等排着的写盘做完（测试读文件前用）。
    static func flush() { queue.sync {} }

    private static let pid = ProcessInfo.processInfo.processIdentifier
    private static let queue = DispatchQueue(label: "tech.xvanturing.UniReader.diaglog", qos: .utility)
    nonisolated(unsafe) private static var handles: [Channel: FileHandle] = [:]   // 只在 queue 上碰
    private static let gate = NSLock()
    nonisolated(unsafe) private static var dir = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs")   // gate 保护
    nonisolated(unsafe) private static var state: [Channel: (checkedAt: CFAbsoluteTime, on: Bool)] = [:]   // gate 保护
}
