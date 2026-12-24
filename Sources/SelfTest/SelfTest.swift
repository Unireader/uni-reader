#if DEBUG
import AppKit

/// 自测模式（Debug 包专用，用法与边界见 `docs/SELFTEST.md`）：启动参数、跑用例的循环、看门狗。
///
/// 由 `scripts/selftest.sh` 拉起：它把 Debug 包复制成改了包名的副本（`tech.xvanturing.UniReader.selftest`），
/// 用 `open -g`（不抢前台）+ `CFFIXED_USER_HOME`（家目录换成临时目录）启动，参数 `-UniReaderSelfTest <输出目录>`。
/// App 自己：生成测试 PDF → 建临时工作区 → 导入 → 打开（`SelfTestContext.make`）→ 逐项跑用例（`SelfTestCase.all`）→ 写报告 → 退出。
///
/// 🔴 **不碰用户的鼠标和数据**：模拟输入一律直接调内部接口（平板笔迹走 `AppModel.inkBegin/inkAppend/inkEnd`，
/// 拖选把合成的 `NSEvent` 直接交给阅读区的 `readerMouseDown/Dragged/Up`），不经过系统事件队列，光标不动；
/// 工作区、偏好设置、日志都在副本自己的包名 / 临时家目录下。不开平板服务、MCP、自动更新（端口与用户开着的那个冲突）。
@MainActor
final class SelfTest {

    // MARK: - 启动

    /// 启动参数（`scripts/selftest.sh` 传）。
    struct Options {
        /// 输出目录（`-UniReaderSelfTest <目录>`）。
        let outDir: URL
        /// 报告抬头上的标签（脚本传 git 提交号，`-SelfTestLabel`）。
        let label: String
        /// 只跑这几项（`-SelfTestOnly ink,tiles`，键见 `SelfTestCase.all`）；nil = 全跑。
        let only: Set<String>?
        /// 随机用例的种子（`-SelfTestSeed <数>`，报告里写着，照填可重跑同一遍）；没给就随机取一个。
        let seed: UInt64

        init?(arguments args: [String]) {
            func value(_ flag: String) -> String? {
                guard let k = args.firstIndex(of: flag), k + 1 < args.count else { return nil }
                return args[k + 1]
            }
            guard let dir = value("-UniReaderSelfTest") else { return nil }
            outDir = URL(fileURLWithPath: dir, isDirectory: true)
            label = value("-SelfTestLabel") ?? ""
            only = value("-SelfTestOnly").map { Set($0.split(separator: ",").map(String.init)) }
            seed = value("-SelfTestSeed").flatMap(UInt64.init) ?? UInt64.random(in: 1...UInt64(UInt32.max))
        }
    }

    private(set) static var options: Options?
    static var isActive: Bool { options != nil }

    /// `applicationWillFinishLaunching` 最前面调：是自测启动就打开计数器并返回真（调用方跳过单实例守卫）。
    /// 🔴 只许在改过包名的副本里跑：偏好设置按包名存，原包名下跑会改掉用户自己的设置，
    /// 单实例守卫还会把用户开着的那个关掉。不是副本就直接退出。
    static func configure() -> Bool {
        guard let opts = Options(arguments: CommandLine.arguments) else { return false }
        guard Bundle.main.bundleIdentifier?.hasSuffix(".selftest") == true else {
            FileHandle.standardError.write(Data("自测只能在 scripts/selftest.sh 复制出来的副本里跑（包名以 .selftest 结尾）\n".utf8))
            exit(3)
        }
        options = opts
        Probe.enabled = true
        // 🔴 自测全程不碰钥匙串（副本的家目录是临时的，钥匙串却是用户真的那个）：服务器令牌只记内存、在线向量接口的密钥用空串
        MainActor.assumeIsolated { ServerAccounts.selfTestTokens = [:] }
        SemanticSearchSettings.selfTestAPIKey = ""
        FormulaRecognitionSettings.selfTestAPIKey = ""
        return true
    }

    /// `applicationDidFinishLaunching` 里调（代替平时的开服务 / 恢复窗口）。
    static func start(app: AppModel) {
        guard let opts = options else { return }
        let t = SelfTest(options: opts, app: app)
        running = t
        Task { @MainActor in await t.run() }
    }
    private static var running: SelfTest?

    /// 进程现在占多少内存（MB，活动监视器的口径）。
    nonisolated static var memoryMB: Int { MemoryDiag.footprintBytes() / 1_048_576 }

    // MARK: - 跑

    private let options: Options
    private let app: AppModel
    private let report: SelfTestReport
    private var activity: NSObjectProtocol?
    private var watchdog: DispatchSourceTimer?
    private let startedAt = Date()

    private init(options: Options, app: AppModel) {
        self.options = options
        self.app = app
        report = SelfTestReport(outDir: options.outDir)
    }

    private func run() async {
        // 自测窗口多半被用户的窗口挡着：别让系统按「看不见」给它节流（App Nap / 定时器合并）
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "UniReader 自测")
        startWatchdog()
        // 不抢前台（用户 2026-12-10 定，`AppFront`）：数一数整轮里 App 被激活了几次
        var activations = 0
        let activeWatch = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                 object: nil, queue: .main) { _ in activations += 1 }
        defer { NotificationCenter.default.removeObserver(activeWatch) }
        report.say("UniReader 自测 \(options.label)  \(Date().formatted(date: .numeric, time: .standard))")
        report.say("随机种子 \(options.seed)（重跑同一遍：scripts/selftest.sh --seed \(options.seed)）")
        report.say("内存起点 \(Self.memoryMB) MB")
        do {
            let x = try await SelfTestContext.make(app: app, outDir: options.outDir, seed: options.seed, report: report)
            let uiStore = x.ws.store   // 还原备份那一项会关掉工作区，先拿住界面那条连接（计数在连接上，关了也还在）
            // 开文档不再写库里的「打开集」（清理方案第 58 项：标签恢复只认 `TabsModel` 的记录，原来每换一篇还多一次 WAL 写）
            x.ws.flushBookkeeping()
            report.check(uiStore?.meta("open_documents") == nil, "开了文档，库里却写了「打开集」open_documents（应不写）")
            var baseline = x.scene()
            for c in SelfTestCase.ordered where options.only?.contains(c.key) ?? true {
                report.say("")
                report.say("【\(c.title)】")
                do { try await c.run(x) } catch { report.check(false, "执行出错：\(error)") }
                await x.sleep(0.3)
                if !c.closesWorkspace { baseline = await x.expectScene(baseline, after: c.key) }
            }
            // 全程：界面那条连接上没有在后台线程开过事务（要跑一阵的活该用自己的连接，清理方案 P0-1 / P0-2）
            if let store = uiStore {
                report.say("")
                report.say("【全程检查】")
                report.check(store.offMainTransactions == 0, "界面那条连接在后台线程开过 \(store.offMainTransactions) 次事务（应为 0）")
            }
            // 全程：没抢前台，开着的窗口都压在最后面那层（`AppFront`；中途手点了自测窗口也会算一次激活）
            let front = NSApp.windows.filter { $0.isVisible && $0.level.rawValue >= NSWindow.Level.normal.rawValue
                && !($0 is NSPanel) && $0.className.contains("Popover") == false }
            report.check(activations == 0, "自测期间 App 被激活了 \(activations) 次（应为 0：测试不抢前台，走 AppFront）")
            report.check(front.isEmpty, "有 \(front.count) 扇窗口不在最后面那层：\(front.map { $0.title })（应为 0）")
        } catch {
            report.check(false, "准备失败：\(error)")
        }
        report.say("")
        report.say("内存终点 \(Self.memoryMB) MB，用时 \(String(format: "%.1f", Date().timeIntervalSince(startedAt))) 秒")
        report.say("结果：\(report.passed) 通过，\(report.failed) 失败")
        finish()
    }

    private func finish() {
        let ok = report.failed == 0
        report.write(verdict: ok ? "PASS" : "FAIL")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        // 正常退出流程卡住时的兜底
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { exit(ok ? 0 : 1) }
    }

    /// 看门狗（后台线程，主线程卡死也管用）：超时或内存超限就写 `done` 退出，别把用户的机器拖住。
    private func startWatchdog() {
        let doneURL = options.outDir.appendingPathComponent("done")
        let reportURL = options.outDir.appendingPathComponent("report.txt")
        let started = startedAt
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler {
            let mb = SelfTest.memoryMB
            let secs = Date().timeIntervalSince(started)
            var why: String?
            if secs > 420 { why = "超时（\(Int(secs)) 秒）" }
            if mb > 4000 { why = "内存超限（\(mb) MB）" }
            guard let why else { return }
            try? "ABORT \(why)\n".write(to: doneURL, atomically: true, encoding: .utf8)
            if !FileManager.default.fileExists(atPath: reportURL.path) {
                try? "看门狗中止：\(why)\n（进度见 progress.log）\n".write(to: reportURL, atomically: true, encoding: .utf8)
            }
            exit(2)
        }
        t.resume()
        watchdog = t
    }
}
#endif
