#if DEBUG
import AppKit
import PDFKit
import UniCore
import UniStore

/// 自测模式（Debug 包专用，用法与边界见 `docs/SELFTEST.md`）。
///
/// 由 `scripts/selftest.sh` 拉起：它把 Debug 包复制成改了包名的副本（`tech.xvanturing.UniReader.selftest`），
/// 用 `open -g`（不抢前台）+ `CFFIXED_USER_HOME`（家目录换成临时目录）启动，参数 `-UniReaderSelfTest <输出目录>`。
/// App 自己：生成测试 PDF → 建临时工作区 → 导入 → 打开 → 逐项跑用例 → 写报告 → 退出。
///
/// 🔴 **不碰用户的鼠标和数据**：模拟输入一律直接调内部接口（平板笔迹走 `AppModel.inkBegin/inkAppend/inkEnd`，
/// 拖选把合成的 `NSEvent` 直接交给阅读区的 `readerMouseDown/Dragged/Up`），不经过系统事件队列，光标不动；
/// 工作区、偏好设置、日志都在副本自己的包名 / 临时家目录下。不开平板服务、MCP、自动更新（端口与用户开着的那个冲突）。
@MainActor
final class SelfTest {

    // MARK: - 启动

    /// 输出目录（`-UniReaderSelfTest <目录>`）；nil = 不是自测启动。
    private(set) static var outDir: URL?
    static var isActive: Bool { outDir != nil }
    /// 报告抬头上的标签（脚本传 git 提交号，`-SelfTestLabel`）。
    private static var label = ""
    /// 只跑这几项（`-SelfTestOnly ink,tiles`，用例的键见 `cases`）；nil = 全跑。
    private static var only: Set<String>?

    /// `applicationWillFinishLaunching` 最前面调：是自测启动就打开计数器并返回真（调用方跳过单实例守卫）。
    /// 🔴 只许在改过包名的副本里跑：偏好设置按包名存，原包名下跑会改掉用户自己的设置，
    /// 单实例守卫还会把用户开着的那个关掉。不是副本就直接退出。
    static func configure() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-UniReaderSelfTest"), i + 1 < args.count else { return false }
        guard Bundle.main.bundleIdentifier?.hasSuffix(".selftest") == true else {
            FileHandle.standardError.write(Data("自测只能在 scripts/selftest.sh 复制出来的副本里跑（包名以 .selftest 结尾）\n".utf8))
            exit(3)
        }
        outDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        func value(_ flag: String) -> String? {
            guard let k = args.firstIndex(of: flag), k + 1 < args.count else { return nil }
            return args[k + 1]
        }
        label = value("-SelfTestLabel") ?? ""
        only = value("-SelfTestOnly").map { Set($0.split(separator: ",").map(String.init)) }
        Probe.enabled = true
        return true
    }

    /// `applicationDidFinishLaunching` 里调（代替平时的开服务 / 恢复窗口）。
    static func start(app: AppModel) {
        guard let out = outDir else { return }
        let t = SelfTest(out: out, app: app)
        running = t
        Task { @MainActor in await t.run() }
    }
    private static var running: SelfTest?

    // MARK: - 跑

    private let out: URL
    private let app: AppModel
    private var report: [String] = []
    private var pass = 0, fail = 0
    private var progress: FileHandle?
    private var activity: NSObjectProtocol?
    private let startedAt = Date()

    private init(out: URL, app: AppModel) {
        self.out = out
        self.app = app
    }

    /// 一项用例：键（`-SelfTestOnly` 用）、标题、本体。
    private struct Case {
        let key: String
        let title: String
        let body: @MainActor (Ctx) async throws -> Void
    }

    private var cases: [Case] {
        [
            Case(key: "ink", title: "平板写字（每个笔点不惊动整扇窗口；正在写的那一笔只画外框）", body: caseInk),
            Case(key: "inkHandoff", title: "按手写节奏连写（收笔交接时这一笔一直在屏幕上）", body: caseInkHandoff),
            Case(key: "inkBatch", title: "一次改一大批笔迹（框选移动 / 擦除：落库对账在主线程花多久）", body: caseInkBatch),
            Case(key: "inspector", title: "Inspector（收起时不刷新；翻页只改进度；「今天」页不跟着写字查库）", body: caseInspector),
            Case(key: "tiles", title: "放大后平移（贴片盖得住就不重新出图）", body: caseTiles),
            Case(key: "marks", title: "标记层与拖选（滚动停下 / 拖选不重画标记层位图）", body: caseMarks),
            Case(key: "frame", title: "拖动窗口（停手才存位置）", body: caseWindowFrame),
            Case(key: "thumbs", title: "缩略图（用现成页高；只改高度不重报行高）", body: caseThumbs),
            Case(key: "inkFullPage", title: "在写满字的页上接着写（收笔时整页重画花多少，只量不判）", body: caseInkFullPage),
            Case(key: "scrollInk", title: "连续滚过写满字的页（主线程画笔迹花多少）", body: caseScrollInk),
            Case(key: "wheelZoom", title: "⌘+滚轮缩放（缩放中不拆页、不在主线程画笔迹、不排队出图）", body: caseWheelZoom),
            Case(key: "liveOnNewPage", title: "跳到正在写的那一页（新实化的页上「正在写」那层不先按整页画）", body: caseLiveOnNewPage),
            Case(key: "exercise", title: "做习题（答对一道新题只改侧栏那几行的数，不整棵重建）", body: caseExercise),
            Case(key: "search", title: "全工作区搜索（主线程只抄来源清单，不逐本书查文件位置）", body: caseSearch),
            Case(key: "findInDoc", title: "在文档里查找（⌘F 的结果在主线程上写进会话、跳过去）", body: caseFindInDoc),
            Case(key: "matchPulse", title: "当前搜索命中闪烁（每帧只改那一处的矢量层，不重画标记层整页位图）", body: caseMatchPulse),
            Case(key: "import", title: "一次导入 12 本（每本只重读书单，不重扫笔记目录）", body: caseImport),
            Case(key: "persistRetry", title: "写库失败（失败的那条不算已存，下次改动时补写）", body: casePersistRetry),
            Case(key: "smoke", title: "冒烟（整本翻一遍、缩放来回）", body: caseSmoke),
            Case(key: "mirrorPush", title: "离线副本（开着三个标签，切到后台只推一次）", body: caseMirrorPush),
            Case(key: "mirrorMerge", title: "离线副本合并回来（开着的文档跟着库重读，删掉的批注不会被写回去）", body: caseMirrorMerge),
            Case(key: "inkCompaction", title: "打开时整理笔迹（在自己的连接上跑，期间主线程写库不卡）", body: caseInkCompaction),
            // 会新开一个画板标签，放最后（别的用例都在 PDF 那个标签上做）
            Case(key: "boardBatch", title: "画板一次改一大批笔迹（一次对账一个事务）", body: caseBoardBatch),
            Case(key: "scratchPanEmpty", title: "平移空着的画板（正在写 / 分页 / 框选这几张全屏图层没内容就不重画）", body: caseScratchPanEmpty),
            Case(key: "mdEmbed", title: "Markdown 自动保存（只有嵌了存的那篇的笔记才重画嵌入）", body: caseMarkdownEmbed),
            // 会新开几个标签（各是一扇窗口），用完关掉
            Case(key: "mcpSchemas", title: "MCP「现在开着什么」（每种标签的 get_state / get_current_view 都符合声明的结构；Agent 认得出是什么标签）", body: caseMCPSchemas),
            Case(key: "leaveContent", title: "标签换走（改开笔记 / 文件找不到）时不留上一篇的内容哈希与 OCR 文字", body: caseLeaveContent),
            Case(key: "highlightUndo", title: "高亮进撤销栈（铺 / 改色 / 改画法 / 删都撤得回、重做得了，库里的行跟着变）", body: caseHighlightUndo),
            Case(key: "sharedTabKeepsUnsaved", title: "共用标签里的笔记没存上时，点同目录的另一篇另开标签（编辑区不拆、正文不丢）", body: caseSharedTabKeepsUnsaved),
            // 会关掉工作区（换了库文件），必须放在最后
            Case(key: "backupRestore", title: "备份与还原（还原后磁盘上的库就是那份备份；还原点在；不留临时文件）", body: caseBackupRestore),
        ]
    }

    private func run() async {
        // 自测窗口多半被用户的窗口挡着：别让系统按「看不见」给它节流（App Nap / 定时器合并）
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "UniReader 自测")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: out.appendingPathComponent("progress.log").path, contents: nil)
        progress = try? FileHandle(forWritingTo: out.appendingPathComponent("progress.log"))
        startWatchdog()
        say("UniReader 自测 \(Self.label)  \(Date().formatted(date: .numeric, time: .standard))")
        say("内存起点 \(Self.footprintMB()) MB")
        do {
            let ctx = try await setUp()
            let uiStore = ctx.ws.store   // 最后一项还原备份会关掉工作区，先拿住界面那条连接（计数在连接上，关了也还在）
            for c in cases where Self.only?.contains(c.key) ?? true {
                say("")
                say("【\(c.title)】")
                do { try await c.body(ctx) } catch { check(false, "执行出错：\(error)") }
                await sleep(0.3)
            }
            // 全程：界面那条连接上没有在后台线程开过事务（要跑一阵的活该用自己的连接，清理方案 P0-1 / P0-2）
            if let store = uiStore {
                say("")
                say("【全程检查】")
                check(store.offMainTransactions == 0, "界面那条连接在后台线程开过 \(store.offMainTransactions) 次事务（应为 0）")
            }
        } catch {
            check(false, "准备失败：\(error)")
        }
        say("")
        say("内存终点 \(Self.footprintMB()) MB，用时 \(String(format: "%.1f", Date().timeIntervalSince(startedAt))) 秒")
        say("结果：\(pass) 通过，\(fail) 失败")
        finish(aborted: nil)
    }

    private func finish(aborted: String?) {
        let text = report.joined(separator: "\n") + "\n"
        try? text.write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let verdict = aborted.map { "ABORT \($0)" } ?? (fail == 0 ? "PASS" : "FAIL")
        try? (verdict + "\n").write(to: out.appendingPathComponent("done"), atomically: true, encoding: .utf8)
        let code: Int32 = fail == 0 && aborted == nil ? 0 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        // 正常退出流程卡住时的兜底
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { exit(code) }
    }

    /// 看门狗（后台线程，主线程卡死也管用）：超时或内存超限就写 `done` 退出，别把用户的机器拖住。
    private func startWatchdog() {
        let doneURL = out.appendingPathComponent("done")
        let reportURL = out.appendingPathComponent("report.txt")
        let started = startedAt
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler {
            let mb = SelfTest.footprintMB()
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
    private var watchdog: DispatchSourceTimer?

    // MARK: - 记录

    private func say(_ line: String) {
        report.append(line)
        progress?.write(Data((line + "\n").utf8))
    }

    private func check(_ ok: Bool, _ msg: String) {
        if ok { pass += 1 } else { fail += 1 }
        say("  \(ok ? "✅" : "❌") \(msg)")
    }

    private func metric(_ msg: String) { say("  · \(msg)") }

    private func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    /// 等条件成立（每 50ms 看一次），超时返回假。
    private func wait(_ timeout: Double, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            await sleep(0.05)
        }
        return cond()
    }

    /// 整页笔迹层在主线程上整页画了几次（画成位图 `ink.layer.render` + 万一走了现画那条路 `ink.layer.draw`）。
    private static func fullRenders(_ c: [String: Int]) -> Int { (c["ink.layer.render"] ?? 0) + (c["ink.layer.draw"] ?? 0) }

    private static func ms(since t: Date) -> String { "\(Int(Date().timeIntervalSince(t) * 1000))ms" }

    nonisolated static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ s: String) { description = s }
    }

    // MARK: - 准备

    /// 用例共用的现场。阅读区视图每次现取（窗格可能重建它）。
    @MainActor struct Ctx {
        let c: ReaderWindowController
        let ws: WorkspaceManager
        let docId: String
        let pageCount: Int
        var s: DocSession { c.tabs.tab.session }
        func rv() throws -> ReaderView {
            guard let v = c.selfTestReaderView else { throw Failure("阅读区不在") }
            return v
        }
    }

    private func setUp() async throws -> Ctx {
        let data = out.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let pdfURL = data.appendingPathComponent("selftest-200.pdf")
        let t0 = Date()
        try Fixtures.makeTextPDF(at: pdfURL, pages: 200)
        metric("生成测试 PDF（200 页文字）\(Self.ms(since: t0))")

        let wsPath = data.appendingPathComponent("SelfTest.unrd").path
        let t1 = Date()
        let made = try MCPFacade.shared.createWorkspace(path: wsPath, activate: false)
        guard let wid = made["window_id"] as? String else { throw Failure("建工作区没有返回窗口") }
        let imp = try await MCPTools.importPDF(path: pdfURL.path, workspacePath: wsPath, group: nil)
        guard let docId = (imp["document"] as? MCPObject)?["id"] as? String else { throw Failure("导入没有返回文档") }
        let opened = try MCPFacade.shared.openDocument(documentId: docId, workspacePath: wsPath, windowId: wid,
                                                        page: 1, activate: false)
        let c = try MCPFacade.shared.controller(windowId: opened["window_id"] as? String ?? wid)
        c.window?.setFrame(NSRect(x: 40, y: 60, width: 1280, height: 860), display: true)
        let ready = await wait(20) {
            guard let v = c.selfTestReaderView else { return false }
            return v.didSetup && !v.groups.isEmpty && v.images[v.session.currentPageIndex] != nil
        }
        check(ready, "建工作区 → 导入 → 打开，阅读区出了首屏页图（\(Self.ms(since: t1))）")
        guard ready, let ws = WorkspaceRegistry.shared.openManagers.first(where: { $0.document(id: docId) != nil }) else {
            throw Failure("阅读区没就绪")
        }
        await sleep(0.5)
        return Ctx(c: c, ws: ws, docId: docId, pageCount: c.tabs.tab.session.pdf?.pageCount ?? 0)
    }

    // MARK: - 共用动作

    /// 画几笔（每笔 60 点，8ms 一点 ≈ 平板 125Hz），回传笔点数。
    @discardableResult
    private func drawStrokes(_ x: Ctx, count: Int, row0: Int = 0) async -> Int {
        let s = x.s, page = s.currentPageIndex, n = 60
        var points = 0
        for k in 0..<count {
            let y0 = 0.12 + Double((row0 + k) % 16) * 0.05
            func pt(_ i: Int) -> InkPoint {
                let t = Double(i) / Double(n - 1)
                return InkPoint(0.15 + 0.5 * t, y0 + 0.012 * sin(t * 18), 0.4 + 0.3 * t)
            }
            app.inkBegin(in: s, page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: [pt(0)])
            for i in 1..<n {
                app.inkAppend([pt(i)], in: s)
                points += 1
                await sleep(0.008)
            }
            app.inkEnd(in: s)
            await sleep(0.06)
        }
        return points
    }

    /// 跳到某页并等阅读区报到位。
    private func goto(_ x: Ctx, page: Int) async -> Bool {
        x.s.jump(page: page, frac: 0, kind: .toc, label: "自测", origin: "selftest")
        let ok = await wait(5) { x.s.currentPageIndex == page }
        await sleep(0.4)
        return ok
    }

    /// 竖着滚一段（占视口高的比例），等停手后的补渲跑完。
    private func pan(_ rv: ReaderView, by frac: CGFloat, settle: Double = 0.35) async {
        var o = rv.clipView.bounds.origin
        o.y += rv.clipView.bounds.height * frac
        rv.scrollClip(to: o)
        await sleep(settle)
    }

    private func progressText(_ x: Ctx, page: Int) -> String {
        let n = x.ws.document(id: x.docId)?.pageCount ?? x.pageCount
        let cur = min(page + 1, max(1, n))
        let pct = n > 0 ? Int((Double(cur) / Double(n) * 100).rounded()) : 0
        return "\(cur) / \(n) · \(pct)%"
    }

    // MARK: - 用例

    private func caseInk(_ x: Ctx) async throws {
        let rv = try x.rv()
        let s = x.s
        let page = s.currentPageIndex
        let before = s.strokes.count
        let pageBefore = s.strokes.filter { $0.page == page }.count
        let dbBefore = (try? x.ws.store?.inkCount(documentId: x.docId)) ?? 0
        let strokes = 8
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        let points = await drawStrokes(x, count: strokes)
        meter.stop()
        let c = Probe.take()
        await sleep(1.0)   // 等落库对账

        check(s.strokes.count == before + strokes, "\(strokes) 笔都进了会话（\(s.strokes.count - before)）")
        let dbAfter = (try? x.ws.store?.inkCount(documentId: x.docId)) ?? 0
        check(dbAfter == dbBefore + strokes, "\(strokes) 笔都落了库（\(dbAfter - dbBefore)）")
        let limit = strokes * 3
        for (key, name) in [("pane.refresh", "阅读窗格整体刷新"), ("window.title", "窗口标题刷新"), ("sidebar.sync", "侧栏摆选中")] {
            let n = c[key] ?? 0
            check(n <= limit, "\(name) \(n) 次（≤ \(limit)；这期间 \(points) 个笔点）")
        }
        check((c["inspector.refresh"] ?? 0) == 0, "Inspector 收起着：刷新 \(c["inspector.refresh"] ?? 0) 次（应为 0）")
        let draws = c["ink.live.draw"] ?? 0, px = c["ink.live.px"] ?? 0
        check(draws >= points / 2, "正在写的那一笔跟着画了（\(draws) 次 / \(points) 个点）")
        if let g = rv.groups[page] {
            let pagePx = Int(g.ink.bounds.width * g.ink.bounds.height * g.ink.contentsScale * g.ink.contentsScale)
            let avg = px / max(1, draws)
            check(avg * 5 < pagePx, "每次只画这一笔的外框：平均 \(avg / 1000)K 像素，整页 \(pagePx / 1000)K 像素")
        } else {
            check(false, "当前页的图层组不在")
        }
        check(rv.groups.values.allSatisfy { $0.live.strokes.isEmpty && $0.live.contents == nil }, "收笔后「正在写」那层清空")
        metric(String(format: "主线程：%d 个笔点共忙 %.0fms（每点 %.2fms），最长一拍 %.1fms，%d 拍",
                      points, meter.busy * 1000, meter.busy * 1000 / Double(max(1, points)), meter.longest * 1000, meter.turns))
        // 这一页原本没有笔迹时，第一笔整页画一次（没有可以补画的底图）
        let firstOnBlank = pageBefore == 0 ? 1 : 0
        check(Self.fullRenders(c) <= firstOnBlank && (c["ink.layer.append"] ?? 0) >= strokes - firstOnBlank,
              "收笔只补画新的一笔：补画 \(c["ink.layer.append"] ?? 0) 次，整页重画 \(Self.fullRenders(c)) 次（应 ≤ \(firstOnBlank)）")
    }

    /// 用户 2026-12-05 报「写几笔就有一笔闪一下」：按真实节奏连写，每一拍画完后核对屏幕上该有的笔都在。
    private func caseInkHandoff(_ x: Ctx) async throws {
        let rv = try x.rv()
        _ = await goto(x, page: 60)
        for zoomTarget in [1.0, 1.3] {
            if abs(rv.zoom - zoomTarget) > 0.01 {
                let b = rv.clipView.bounds
                _ = rv.commandWheel(factor: zoomTarget / rv.zoom, docPoint: NSPoint(x: b.midX, y: b.midY))
                _ = await wait(5) { !rv.isZooming }
                await sleep(0.8)
            }
            let s = x.s, page = s.currentPageIndex
            let watch = HandoffWatch(rv: rv, page: page)
            watch.start()
            _ = Probe.take()
            var rng = SystemRandomNumberGenerator()
            let strokes = 40
            for k in 0..<strokes {
                let y0 = 0.08 + Double(k % 20) * 0.042, x0 = k < 20 ? 0.1 : 0.55
                let n = Int.random(in: 12...45, using: &rng)
                func pt(_ i: Int) -> InkPoint {
                    let t = Double(i) / Double(n - 1)
                    return InkPoint(x0 + 0.3 * t, y0 + 0.01 * sin(t * 14 + Double(k)), 0.5)
                }
                app.inkBegin(in: s, page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: [pt(0)])
                var i = 1
                while i < n {   // 笔点 1~3 个一批（UDP 成批到），一批 8~16ms
                    let m = min(n - i, Int.random(in: 1...3, using: &rng))
                    app.inkAppend((i..<(i + m)).map(pt), in: s)
                    i += m
                    await sleep(Double.random(in: 0.008...0.016, using: &rng))
                }
                app.inkEnd(in: s)
                // 笔与笔之间：有时紧接着下一笔（同一拍里收笔又落笔），有时停一会儿
                let gap = [0, 0.004, 0.03, 0.08, 0.15][Int.random(in: 0...4, using: &rng)]
                if gap > 0 { await sleep(gap) }
            }
            await sleep(0.6)
            watch.stop()
            let c = Probe.take()
            let tag = String(format: "%.1f 倍", rv.zoom)
            check(watch.missing == 0, "\(tag)：\(watch.turns) 拍里，已收笔却不在整页层的情况 \(watch.missing) 次" + (watch.firstMissing.map { "（首次：\($0)）" } ?? ""))
            check(watch.liveBlank == 0, "\(tag)：正在写的那一笔画出来后又没了的拍 \(watch.liveBlank) 次" + (watch.firstLiveBlank.map { "（首次：\($0)）" } ?? ""))
            metric("\(tag)：新一笔头一帧晚到 \(watch.liveFirstFrameLate) 拍（屏幕上原来就没有它，不是闪；改动前后都有）")
            check(watch.inkPending == 0, "\(tag)：整页层在后台出图（屏幕上是旧图）的拍 \(watch.inkPending) 次")
            check((c["live.handoffMissing"] ?? 0) == 0, "\(tag)：换笔 / 清空时上一笔不在整页层 \(c["live.handoffMissing"] ?? 0) 次")
            check((c["ink.strokeGone"] ?? 0) == 0, "\(tag)：有笔从整页层里消失 \(c["ink.strokeGone"] ?? 0) 次")
            metric("\(tag)：写字途中的停手补渲 \(c["settle.whileWriting"] ?? 0) 次；交接时整页层后台出图在途 \(c["live.handoffInkPending"] ?? 0) 次")
        }
        let b = rv.clipView.bounds
        _ = rv.commandWheel(factor: 1 / rv.zoom, docPoint: NSPoint(x: b.midX, y: b.midY))
        _ = await wait(5) { !rv.isZooming }
        await sleep(0.6)
    }

    private func caseInkBatch(_ x: Ctx) async throws {
        _ = await goto(x, page: 90)
        let s = x.s, page = s.currentPageIndex, n = 200
        func stroke(_ k: Int, dx: Double = 0) -> InkStroke {
            let y0 = 0.05 + Double(k % 40) * 0.022, x0 = 0.05 + Double(k / 40) * 0.18 + dx
            let pts = (0..<80).map { i -> InkPoint in
                let t = Double(i) / 79
                return InkPoint(x0 + 0.15 * t, y0 + 0.006 * sin(t * 20), 0.5)
            }
            return InkStroke(page: page, color: .defaultInk, width: 2, type: .ballpoint, points: pts,
                             layerId: s.activeLayerID ?? InkLayer.defaultID)
        }
        let dbBefore = (try? x.ws.store?.inkCount(documentId: x.docId)) ?? 0
        let batch = (0..<n).map { stroke($0) }
        func measure(_ label: String, expectRows: Int, _ change: () -> Void) async {
            _ = Probe.take()
            change()
            await sleep(0.6)
            let c = Probe.take()
            let us = c["persistInk.us"] ?? 0, rows = c["persistInk.rows"] ?? 0
            check(rows == expectRows, "\(label)：写了 \(rows) 条（应为 \(expectRows)）")
            metric(String(format: "%@：落库对账主线程 %.1fms（%d 条，每条 %.0fµs）", label, Double(us) / 1000, rows,
                          Double(us) / Double(max(1, rows))))
        }
        await measure("一次加 \(n) 笔", expectRows: n) { s.strokes.append(contentsOf: batch) }
        let ids = Set(batch.map(\.id))
        await measure("这 \(n) 笔整体挪一下", expectRows: n) {
            s.strokes = s.strokes.map { st in
                guard ids.contains(st.id) else { return st }
                var m = st
                m.points = st.points.map { InkPoint(Double($0.x) + 0.01, Double($0.y), Double($0.z)) }
                return m
            }
        }
        let dbMid = (try? x.ws.store?.inkCount(documentId: x.docId)) ?? 0
        check(dbMid == dbBefore + n, "库里多了 \(n) 笔（\(dbMid - dbBefore)）")
        await measure("这 \(n) 笔一起删掉", expectRows: n) { s.strokes.removeAll { ids.contains($0.id) } }
        let dbAfter = (try? x.ws.store?.inkCount(documentId: x.docId)) ?? 0
        check(dbAfter == dbBefore, "删完库里回到原样（\(dbAfter) / \(dbBefore)）")
    }

    private func caseInspector(_ x: Ctx) async throws {
        let insp = x.c.selfTestInspector
        x.c.setInspector(open: false)
        await sleep(0.7)
        check(x.c.selfTestInspectorCollapsed, "Inspector 收起")
        _ = Probe.take()
        for i in 0..<10 { _ = await goto(x, page: 10 + i) }
        var c = Probe.take()
        check((c["inspector.refresh"] ?? 0) == 0, "收起时翻 10 页：Inspector 刷新 \(c["inspector.refresh"] ?? 0) 次（应为 0）")

        x.c.setInspector(open: true)
        insp.show(tab: .info)
        await sleep(0.8)
        let cur = x.s.currentPageIndex
        check(insp.selfTestProgressText == progressText(x, page: cur),
              "展开后信息页的进度是当前页（\(insp.selfTestProgressText ?? "无") / 应为 \(progressText(x, page: cur))）")
        _ = Probe.take()
        _ = await goto(x, page: 40)
        await sleep(0.3)
        c = Probe.take()
        check(insp.selfTestProgressText == progressText(x, page: 40),
              "翻到第 41 页：进度跟着变（\(insp.selfTestProgressText ?? "无")）")
        check((c["inspector.rebuild"] ?? 0) == 0, "翻页不整列重建（重建 \(c["inspector.rebuild"] ?? 0) 次）")

        insp.show(tab: .today)
        await sleep(0.6)
        _ = Probe.take()
        await drawStrokes(x, count: 2, row0: 9)
        await sleep(0.5)
        c = Probe.take()
        check((c["inspector.today"] ?? 0) == 0, "「今天」页开着时写字：不查日程（查了 \(c["inspector.today"] ?? 0) 次）")
        check((c["inspector.inkSummary"] ?? 0) == 0, "不在笔迹分区：写字不查笔迹汇总（查了 \(c["inspector.inkSummary"] ?? 0) 次）")
        NotificationCenter.default.post(name: .scheduleDidChange, object: x.ws)
        await sleep(0.5)
        c = Probe.take()
        check((c["inspector.today"] ?? 0) >= 1, "日程变了：「今天」页重读（\(c["inspector.today"] ?? 0) 次）")

        insp.show(tab: .info)
        x.c.setInspector(open: false)
        await sleep(0.7)
    }

    private func caseTiles(_ x: Ctx) async throws {
        let rv = try x.rv()
        _ = await goto(x, page: 5)
        for _ in 0..<3 {
            let b = rv.clipView.bounds
            _ = rv.commandWheel(factor: 1.5, docPoint: NSPoint(x: b.midX, y: b.midY))
            await sleep(0.05)
        }
        _ = await wait(5) { !rv.isZooming }
        await sleep(1.0)
        check(rv.zoom > 2.5, String(format: "放大到 %.2f 倍", rv.zoom))
        let page = x.s.currentPageIndex
        // 等贴片是「这一档倍率」的那块（放大途中挂上的上一档那块，平移时被换掉是对的）
        let hasTile = await wait(8) {
            guard let t = rv.tiles[page] else { return false }
            return abs(t.image.width - Int((t.normRect.width * rv.pageW * rv.backingScale).rounded())) <= 2
        }
        check(hasTile, "当前页挂上了这一档倍率的高清贴片")
        await sleep(0.5)
        _ = Probe.take()
        _ = Probe.takeNotes()
        for _ in 0..<8 { await pan(rv, by: 0.01) }
        var c = Probe.take()
        check((c["tile.request"] ?? 0) == 0, "小幅平移 8 次（累计 8% 视口高）：贴片出图 \(c["tile.request"] ?? 0) 次（应为 0）")
        for n in Probe.takeNotes() { metric(n) }
        await pan(rv, by: 0.6, settle: 0.6)
        c = Probe.take()
        check((c["tile.request"] ?? 0) >= 1, "大幅平移（60% 视口高）：重新出图 \(c["tile.request"] ?? 0) 次")
        let covered = await wait(8) {
            let vis = rv.clipView.bounds
            return rv.realized.allSatisfy { i in
                let pf = rv.pageFrame(i)
                let core = vis.intersection(pf)
                guard !core.isNull, core.width > 1, core.height > 1 else { return true }
                guard let t = rv.tiles[i] else { return false }
                let cn = CGRect(x: (core.minX - pf.minX) / pf.width, y: (core.minY - pf.minY) / pf.height,
                                width: core.width / pf.width, height: core.height / pf.height)
                return t.normRect.insetBy(dx: -0.001, dy: -0.001).contains(cn)
            }
        }
        check(covered, "新贴片盖住了视口里的每一页")
        let b = rv.clipView.bounds
        _ = rv.commandWheel(factor: 1 / rv.zoom, docPoint: NSPoint(x: b.midX, y: b.midY))
        _ = await wait(5) { !rv.isZooming }
        await sleep(0.8)
        check(abs(rv.zoom - 1) < 0.05, String(format: "缩回 %.2f 倍", rv.zoom))
    }

    private func caseMarks(_ x: Ctx) async throws {
        let rv = try x.rv()
        _ = await goto(x, page: 30)
        let p = x.s.currentPageIndex
        for q in p...min(p + 2, x.pageCount - 1) {
            let rects = [CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.018), CGRect(x: 0.1, y: 0.222, width: 0.4, height: 0.018)]
            x.s.highlights.append(Highlight(page: q, anchor: rects[0].union(rects[1]), quote: "自测", rects: rects,
                                            color: InkColor(r: 255, g: 214, b: 0, a: 1), style: .fill))
        }
        await sleep(0.8)
        check(rv.groups[p]?.marks.marks.isEmpty == false, "高亮进了标记层")
        _ = Probe.take()
        for _ in 0..<6 { await pan(rv, by: 0.01) }
        var c = Probe.take()
        check((c["marks.draw"] ?? 0) == 0, "滚动停下 6 次：标记层位图重画 \(c["marks.draw"] ?? 0) 次（应为 0）")

        // 拖选：合成事件直接交给阅读区（不经过系统，光标不动）
        guard let win = rv.window else { throw Failure("阅读区不在窗口里") }
        let pf = rv.pageFrame(p)
        func event(_ type: NSEvent.EventType, nx: CGFloat, ny: CGFloat) -> NSEvent? {
            let d = NSPoint(x: pf.minX + nx * pf.width, y: pf.minY + ny * pf.height)
            return NSEvent.mouseEvent(with: type, location: rv.docView.convert(d, to: nil), modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        _ = Probe.take()
        guard let down = event(.leftMouseDown, nx: 0.1, ny: 0.30) else { throw Failure("合成不了鼠标事件") }
        rv.readerMouseDown(down)
        for i in 1...12 {
            if let e = event(.leftMouseDragged, nx: 0.1 + 0.05 * CGFloat(i), ny: 0.30 + 0.004 * CGFloat(i)) {
                rv.readerMouseDragged(e)
            }
            await sleep(0.02)
        }
        if let up = event(.leftMouseUp, nx: 0.7, ny: 0.348) { rv.readerMouseUp(up) }
        await sleep(0.4)
        c = Probe.take()
        let selRects = rv.selection?.rects[p] ?? []
        check(!selRects.isEmpty, "拖选出了选区（\(selRects.count) 行）")
        check(rv.groups[p]?.selection.path != nil, "选区画在单独的矢量层上")
        check((c["marks.draw"] ?? 0) == 0, "拖选 12 下：标记层位图重画 \(c["marks.draw"] ?? 0) 次（应为 0）")
        rv.clearSelection()
        await sleep(0.3)
        check(rv.groups[p]?.selection.path == nil, "清掉选区后矢量层也清空")
    }

    private func caseWindowFrame(_ x: Ctx) async throws {
        guard let w = x.c.window else { throw Failure("没有窗口") }
        _ = Probe.take()
        var f = w.frame
        for _ in 0..<20 {
            f.origin.x += 2
            w.setFrame(f, display: true)
            await sleep(0.012)
        }
        let during = Probe.take()["window.saveFrame"] ?? 0
        await sleep(0.8)
        let after = Probe.take()["window.saveFrame"] ?? 0
        check(during == 0, "挪窗口 20 帧：拖动中存位置 \(during) 次（应为 0）")
        check(after == 1, "停手后存了 \(after) 次（应为 1）")
    }

    private func caseThumbs(_ x: Ctx) async throws {
        guard let w = x.c.window else { throw Failure("没有窗口") }
        let insp = x.c.selfTestInspector
        x.c.setInspector(open: true)
        await sleep(0.7)
        _ = Probe.take()
        let t0 = Date()
        insp.show(tab: .thumbnails)
        await sleep(0.6)
        var c = Probe.take()
        check((c["thumbs.aspectPDF"] ?? 0) == 0, "切到缩略图：没有逐页取 PDFPage（\(c["thumbs.aspectPDF"] ?? 0) 次）")
        metric("切到缩略图到这里 \(Self.ms(since: t0))（含等待 600ms）")
        var f = w.frame
        for _ in 0..<10 {
            f.size.height -= 6
            f.origin.y += 6
            w.setFrame(f, display: true)
            await sleep(0.03)
        }
        await sleep(0.4)
        c = Probe.take()
        check((c["thumbs.noteHeights"] ?? 0) == 0, "只改窗口高度 10 次：整表重报行高 \(c["thumbs.noteHeights"] ?? 0) 次（应为 0）")
        insp.show(tab: .info)
        x.c.setInspector(open: false)
        await sleep(0.7)
    }

    private func caseInkFullPage(_ x: Ctx) async throws {
        let s = x.s
        guard await goto(x, page: 60) else { throw Failure("跳不到第 61 页") }
        let page = s.currentPageIndex
        // 这一页先写满 150 笔（同 scrollInk 的笔迹），再按平板节奏写 8 笔
        let filler = (0..<150).map { k -> InkStroke in
            let y0 = 0.06 + Double(k / 5) * 0.03, x0 = 0.08 + Double(k % 5) * 0.17
            let pts = (0..<60).map { i -> InkPoint in
                let t = Double(i) / 59
                return InkPoint(x0 + 0.15 * t, y0 + 0.008 * sin(t * 25), 0.4 + 0.3 * t)
            }
            return InkStroke(page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: pts,
                             layerId: s.activeLayerID ?? InkLayer.defaultID)
        }
        s.strokes.append(contentsOf: filler)
        _ = await wait(10) { s.persistedStrokes.isClean(s.strokes) }
        await sleep(1.0)
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        let points = await drawStrokes(x, count: 8)
        meter.stop()
        let c = Probe.take()
        let n = Self.fullRenders(c), us = c["ink.layer.render.us"] ?? 0
        let na = c["ink.layer.append"] ?? 0, ua = c["ink.layer.append.us"] ?? 0
        metric("页上已有 150 笔，再写 8 笔（\(points) 个笔点）：收笔补画 \(na) 次共 \(ua / 1000)ms（每次 \(ua / max(1, na) / 1000)ms）；"
               + "整页重画 \(n) 次共 \(us / 1000)ms")
        metric("主线程共忙 \(Int(meter.busy * 1000))ms、最长一拍 \(Int(meter.longest * 1000))ms；落库对账 \((c["persistInk.us"] ?? 0) / 1000)ms、"
               + "整页层刷新 \((c["ink.refresh.us"] ?? 0) / 1000)ms")
        check(n == 0 && na >= 8, "写满字的页上收笔：只补画新的一笔（补画 \(na) 次），不整页重画（\(n) 次）")
        if let g = try x.rv().groups[page] {
            let want = s.visibleStrokesByPage(in: page...page)[page] ?? []
            check(g.ink.strokes == want, "整页层上的笔迹就是会话里这一页的（\(g.ink.strokes.count) / \(want.count) 笔）")
            check(g.ink.selfTestMatchesFullRender(), "补画了 8 笔之后，屏幕上的整页位图与整页重画一遍逐字节相同")
        } else {
            check(false, "这一页的图层组不在")
        }
        // 改窗口宽度（页框跟着变）：整页层按新尺寸重画、不走系统现画；接着写一笔照样只补画
        guard let win = x.c.window else { throw Failure("窗口不在") }
        let frame0 = win.frame
        _ = Probe.take()
        win.setFrame(NSRect(x: frame0.minX, y: frame0.minY, width: frame0.width - 180, height: frame0.height), display: true)
        try x.rv().refitNow()
        await sleep(0.8)
        var r = Probe.take()
        if let g = try x.rv().groups[page] {
            check((r["ink.layer.draw"] ?? 0) == 0 && !g.ink.needsResize && g.ink.selfTestMatchesFullRender(),
                  "窗口改窄后：整页层按新尺寸重画成位图（走系统现画 \(r["ink.layer.draw"] ?? 0) 次，应为 0），与整页重画逐字节相同")
        }
        _ = await drawStrokes(x, count: 1, row0: 12)
        await sleep(0.3)
        r = Probe.take()
        check((r["ink.layer.append"] ?? 0) >= 1 && Self.fullRenders(r) == 0,
              "改宽度之后再写一笔：只补画（补画 \(r["ink.layer.append"] ?? 0) 次，整页重画 \(Self.fullRenders(r)) 次）")
        win.setFrame(frame0, display: true)
        try x.rv().refitNow()
        await sleep(0.5)
        let ids = Set(filler.map(\.id))
        s.strokes.removeAll { ids.contains($0.id) }
        _ = await wait(10) { s.persistedStrokes.isClean(s.strokes) }
    }

    struct ScrollRun {
        var counts: [String: Int]
        var meter: MainBusyMeter
        /// 每一帧画完后数：视口里有笔迹、整页层却还是空的页（= 页出来了笔迹还没到）。
        var lateInkFrames: Int
    }

    /// 从 `from` 页顶连续往下滚 `frames` 帧，每帧滚视口高的 `step`（16ms 一帧 ≈ 触控板快速滑动）。
    /// `active`：当前台窗口（实化范围比视口多一屏）还是后台窗口（只实化看得见的页）。自测窗口本身不是前台窗口，这里直接设。
    private func scrollRun(_ x: Ctx, from: Int, frames: Int, step: CGFloat, active: Bool) async throws -> ScrollRun {
        let rv = try x.rv()
        ReaderPaneController.treatAsKeyWindowForSelfTest = active
        rv.isActiveWindow = active || (x.c.window?.isKeyWindow ?? false)
        defer {
            ReaderPaneController.treatAsKeyWindowForSelfTest = false
            rv.isActiveWindow = x.c.window?.isKeyWindow ?? false
        }
        guard await goto(x, page: from) else { throw Failure("跳不到第 \(from + 1) 页") }
        await sleep(1.0)   // 停手补渲 + 笔迹按页窗口装好
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        var late = 0
        for _ in 0..<frames {
            var o = rv.clipView.bounds.origin
            o.y += rv.clipView.bounds.height * step
            rv.scrollClip(to: o)
            await sleep(0.016)
            let vis = rv.clipView.bounds
            let lateNow = rv.groups.filter { i, g in
                !g.ink.strokes.isEmpty && g.ink.contents == nil && rv.pageFrame(i).intersects(vis)
            }
            if !lateNow.isEmpty {
                late += 1
                if late <= 4 {
                    for (i, g) in lateNow {
                        metric("    晚到：p\(i + 1) 笔迹 \(g.ink.strokes.count) 笔，后台出图中=\(g.ink.isRenderingInBackground)，"
                               + "needsDisplay=\(g.ink.needsDisplay())，图层 \(Int(g.ink.bounds.width))×\(Int(g.ink.bounds.height))，"
                               + "页框 y=\(Int(rv.pageFrame(i).minY))…\(Int(rv.pageFrame(i).maxY))，视口 y=\(Int(vis.minY))…\(Int(vis.maxY))")
                    }
                }
            }
        }
        meter.stop()
        return ScrollRun(counts: Probe.take(), meter: meter, lateInkFrames: late)
    }

    private func caseScrollInk(_ x: Ctx) async throws {
        let s = x.s
        let first = 120, pages = 20, perPage = 150
        // 20 页各写满 150 笔（每笔 60 点，横着一行行写），一次加进会话 → 落库
        var all: [InkStroke] = []
        for p in first..<(first + pages) {
            for k in 0..<perPage {
                let y0 = 0.06 + Double(k / 5) * 0.03, x0 = 0.08 + Double(k % 5) * 0.17
                let pts = (0..<60).map { i -> InkPoint in
                    let t = Double(i) / 59
                    return InkPoint(x0 + 0.15 * t, y0 + 0.008 * sin(t * 25), 0.4 + 0.3 * t)
                }
                all.append(InkStroke(page: p, color: .defaultInk, width: 2.5, type: .ballpoint, points: pts,
                                     layerId: s.activeLayerID ?? InkLayer.defaultID))
            }
        }
        s.strokes.append(contentsOf: all)
        let saved = await wait(10) { s.persistedStrokes.isClean(s.strokes) }
        check(saved, "\(pages) 页各写 \(perPage) 笔（共 \(all.count) 笔）落库")
        let frames = 150, step: CGFloat = 0.12
        metric("滚 \(frames) 帧，每帧视口高的 \(Int(step * 100))%")
        func line(_ name: String, _ r: ScrollRun) -> String {
            let c = r.counts, n = Self.fullRenders(c), us = c["ink.layer.render.us"] ?? 0
            return "\(name)：建页 \(c["realize.add"] ?? 0)，主线程画笔迹 \(n) 次共 \(us / 1000)ms；"
                + "主线程共忙 \(Int(r.meter.busy * 1000))ms、最长一拍 \(Int(r.meter.longest * 1000))ms；笔迹晚到 \(r.lateInkFrames) 帧"
                + "（按页装笔迹 \((c["ink.window.us"] ?? 0) / 1000)ms、整页层刷新 \((c["ink.refresh.us"] ?? 0) / 1000)ms）"
        }
        // 前台窗口：新进来的页在视口外就建好了 → 后台画；滚到时应已画好
        let ink = try await scrollRun(x, from: first, frames: frames, step: step, active: true)
        let plain = try await scrollRun(x, from: 20, frames: frames, step: step, active: true)
        metric(line("前台窗口 · 写满字的页", ink))
        metric(line("前台窗口 · 没写字的页", plain))
        check(Self.fullRenders(ink.counts) == 0, "前台窗口滚动：新进来的页不在主线程画笔迹（画了 \(Self.fullRenders(ink.counts)) 次）")
        check(ink.lateInkFrames == 0, "前台窗口滚动：没有「页出来了笔迹还没到」的帧（\(ink.lateInkFrames) 帧）")
        // 后台窗口（跟着平板翻页的那种）：只实化看得见的页 → 进视口才建，照旧当场画，笔迹不晚到
        let bg = try await scrollRun(x, from: first, frames: frames, step: step, active: false)
        metric(line("后台窗口 · 写满字的页", bg))
        check(bg.lateInkFrames == 0, "后台窗口滚动：进视口才建的页当场画，笔迹不晚到（\(bg.lateInkFrames) 帧）")
        // 摆回：删掉这批笔迹
        let ids = Set(all.map(\.id))
        s.strokes.removeAll { ids.contains($0.id) }
        _ = await wait(10) { s.persistedStrokes.isClean(s.strokes) }
        _ = await goto(x, page: 0)
    }

    /// ⌘+滚轮一段：`steps` 下，每下乘 `factor`，16ms 一下（≈ 触控板连续滚），以视口中心为锚。
    /// 返回这段手势期间（最后一下之后、停手补渲之前）的计数与主线程忙闲。
    private func wheelZoom(_ rv: ReaderView, factor: CGFloat, steps: Int) async -> (counts: [String: Int], meter: MainBusyMeter) {
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        for _ in 0..<steps {
            _ = rv.commandWheel(factor: factor, docPoint: rv.viewportCenterAnchor.doc)
            await sleep(0.016)
        }
        meter.stop()
        return (Probe.take(), meter)
    }

    private func caseWheelZoom(_ x: Ctx) async throws {
        let rv = try x.rv()
        let s = x.s
        let center = min(100, x.pageCount - 1)
        guard await goto(x, page: center) else { throw Failure("跳不到第 \(center + 1) 页") }
        // 前后 12 页各写一笔：缩小时新露出来的页有笔迹要画
        for p in max(0, center - 12)...min(x.pageCount - 1, center + 12) {
            let pts = (0..<8).map { InkPoint(0.2 + 0.07 * Double($0), 0.5, 0.5) }
            app.inkBegin(in: s, page: p, color: .defaultInk, width: 2.5, type: .ballpoint, points: [pts[0]])
            app.inkAppend(Array(pts.dropFirst()), in: s)
            app.inkEnd(in: s)
        }
        await sleep(0.8)
        let z0 = rv.zoom
        // 放大到约 2.5 倍（看得见的页变少）
        let zin = await wheelZoom(rv, factor: 1.08, steps: 12)
        let zoomedIn = rv.zoom
        await sleep(0.6)
        // 缩小到约 0.5 倍（新露出来很多页）
        let zout = await wheelZoom(rv, factor: 0.9, steps: 15)
        let zoomedOut = rv.zoom
        func line(_ name: String, _ r: (counts: [String: Int], meter: MainBusyMeter)) -> String {
            let c = r.counts
            return "\(name)：拆页 \(c["realize.drop"] ?? 0)、建页 \(c["realize.add"] ?? 0)、主线程画笔迹 \(Self.fullRenders(c)) 次、"
                + "排队出图 \(c["base.request"] ?? 0) 次；主线程最长一拍 \(Int(r.meter.longest * 1000))ms、共忙 \(Int(r.meter.busy * 1000))ms"
        }
        metric(String(format: "倍率 %.2f → %.2f → %.2f", z0, zoomedIn, zoomedOut))
        metric(line("放大 12 下", zin))
        metric(line("缩小 15 下", zout))
        for (name, r) in [("放大", zin), ("缩小", zout)] {
            let c = r.counts
            check((c["realize.drop"] ?? 0) == 0, "\(name)途中不拆页（拆了 \(c["realize.drop"] ?? 0) 页）")
            check(Self.fullRenders(c) == 0, "\(name)途中不在主线程画笔迹（画了 \(Self.fullRenders(c)) 次）")
            check((c["base.request"] ?? 0) == 0, "\(name)途中不排队出图（排了 \(c["base.request"] ?? 0) 次）")
        }
        // 停手后：补渲一次，倍率回报给会话，看得见的页都有页图、笔迹层按新倍率画好
        let settled = await wait(3) {
            s.readZoom == rv.zoom && rv.groups.keys.allSatisfy { rv.images[$0] != nil }
                && rv.groups.values.allSatisfy { $0.ink.strokes.isEmpty || !$0.ink.isRenderingInBackground }
        }
        check(settled, String(format: "停手后补渲完：倍率 %.2f 回报给会话，%d 页都有页图、笔迹画好", rv.zoom, rv.groups.count))
        // 摆回 1 倍
        rv.commandZoomFit()
        _ = await wait(3) { abs(rv.zoom - 1) < 0.01 }
        await sleep(0.5)
    }

    private func caseExercise(_ x: Ctx) async throws {
        guard let sb = x.c.selfTestSidebar else { throw Failure("侧栏不在") }
        let drafts = (0..<6).map { i in
            ExerciseDraft(page: i, seq: i, kind: .single, number: "\(i + 1)", section: "",
                          payload: ExercisePayload(stem: "自测题 \(i + 1)",
                                                   options: [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")],
                                                   answer: ["A"], answerSource: "book"))
        }
        let writes = try x.ws.importExercises(documentId: x.docId, drafts, source: "selftest")
        check(writes.count == 6, "导入 6 道选择题（写了 \(writes.count) 道）")
        let all = ExerciseScope.all.rowID, book = ExerciseScope.document(x.docId).rowID
        let shown = await wait(3) { sb.selfTestExerciseDone(rowID: all) == .some(0) }
        check(shown, "侧栏出现习题段，「全部」那一行已做 0 道")
        await sleep(0.3)
        _ = Probe.take()
        var followed = true
        for (k, w) in writes.prefix(3).enumerated() {
            try x.ws.recordExerciseAttempt(id: w.id, kind: .single, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 1000)
            if !(await wait(2) { sb.selfTestExerciseDone(rowID: all) == .some(k + 1) }) { followed = false }
        }
        await sleep(0.3)
        var c = Probe.take()
        check(followed && sb.selfTestExerciseDone(rowID: book) == .some(3),
              "答对 3 道新题：「全部」和这本书那一行都跟到已做 3 道")
        check((c["sidebar.reload"] ?? 0) == 0, "答对 3 道新题：侧栏整棵重建 \(c["sidebar.reload"] ?? 0) 次（应为 0）")
        metric("就地改了 \(c["sidebar.exerciseRows"] ?? 0) 行次的「已做 / 共」")
        // 答错：错题本那一支多了一道（行的结构变了），照旧整棵重建
        try x.ws.recordExerciseAttempt(id: writes[3].id, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 1000)
        let wrongShown = await wait(2) {
            sb.selfTestExerciseDone(rowID: all) == .some(4) && sb.selfTestExerciseDone(rowID: ExerciseScope.wrongDocument(x.docId).rowID) != nil
        }
        await sleep(0.3)
        c = Probe.take()
        check(wrongShown, "答错 1 道：已做 4 道，错题本下出现这本书（整棵重建 \(c["sidebar.reload"] ?? 0) 次）")
    }

    private func caseSearch(_ x: Ctx) async throws {
        guard let id = SearchSources.indexID(x.ws), let index = try? SearchIndex.shared(workspaceID: id) else {
            throw Failure("开不了搜索索引")
        }
        let books = x.ws.documents.count
        _ = Probe.take()
        let t0 = Date()
        let sources = SearchSources.all(for: x.ws)
        let listMs = Date().timeIntervalSince(t0) * 1000
        var c = Probe.take()
        check((c["search.fileLookup"] ?? 0) == 0, "主线程抄来源清单：不查书的文件位置（查了 \(c["search.fileLookup"] ?? 0) 次，应为 0）")
        metric("来源 \(sources.count) 个（书 \(books) 本），主线程抄清单 \(String(format: "%.2f", listMs))ms")
        let t1 = Date()
        let done = await index.refresh(sources, budget: 60, embedder: nil)
        c = Probe.take()
        check(done, "索引对完（\(Self.ms(since: t1))）")
        check((c["search.fileLookupOnMain"] ?? 0) == 0 && (c["search.fileLookup"] ?? 0) == books,
              "书的文件位置在索引线程上查：\(c["search.fileLookup"] ?? 0) 次（应为 \(books)，每本一次），主线程上 \(c["search.fileLookupOnMain"] ?? 0) 次")
        let r = await index.keyword("lazy dog 1233", filter: .init(kinds: ["pdf"]), limit: 5)
        check(r.hits.contains { $0.owner == x.docId && $0.page == 12 },
              "搜「lazy dog 1233」命中第 13 页（前几条：\(r.hits.prefix(3).map { "\($0.page.map { $0 + 1 } ?? 0)" }.joined(separator: ", ")) 页）")
    }

    /// ⌘F：结果写进会话、跳到命中处、发锚点（进度落库 + 平板广播）都得在主线程（清理方案 P0-9：原来 `await` 搜完之后
    /// 在线程池上接着写 `@Published`、调进 `DocTabModel`）。
    /// 清理方案 P0-31：页刚实化时，「正在写」那层原来先按整页出一张图（`configureInkLayer` 当场画，之后才 `layoutLive` 缩到这一笔的外框）。
    /// 在一页还没实化的页上开始写一笔，再跳过去让它实化：那一页没有已落的笔迹，主线程上整页出图一次都不该有。
    private func caseLiveOnNewPage(_ x: Ctx) async throws {
        let s = x.s
        let far = x.pageCount - 1
        s.jump(page: 0, frac: 0, kind: .toc)
        await sleep(0.6)
        app.inkBegin(in: s, page: far, color: .defaultInk, width: 2.5, type: .ballpoint, points: [InkPoint(0.4, 0.5, 0.5)])
        app.inkAppend((1..<20).map { InkPoint(0.4 + Double($0) * 0.01, 0.5, 0.5) }, in: s)
        _ = Probe.take()
        s.jump(page: far, frac: 0, kind: .toc)
        await sleep(0.8)
        let c = Probe.take()
        app.inkEnd(in: s)
        check((c["realize.add"] ?? 0) > 0, "跳过去实化了新页（\(c["realize.add"] ?? 0) 页）")
        check((c["ink.layer.render"] ?? 0) == 0, "主线程上整页出图 \(c["ink.layer.render"] ?? 0) 次（应为 0：正在写的那层只画这一笔的外框）")
        s.jump(page: 0, frac: 0, kind: .toc)
        await sleep(0.4)
    }

    private func caseFindInDoc(_ x: Ctx) async throws {
        let s = x.s
        defer { s.clearSearch() }
        _ = Probe.take()
        s.searchQuery = "lazy dog 1233"
        s.scheduleSearch()
        let t0 = Date()
        while s.searchMatches.isEmpty || s.isSearching, Date().timeIntervalSince(t0) < 10 { await sleep(0.05) }
        await sleep(0.1)
        let c = Probe.take()
        check(s.searchMatches.contains { $0.page == 12 }, "搜到第 13 页（\(s.searchMatches.count) 处，\(Self.ms(since: t0))）")
        check((c["anchor.emit"] ?? 0) >= 1, "跳到了命中处（发锚点 \(c["anchor.emit"] ?? 0) 次，至少 1 次）")
        check((c["anchor.offMain"] ?? 0) == 0, "锚点都在主线程发（后台线程上 \(c["anchor.offMain"] ?? 0) 次，应为 0）")
    }

    /// 清理方案 P0-31：切到一处命中时那 0.45 秒的闪烁，原来每帧都重画一次标记层整页位图。
    private func caseMatchPulse(_ x: Ctx) async throws {
        let s = x.s
        let rv = try x.rv()
        defer { s.clearSearch() }
        s.searchQuery = "lazy dog 1233"
        s.scheduleSearch()
        guard await wait(10, { !s.searchMatches.isEmpty && !s.isSearching }) else { throw Failure("没搜到") }
        await sleep(1.0)   // 跳过去、落位、第一次闪烁都过去
        _ = Probe.take()
        rv.beginMatchPulseAnimation()
        await sleep(0.8)
        let c = Probe.take()
        check(!rv.isMatchPulsing, "闪烁结束了")
        check((c["marks.draw"] ?? 0) == 0, "闪烁期间标记层整页位图重画 \(c["marks.draw"] ?? 0) 次（应为 0）")
    }

    private func caseImport(_ x: Ctx) async throws {
        let dir = out.appendingPathComponent("data/import", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let n = 12
        let urls = try (0..<n).map { i -> URL in
            let u = dir.appendingPathComponent("selftest-import-\(i + 1).pdf")
            try Fixtures.makeTextPDF(at: u, pages: 3 + i)   // 页数各不相同 → 内容不同、hash 不同
            return u
        }
        let before = x.ws.documents.count
        _ = Probe.take()
        let t0 = Date()
        var pagesOK = true
        for (i, u) in urls.enumerated() {
            guard let r = try? await x.ws.importPDF(at: u) else { pagesOK = false; continue }
            if !r.isNew || r.document.pageCount != 3 + i { pagesOK = false }
        }
        let ms = Self.ms(since: t0)
        await sleep(0.3)
        let c = Probe.take()
        check(x.ws.documents.count == before + n && pagesOK, "导入 \(n) 本：书库 \(before) → \(x.ws.documents.count) 本，都是新书、页数对（\(ms)）")
        check((c["ws.refreshNotes"] ?? 0) == 0, "导入时重扫笔记目录 \(c["ws.refreshNotes"] ?? 0) 次（应为 0）")
        metric("侧栏整棵重建 \(c["sidebar.reload"] ?? 0) 次")
        let again = try? await x.ws.importPDF(at: urls[0])
        check(again?.isNew == false && x.ws.documents.count == before + n, "同一份文件再导一次：认出是同一本，不重复加")
    }

    private func caseBoardBatch(_ x: Ctx) async throws {
        let b = try x.ws.createBoard(title: "自测画板")
        guard let delegate = AppDelegate.shared else { throw Failure("没有 AppDelegate") }
        let (bc, tab) = try delegate.showBoard(b.id, in: x.ws, activate: false)
        defer { if bc !== x.c { bc.window?.close() } }
        let s = tab.session
        guard await wait(5, { s.isBoard && s.board?.id == b.id }) else { throw Failure("画板没开出来") }
        await sleep(0.5)
        let n = 150
        let batch = (0..<n).map { k -> InkStroke in
            let x0 = Double(k % 15) * 60, y0 = Double(k / 15) * 40
            let pts = (0..<40).map { i in InkPoint(x0 + Double(i), y0 + 5 * sin(Double(i) / 4), 0.5) }
            return InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint, points: pts, padId: b.id)
        }
        func rows() -> Int { ((try? x.ws.store?.boardItems(boardId: b.id.uuidString)) ?? []).filter { $0.kind == InkStroke.boardItemKind }.count }
        func measure(_ label: String, expectRows: Int, inDB: Int, _ change: () -> Void) async {
            _ = Probe.take()
            let t0 = Date()
            change()
            // 落库是订阅里跳一拍才做的：等内存和「已落库」快照对上（只看条数不够：挪动前后条数一样）
            let ok = await wait(3) { s.persistedScratchStrokes.isClean(s.scratchStrokes) } && rows() == inDB
            let c = Probe.take()
            check(ok && (c["board.strokeBatch"] ?? 0) == 1 && (c["board.strokeRows"] ?? 0) == expectRows,
                  "\(label)：一个事务写了 \(c["board.strokeRows"] ?? 0) 条（应为 \(expectRows)，事务 \(c["board.strokeBatch"] ?? 0) 次），库里 \(rows()) 条（\(Self.ms(since: t0))）")
        }
        await measure("一次加 \(n) 笔", expectRows: n, inDB: n) { s.scratchStrokes.append(contentsOf: batch) }
        let ids = Set(batch.map(\.id))
        await measure("整体挪一下", expectRows: n, inDB: n) {
            s.scratchStrokes = s.scratchStrokes.map { st in
                guard ids.contains(st.id) else { return st }
                var m = st
                m.points = st.points.map { InkPoint(Double($0.x) + 7, Double($0.y), Double($0.z)) }
                return m
            }
        }
        let moved = ((try? x.ws.store?.boardItems(boardId: b.id.uuidString)) ?? []).compactMap { InkStroke(boardItem: $0, padId: b.id) }
        let want = Dictionary(uniqueKeysWithValues: s.scratchStrokes.map { ($0.id, $0.points) })
        check(moved.count == n && moved.allSatisfy { want[$0.id] == $0.points }, "库里读回的点就是挪过之后的（\(moved.count) 笔逐点相同）")
        await measure("收一笔", expectRows: 1, inDB: n + 1) {
            s.scratchStrokes.append(InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                                              points: [InkPoint(0, 0, 0.5), InkPoint(30, 30, 0.5)], padId: b.id))
        }
        await measure("全部删掉", expectRows: n + 1, inDB: 0) { s.scratchStrokes.removeAll() }
    }

    /// 写库失败时不能把那条当成已存（清理方案 P0-3）：用一个临时触发器让库拒收某一行，
    /// 核对 ① 被拒的那条不在「已落库」快照里（原来照样记进去，之后再也比不出差异、永远不补写）；
    /// ② 去掉触发器后下一次改动把它补写进库。文字批注（逐条写）与笔迹（一批一个事务）两条路各走一遍。
    private func casePersistRetry(_ x: Ctx) async throws {
        guard let store = x.ws.store else { throw Failure("工作区没开着") }
        let s = x.s
        func refuse(_ id: UUID) throws {
            try store.withMirrorDB { try $0.run("""
            CREATE TEMP TRIGGER selftest_refuse BEFORE INSERT ON note WHEN NEW.id = '\(id.uuidString)'
            BEGIN SELECT RAISE(ABORT, 'selftest: write refused'); END
            """) }
        }
        func allow() { try? store.withMirrorDB { try $0.run("DROP TRIGGER IF EXISTS temp.selftest_refuse") } }
        defer { allow() }
        func inDB(_ id: UUID) -> Bool {
            ((try? store.withMirrorDB { db in
                try db.query("SELECT COUNT(*) FROM note WHERE id=?", [.text(id.uuidString)]) { $0.int64(0) }
            })?.first ?? 0) > 0
        }

        // 文字批注：逐条写
        let refused = TextNote(page: 0, anchor: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), quote: "", text: "被拒的批注", rects: [])
        try refuse(refused.id)
        s.textNotes.append(refused)
        await sleep(0.4)
        check(!inDB(refused.id) && s.persistedTextNotes[refused.id] == nil,
              "批注被库拒收：不算已存（库里 \(inDB(refused.id) ? "有" : "没有")，已存快照里 \(s.persistedTextNotes[refused.id] == nil ? "没有" : "有")）")
        allow()
        let next = TextNote(page: 0, anchor: CGRect(x: 0.1, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "下一条", rects: [])
        s.textNotes.append(next)
        let retried = await wait(3) { inDB(refused.id) && inDB(next.id) }
        check(retried, "下一次改动时补写：被拒那条 \(inDB(refused.id) ? "已进库" : "仍没进库")，新的一条 \(inDB(next.id) ? "已进库" : "没进库")")
        s.textNotes.removeAll { $0.id == refused.id || $0.id == next.id }
        _ = await wait(3) { !inDB(refused.id) && !inDB(next.id) }

        // 笔迹：一批一个事务，其中一笔被拒
        _ = await goto(x, page: 10)
        let page = s.currentPageIndex
        func stroke(_ k: Int) -> InkStroke {
            InkStroke(page: page, color: .defaultInk, width: 2, type: .ballpoint,
                      points: (0..<20).map { InkPoint(0.1 + Double($0) * 0.01, 0.1 + Double(k) * 0.05, 0.5) },
                      layerId: s.activeLayerID ?? InkLayer.defaultID)
        }
        let batch = (0..<3).map(stroke)
        try refuse(batch[1].id)
        s.strokes.append(contentsOf: batch)
        await sleep(0.4)
        let landed = batch.filter { inDB($0.id) }.count
        check(landed == 2 && s.persistedStrokes[batch[1].id] == nil,
              "一批三笔其中一笔被拒：另外两笔进库（\(landed) 笔），被拒的不算已存（快照里 \(s.persistedStrokes[batch[1].id] == nil ? "没有" : "有")）")
        allow()
        let extra = stroke(3)
        s.strokes.append(extra)
        let inkRetried = await wait(3) { inDB(batch[1].id) && inDB(extra.id) }
        check(inkRetried, "下一笔落库时补写被拒的那笔（\(inDB(batch[1].id) ? "已进库" : "仍没进库")）")
        let mine = Set(batch.map(\.id) + [extra.id])
        s.strokes.removeAll { mine.contains($0.id) }
        _ = await wait(3) { mine.allSatisfy { !inDB($0) } }
    }

    /// 离线副本的自动推送（清理方案 P0-2）：同一个工作区开着三个标签（每个标签窗口一个侧栏），App 切到后台时
    /// 源这边新加的书签推到副本，而且**只推一次**（原来每个侧栏各推一份，三个后台任务同时往同一份副本里写）。
    private func caseMirrorPush(_ x: Ctx) async throws {
        guard let folder = x.ws.folder, let delegate = AppDelegate.shared else { throw Failure("工作区没开着") }
        let mirror = out.appendingPathComponent("data/selftest-mirror.unrd")
        try? FileManager.default.removeItem(at: mirror)
        _ = try await x.ws.makeMirror(to: mirror, documentsWithPDF: [])   // 建成就挂到这个工作区上
        var extra: [ReaderWindowController] = []
        defer {
            for c in extra { c.window?.close() }
            WorkspaceRegistry.shared.setMirror(nil, forSource: folder, id: x.ws.workspaceId)
            try? FileManager.default.removeItem(at: mirror)
        }
        // 每个新标签都切过去露一次面（侧栏的视图第一次露面才装上；用户切过的标签都是这样），再回到原来那个
        for _ in 0..<2 {
            guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { continue }
            extra.append(c)
            c.tabs.focusWindow()
            await sleep(0.4)
        }
        x.c.tabs.focusWindow()
        await sleep(0.5)
        let mark = Bookmark(page: 3, frac: 0.2, title: "自测离线副本")
        try x.ws.saveBookmark(documentId: x.docId, mark)
        defer { try? x.ws.deleteBookmark(id: mark.id) }
        func inMirror() -> Bool {
            guard let db = try? SQLiteDB(readOnlyPath: mirror.appendingPathComponent("UniReader/library.sqlite").path) else { return false }
            defer { db.close() }
            return ((try? db.query("SELECT COUNT(*) FROM note WHERE id=?", [.text(mark.id.uuidString)]) { $0.int64(0) })?.first ?? 0) > 0
        }
        await x.ws.mirrorMonitor.idle()   // 建副本时喊的那一趟先跑完，别算进来
        _ = Probe.take()
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
        let pushed = await wait(10) { inMirror() }
        await x.ws.mirrorMonitor.idle()
        await sleep(0.5)   // 万一还有别处在推，也等它跑完再数
        let pushes = Probe.take()["mirror.autoPush"] ?? 0
        check(pushed, "源这边新加的书签推到了副本")
        check(pushes == 1, "开着 \(1 + extra.count) 个标签，切到后台推了 \(pushes) 次（应为 1）")
    }

    /// 离线副本合并回源之后，开着的文档要按库重读（清理方案 P0-44）：副本上删了批注 N、加了批注 M，合并回来后
    /// 眼前这篇里 N 没了、M 出来了；接着改别的批注，N 也不会被对账写回库（原来内存里还留着 N，一改就复活）。
    private func caseMirrorMerge(_ x: Ctx) async throws {
        guard let folder = x.ws.folder else { throw Failure("工作区没开着") }
        let s = x.s
        let n = TextNote(page: 0, anchor: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "副本上会被删掉的", rects: [])
        s.textNotes.append(n)
        func inDB(_ id: UUID) -> Bool { x.ws.textNotes(documentId: x.docId).contains { $0.id == id } }
        guard await wait(3, { inDB(n.id) }) else { throw Failure("批注没落库") }

        let mirror = out.appendingPathComponent("data/selftest-merge-mirror.unrd")
        try? FileManager.default.removeItem(at: mirror)
        _ = try await x.ws.makeMirror(to: mirror, documentsWithPDF: [])
        await x.ws.mirrorMonitor.idle()
        defer {
            WorkspaceRegistry.shared.setMirror(nil, forSource: folder, id: x.ws.workspaceId)
            try? FileManager.default.removeItem(at: mirror)
        }
        // 副本上：删 N、加 M
        let m = TextNote(page: 0, anchor: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.02), quote: "", text: "副本上新加的", rects: [])
        do {
            let ms = try LibraryStore(workspaceFolder: mirror)
            defer { ms.close() }
            try ms.deleteNote(id: n.id.uuidString)
            if let row = m.toNote(documentId: x.docId) { try ms.upsertNote(row) }
        }
        let dry = try await x.ws.mirrorDryRun(with: mirror)
        _ = try await x.ws.mirrorApply(with: mirror, plan: dry.plan)
        defer { s.textNotes.removeAll { $0.id == m.id || $0.id == n.id } }

        let shown = Set(s.textNotes.map(\.id))
        check(!shown.contains(n.id) && shown.contains(m.id),
              "合并回来后眼前这篇：副本上删的那条\(shown.contains(n.id) ? "还显示着" : "没了")，新加的那条\(shown.contains(m.id) ? "出来了" : "没出来")")
        // 接着改眼前的每一条批注：对账不能把 N 写回库
        s.textNotes = s.textNotes.map { var t = $0; t.text += "（改）"; return t }
        await sleep(0.5)
        check(!inDB(n.id), "改了别的批注之后，副本上删掉的那条没有被写回库（库里\(inDB(n.id) ? "又有了" : "没有")）")
    }

    /// 打开工作区时的笔迹整理（`InkCompaction`，清理方案 P0-1）：塞一万行旧版格式（没有二进制、payload 带 JSON 点）的笔迹，
    /// 像打开工作区那样起整理；整理期间主线程不停写库并计时；做完核对全部转好。
    /// 塞的行挂在文档最后一页、做完删掉（冒烟之后跑，免得翻页时把一万笔读出来）。
    private func caseInkCompaction(_ x: Ctx) async throws {
        guard let store = x.ws.store else { throw Failure("工作区没开着") }
        let n = 10_000, page = x.pageCount - 1
        let payload = Data(#"{"points":[[0.25,0.5,1],[0.75,0.125,0.5]],"w":1}"#.utf8)
        let stamp = "2026-01-01T00:00:00.000Z"
        try store.withMirrorDB { db in
            try db.transaction {
                for i in 0..<n {
                    try db.run("""
                    INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
                    VALUES(?,?,2,?,0,0,0,0,?,?,?)
                    """, [.text(String(format: "selftest-legacy-%05d", i)), .text(x.docId), .int(Int64(page)),
                          .blob(payload), .text(stamp), .text(stamp)])
                }
            }
        }
        defer {
            try? store.withMirrorDB { try $0.run("DELETE FROM note WHERE id LIKE 'selftest-legacy-%'") }
            try? store.withMirrorDB { try $0.run("DELETE FROM meta WHERE key='selftest_compaction_tick'") }
        }
        func left() -> Int {
            ((try? store.withMirrorDB { db in
                try db.query("SELECT COUNT(*) FROM note WHERE id LIKE 'selftest-legacy-%' AND points IS NULL") { Int($0.int64(0)) }
            })?.first) ?? -1
        }

        x.ws.startInkPointsCompaction()
        guard let task = x.ws.inkCompaction else { throw Failure("整理没起来") }
        final class Flag { var done = false }
        let finished = Flag()
        Task { @MainActor in await task.value; finished.done = true }
        var writes = 0, worst = 0.0
        while !finished.done && writes < 5000 {
            let t0 = CFAbsoluteTimeGetCurrent()
            try store.setMeta("selftest_compaction_tick", "\(writes)")
            worst = max(worst, CFAbsoluteTimeGetCurrent() - t0)
            writes += 1
            await sleep(0.002)
        }
        await task.value

        check(left() == 0, "\(n) 行旧格式笔迹全部转好（还剩 \(left()) 行）")
        check(writes > 0 && worst < 0.1,
              "整理期间主线程写库 \(writes) 次，最慢一次 \(Int(worst * 1000))ms（应 < 100ms；后台每批一个短事务，主线程只在两批之间等一下）")
    }

    /// 还原的完整流程（`BackupService.restore`，清理方案 P0-6）：留还原点 → 备份拷到库旁边并核对 → 关连接 → 原子替换。
    /// 备份面板还原后会退出 App；这里不退出，直接核对磁盘上的库。做完工作区就关了，所以排在最后。
    private func caseBackupRestore(_ x: Ctx) async throws {
        guard let folder = x.ws.folder, let store = x.ws.store else { throw Failure("工作区没开着") }
        let key = "selftest_restore_mark"
        try store.setMeta(key, "备份时")
        guard case .done(let backupURL) = BackupService.shared.run(folder: folder, store: store, force: true) else {
            throw Failure("备份没做成")
        }
        try store.setMeta(key, "备份之后改的")
        guard let item = BackupService.items(in: folder).first(where: { $0.url == backupURL }) else {
            throw Failure("备份列表里找不到刚做的那份")
        }
        let point = try BackupService.shared.restore(item, into: x.ws)

        check(x.ws.store == nil, "还原后这个工作区已关（备份面板接着会退出 App）")
        let reopened = try LibraryStore(workspaceFolder: folder)
        defer { reopened.close() }
        check(reopened.meta(key) == "备份时", "重新打开磁盘上的库：标记回到备份时（\(reopened.meta(key) ?? "没有")）")
        check(FileManager.default.fileExists(atPath: point.path) && BackupService.items(in: folder).contains { $0.isRestorePoint },
              "还原前的库留成了还原点（\(point.lastPathComponent)）")
        let restorePointStore = try SQLiteDB(readOnlyPath: point.path)
        let pointMark = try restorePointStore.query("SELECT value FROM meta WHERE key=?", [.text(key)]).first?["value"] as? String
        restorePointStore.close()
        check(pointMark == "备份之后改的", "还原点里是还原前那一刻的库（\(pointMark ?? "没有")）")
        let libDir = reopened.fileURL.deletingLastPathComponent()
        let left = try FileManager.default.contentsOfDirectory(atPath: libDir.path).filter { $0.contains(".restoring-") }
        check(left.isEmpty, "没留下换库用的临时文件（\(left.count) 个）")
    }

    /// 清理方案 P0-11：严格校验的客户端（Kimi）发现结构化结果里多一个没声明的键、或枚举外的值，就判整次调用失败。
    /// 原来网页 / 图片标签的 `content_type` 不在枚举里、`web_id` / `note_ref` 没声明，不关联 PDF 的习题组多一个 `group`，
    /// 画板在 `get_current_view` 里报成 empty；Agent 面板给 Agent 的上下文对画板 / 网页 / 图片写「No document is open」。
    private func caseMCPSchemas(_ x: Ctx) async throws {
        guard let delegate = AppDelegate.shared else { throw Failure("没有 AppDelegate") }
        let ws = x.ws
        guard let stateSchema = MCPTools.getState(app.mcp).outputSchema, let viewSchema = MCPTools.getCurrentView().outputSchema else {
            throw Failure("get_state / get_current_view 没有 outputSchema")
        }
        let bad = MCPSchemaCheck.malformed(stateSchema) + MCPSchemaCheck.malformed(viewSchema)
        check(bad.isEmpty, "两份 outputSchema 本身写得对" + (bad.isEmpty ? "" : "：\(bad.prefix(5))"))

        // 每种内容各备一份
        let note = try ws.createNote(title: "自测-MCP-笔记")
        let board = try ws.createBoard(title: "自测-MCP-画板")
        let web = try ws.createWebDoc(title: "自测-MCP-网页", files: ["index.html": Data("<p>自测</p>".utf8)], entry: "index.html")
        guard let noteURL = ws.noteURL(note) else { throw Failure("笔记没有文件") }
        let png = noteURL.deletingLastPathComponent().appendingPathComponent("自测-MCP-图片.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try rep?.representation(using: .png, properties: [:])?.write(to: png)
        let dir = (note.relPath as NSString).deletingLastPathComponent
        let image = NoteRef(sourceID: note.sourceID, relPath: dir.isEmpty ? png.lastPathComponent : dir + "/" + png.lastPathComponent)
        let input = ExerciseInput(page: nil, type: "single", number: "1", section: nil, stem: "1 + 1 = ?",
                                  options: [(key: "A", text: "2"), (key: "B", text: "3")], answer: "A", answerSource: "book",
                                  explanation: nil, region: nil, figure: nil)
        _ = try ws.importExercises(documentId: nil, group: "自测MCP", [try ExerciseImport.validate(input, seq: 0).get()], source: "selftest")
        let group = ExerciseScope.chapter(ExerciseScope.looseId, ["自测MCP"])   // 不关联 PDF 的一组

        let opens: [(kind: String, open: () throws -> DocTabModel)] = [
            ("pdf", { x.c.tabs.open(x.docId) }),
            ("markdown", { x.c.tabs.openMarkdown(note) }),
            ("board", { x.c.tabs.openBoard(board.id) }),
            ("exercises", { x.c.tabs.openExercises(group, newTab: true) }),
            ("schedule", { x.c.tabs.openSchedule() }),
            ("web", { x.c.tabs.openWebDoc(web.id) }),
            ("image", { x.c.tabs.openImage(image) }),
        ]
        func detail(_ e: [String]) -> String { e.isEmpty ? "" : "：" + e.prefix(4).joined(separator: "；") }
        for (kind, open) in opens {
            let tab = try open()
            await sleep(0.3)
            guard let c = delegate.readerWindowControllers.first(where: { $0.tabs.tab === tab }) else {
                check(false, "\(kind) 标签没开出来"); continue
            }
            defer { if c !== x.c { c.window?.close() } }
            let state = MCPFacade.shared.state(mcp: app.mcp)
            var e = MCPSchemaCheck.errors(state, against: stateSchema)
            check(e.isEmpty, "\(kind) 标签：get_state 符合声明的结构" + detail(e))
            let dto = ((state["windows"] as? [MCPObject]) ?? []).flatMap { ($0["tabs"] as? [MCPObject]) ?? [] }
                .first { $0["session_id"] as? String == tab.id.uuidString }
            check(dto?["content_type"] as? String == kind, "\(kind) 标签：get_state 报的是 \(dto?["content_type"] ?? "（没找到这个标签）")")
            let view = try MCPFacade.shared.currentView(windowId: c.windowId.uuidString)
            e = MCPSchemaCheck.errors(view, against: viewSchema)
            check(e.isEmpty, "\(kind) 标签：get_current_view 符合声明的结构" + detail(e))
            check(view["content_type"] as? String == kind, "\(kind) 标签：get_current_view 报的是 \(view["content_type"] ?? "nil")")
            let prompt = AgentPanelModel.context(of: c)?.promptText ?? ""
            check(!prompt.isEmpty && !prompt.contains("No document is open"), "\(kind) 标签：发给 Agent 的上下文说得出开着什么")
        }
        try? FileManager.default.removeItem(at: png)
    }

    /// 清理方案 P0-14：`DocTabModel.load` 换成空标签 / 文件找不到的两条分支原来都不清 `contentHash`——
    /// 改开笔记后 `reloadOCRState` 拿上一篇的哈希把 OCR 重新开起来、重建水印指纹；文件找不到那条连 OCR 都不重置，上一篇的识别文字留在内存里。
    /// 高亮的四种改动都进撤销栈（决策 10，清理方案 P0-42）：原来批注进、高亮不进，⌘Z 撤不回刚铺的高亮。
    /// 走阅读区的 ⌘Z 那条路（`performUndo`），每一步同时核对会话里的高亮与库里的行。
    /// 「同一目录共用一个标签」时，那个标签里的笔记存盘失败、还有没落盘的正文，点同目录的另一篇不在它里面换（清理方案 P0-45）：
    /// 原来照换，编辑区一拆，没存上的正文就没了（关窗 / 退出 P0-7 已经会问，换内容这条没拦）。用只读目录造存盘失败。
    private func caseSharedTabKeepsUnsaved(_ x: Ctx) async throws {
        guard let delegate = AppDelegate.shared else { throw Failure("没有 AppDelegate") }
        let ws = x.ws, fm = FileManager.default
        let a = try ws.createNote(title: "自测共用标签甲"), b = try ws.createNote(title: "自测共用标签乙")
        guard let dir = ws.noteURL(a)?.deletingLastPathComponent() else { throw Failure("笔记目录不在") }
        var spawned: [ReaderWindowController] = []
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            for c in spawned where c !== x.c {
                for e in c.window.map(MarkdownDocView.selfTestEditors) ?? [] { e.flush() }
                c.window?.close()
            }
            x.c.tabs.focusWindow()
        }
        let tA = x.c.tabs.openMarkdownShared(a)
        guard let cA = delegate.controller(owning: tA), let winA = cA.window else { throw Failure("甲没开出标签") }
        spawned.append(cA)
        var editors: [MarkdownDocView] = []
        _ = await wait(3) { editors = MarkdownDocView.selfTestEditors(in: winA).filter { $0.ref == a }; return !editors.isEmpty }
        guard let ed = editors.first else { throw Failure("甲的编辑区没出来") }

        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        ed.box.text = "还没存上的一段"
        ed.flush()
        check(ed.hasUnsavedFailure, "目录只读：存盘失败，正文留在编辑区")
        let tB = cA.tabs.openMarkdownShared(b)
        if let cB = delegate.controller(owning: tB) { spawned.append(cB) }
        check(tB !== tA, "点同目录的另一篇：另开标签（共用的那个里有没存上的正文，不在它里面换）")
        check(tA.noteRef == a, "原来的标签还显示甲（现在显示 \(tA.noteRef?.title ?? "别的")）")
        check(tB.noteRef == b, "乙开在新标签里")
        await sleep(0.3)
        check(ed.window === winA && ed.box.text == "还没存上的一段", "甲的编辑区还在、没存上的正文还在")

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        ed.flush()
        check(ws.noteBody(a) == "还没存上的一段", "目录能写了：存得上")
    }

    private func caseHighlightUndo(_ x: Ctx) async throws {
        let s = x.s, rv = try x.rv()
        func mine(_ id: UUID) -> Highlight? { s.highlights.first { $0.id == id } }
        func stored(_ id: UUID) -> Highlight? { x.ws.highlights(documentId: x.docId).first { $0.id == id } }
        func settled(_ want: Highlight?, _ id: UUID) async -> Bool {
            await wait(3) { mine(id) == want && stored(id)?.color == want?.color && stored(id)?.style == want?.style
                && (stored(id) == nil) == (want == nil) }
        }
        let h = Highlight(page: 0, anchor: CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.02), quote: "自测高亮",
                          rects: [CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.02)], color: Highlight.palette[0].color)
        s.addHighlights([h])
        check(await settled(h, h.id), "铺高亮：会话与库里都有")
        rv.performUndo(redo: false)
        check(await settled(nil, h.id), "撤销铺高亮：会话里没了（\(mine(h.id) == nil ? "没了" : "还在")），库里的行也删了（\(stored(h.id) == nil ? "删了" : "还在")）")
        rv.performUndo(redo: true)
        check(await settled(h, h.id), "重做：高亮回来，库里也回来（\(stored(h.id) == nil ? "库里没有" : "库里有")）")

        let blue = Highlight.palette[2].color
        rv.recolorHighlight(h.id, color: blue)
        check(await wait(3) { mine(h.id)?.color == blue && stored(h.id)?.color == blue }, "改色：会话与库里都换了")
        rv.performUndo(redo: false)
        check(await wait(3) { mine(h.id)?.color == h.color && stored(h.id)?.color == h.color }, "撤销改色：颜色回到原来的（库里 \(stored(h.id)?.color == h.color ? "也回了" : "没回")）")

        rv.restyleHighlight(h.id, style: .underline)
        check(await wait(3) { mine(h.id)?.style == .underline && stored(h.id)?.style == .underline }, "改画法：会话与库里都换了")
        rv.performUndo(redo: false)
        check(await wait(3) { mine(h.id)?.style == .fill && stored(h.id)?.style == .fill }, "撤销改画法：回到铺色")

        rv.deleteHighlight(h.id)
        check(await settled(nil, h.id), "删高亮：会话与库里都没了")
        rv.performUndo(redo: false)
        check(await wait(3) { mine(h.id) != nil && stored(h.id) != nil }, "撤销删除：高亮回来，库里也回来（\(stored(h.id) == nil ? "库里没有" : "库里有")）")

        s.highlights.removeAll { $0.id == h.id }   // 收尾（不进撤销栈）
        _ = await wait(3) { stored(h.id) == nil }
    }

    private func caseLeaveContent(_ x: Ctx) async throws {
        let tab = x.c.tabs.tab
        let s = tab.session
        guard let store = x.ws.store else { throw Failure("库没开") }
        if tab.docID != x.docId { tab.select(x.docId) }
        let hash = s.contentHash
        guard !hash.isEmpty else { throw Failure("自测那本书没有内容哈希") }
        // 给这本书塞三页 OCR 缓存，让它像「识别过的书」一样一打开就启用 OCR
        let payload = try JSONEncoder().encode(OCRPagePayload(w: 595, h: 842, runs: [TextRun(text: "自测识别的一行", x: 0.1, y: 0.1, w: 0.5, h: 0.03)]))
        let provider = OCRBackend.current.providerID
        for p in 0..<3 { try store.upsertOCRPage(OCRPage(contentHash: hash, page: p, provider: provider, payload: payload, createdAt: Date())) }
        defer {
            try? store.deleteOCRPages(contentHash: hash)
            if tab.docID != x.docId { tab.select(x.docId) }
            s.reloadOCRState()
        }
        func openWithOCR() async throws {
            if tab.docID != x.docId { tab.select(x.docId) } else { s.reloadOCRState() }
            s.enqueueOCR([0, 1, 2])
            guard await wait(5, { s.ocrEnabled && !s.ocrRuns.isEmpty }) else { throw Failure("有 OCR 缓存的书没自动启用 OCR（前提不成立）") }
        }
        func expectCleared(_ what: String) async {
            await sleep(0.5)   // 后台的缓存读 / 水印指纹若还按上一篇跑，这段时间里会回来写
            check(s.contentHash.isEmpty, "\(what)：内容哈希清空（还是 \(s.contentHash.prefix(8))…）")
            check(!s.ocrEnabled && s.ocrRuns.isEmpty, "\(what)：OCR 关着、没有上一篇的识别文字（开着 \(s.ocrEnabled)，\(s.ocrRuns.count) 页）")
        }

        // ① 换到一本文件找不到的书
        try await openWithOCR()
        let missing = try store.findOrCreate(hash: "selftest-missing-\(UUID().uuidString)", title: "自测-找不到的书", pageCount: 3,
                                             path: "/nonexistent/selftest-missing.pdf").document
        x.ws.reloadDocumentList()
        tab.select(missing.id)
        check(tab.missingDoc != nil, "文件找不到：显示重新定位提示")
        await expectCleared("换到文件找不到的书")

        // ② 换回来，再在同一个标签里改开一篇笔记
        try await openWithOCR()
        let note = try x.ws.createNote(title: "自测-换走")
        tab.openMarkdown(note)
        await expectCleared("PDF 标签改开笔记")
    }

    /// 清理方案 P0-31：画板每次视口变化，「正在写」「分页」「框选」三张全屏图层原来都整屏重画一遍，空的也画。
    private func caseScratchPanEmpty(_ x: Ctx) async throws {
        let b = try x.ws.createBoard(title: "自测平移")
        guard let delegate = AppDelegate.shared else { throw Failure("没有 AppDelegate") }
        let (bc, tab) = try delegate.showBoard(b.id, in: x.ws, activate: false)
        defer { if bc !== x.c { bc.window?.close() } }
        guard await wait(5, { tab.session.isBoard && bc.selfTestScratchPad != nil }), let pad = bc.selfTestScratchPad else {
            throw Failure("画板没开出来")
        }
        await sleep(0.5)
        _ = Probe.take()
        for i in 0..<30 {
            pad.selfTestPan(dx: CGFloat(i % 2 == 0 ? 12 : -9), dy: 7)
            pad.displayIfNeeded()
            await sleep(0.01)
        }
        await sleep(0.2)
        let c = Probe.take()
        let draws = (c["scratch.liveDraw"] ?? 0) + (c["scratch.pagesDraw"] ?? 0) + (c["scratch.lassoDraw"] ?? 0)
        check(draws == 0, "平移 30 次：空着的「正在写」/ 分页 / 框选层重画 \(draws) 次（应为 0；正在写 \(c["scratch.liveDraw"] ?? 0)、"
              + "分页 \(c["scratch.pagesDraw"] ?? 0)、框选 \(c["scratch.lassoDraw"] ?? 0)）")
    }

    private func caseMarkdownEmbed(_ x: Ctx) async throws {
        guard let delegate = AppDelegate.shared else { throw Failure("App 没就绪") }
        let src = NoteRoot.workspaceID
        let a = try x.ws.createNote(named: "自测甲", text: "甲的正文\n", in: src, folder: "")
        let b = try x.ws.createNote(named: "自测乙", text: "乙嵌了甲：\n\n![[自测甲]]\n", in: src, folder: "")
        let c = try x.ws.createNote(named: "自测丙", text: "丙的正文\n", in: src, folder: "")
        let (bc, _) = try delegate.showMarkdown(b, in: x.ws, activate: false)
        defer { if bc !== x.c { bc.window?.close() } }
        await sleep(1.0)   // 等笔记标签装好（编辑器订阅存盘通知）
        _ = Probe.take()
        for k in 1...5 {   // 在丙里「打字」：自动保存 5 次
            try x.ws.saveNoteBody(c, text: "丙的正文 \(k)\n")
            await sleep(0.1)
        }
        var n = Probe.take()["md.reloadEmbeds"] ?? 0
        check(n == 0, "开着嵌了「甲」的乙，丙存了 5 次：乙重画嵌入 \(n) 次（应为 0）")
        try x.ws.saveNoteBody(a, text: "甲的正文（改过）\n")
        await sleep(0.3)
        n = Probe.take()["md.reloadEmbeds"] ?? 0
        check(n == 1, "甲存了 1 次：乙重画嵌入 \(n) 次（应为 1）")
    }

    private func caseSmoke(_ x: Ctx) async throws {
        let rv = try x.rv()
        let t0 = Date()
        var reached = 0
        for p in stride(from: 0, to: x.pageCount, by: 20) {
            if await goto(x, page: p) { reached += 1 }
        }
        check(reached == (x.pageCount + 19) / 20, "整本隔 20 页跳一次，都跳到了（\(reached) 次，\(Self.ms(since: t0))）")
        for factor in [1.6, 1.6, 1 / 1.6, 1 / 1.6] {
            let b = rv.clipView.bounds
            _ = rv.commandWheel(factor: factor, docPoint: NSPoint(x: b.midX, y: b.midY))
            _ = await wait(5) { !rv.isZooming }
            await sleep(0.5)
        }
        check(abs(rv.zoom - 1) < 0.05, String(format: "缩放来回后回到 %.2f 倍", rv.zoom))
        let p = x.s.currentPageIndex
        let shown = await wait(8) { rv.images[p] != nil }
        check(shown, "当前页有页图")
        metric("内存 \(Self.footprintMB()) MB")
    }
}

// MARK: - 收笔交接核对

/// 每一拍（CA 提交之后）核对一页：会话里这一页已收笔的每一笔都在整页笔迹层或「正在写」层里（且那层有内容、不在后台出图）；
/// 正在写的那一笔所在的「正在写」层有内容。任何一拍不满足，屏幕上那一帧就少了笔 = 用户看到的闪一下。
@MainActor
final class HandoffWatch {
    private let rv: ReaderView
    private let page: Int
    private var observer: CFRunLoopObserver?
    private(set) var turns = 0, missing = 0, liveBlank = 0, inkPending = 0
    /// 新一笔头一帧晚到的拍数：「正在写」那层刚换成这一笔、这一拍还没画上（交接后那层是空的，晚一帧才出现）。
    /// 不是闪：屏幕上原来就没有它。改动前后都有（2026-12-05 对照：收笔补画之前的版本 12 遍里 2 次），只报不判。
    private(set) var liveFirstFrameLate = 0
    private(set) var firstMissing: String?
    private(set) var firstLiveBlank: String?
    /// 在「正在写」那层上画出来过的笔（之后再没内容 = 画出来又没了，才是闪）。
    private var shownOnLive: Set<UUID> = []

    init(rv: ReaderView, page: Int) {
        self.rv = rv
        self.page = page
    }

    func start() {
        let o = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue,
                                                   true, CFIndex.max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.inspect() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        observer = o
    }

    func stop() {
        if let o = observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes) }
        observer = nil
    }

    private func inspect() {
        guard let g = rv.groups[page] else { return }
        turns += 1
        let s = rv.session
        let done = s.strokes.filter { $0.page == page && s.visibleLayerIDs.contains($0.layerId) }
        let inInk = Set(g.ink.strokes.map(\.id))
        // 收笔那一拍整页层还没轮到更新时，这一笔仍在「正在写」那层上（有内容）——屏幕上有它，不算少
        let onLive = g.live.contents != nil ? Set(g.live.strokes.map(\.id)) : []
        let lost = done.filter { !inInk.contains($0.id) && !onLive.contains($0.id) }
        if !lost.isEmpty {
            missing += 1
            if firstMissing == nil {
                firstMissing = "会话 \(done.count) 笔、整页层 \(g.ink.strokes.count) 笔，缺 \(lost.count) 笔；正在写的层 \(g.live.strokes.count) 笔"
            }
        }
        if !g.ink.strokes.isEmpty && g.ink.contents == nil { missing += 1 }
        if g.ink.isRenderingInBackground { inkPending += 1 }
        if let live = s.liveStroke, live.page == page, g.live.strokes.first?.id == live.id {
            if g.live.contents != nil { shownOnLive.insert(live.id) }
            else if !shownOnLive.contains(live.id) { liveFirstFrameLate += 1 }
        }
        if let live = s.liveStroke, live.page == page, g.live.strokes.first?.id == live.id, g.live.contents == nil,
           shownOnLive.contains(live.id) {
            liveBlank += 1
            if firstLiveBlank == nil {
                let f = g.live.frame
                firstLiveBlank = "第 \(turns) 拍：这一笔 \(live.points.count) 点（层上那份 \(g.live.strokes.first?.points.count ?? 0) 点），"
                    + "层 \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))，等着重画=\(g.live.needsDisplay())，"
                    + "密度 \(String(format: "%.2f", g.live.contentsScale))，挂在组上=\(g.live.superlayer === g)，组在文档里=\(g.superlayer != nil)"
            }
        }
    }
}

// MARK: - 主线程忙闲

/// 主线程 runloop 每一拍从醒来到再睡之间的时长（含 CA 提交：观察者排在最后）。
/// 累计 = 这段时间主线程一共忙了多久；最长一拍 = 最大的那次卡顿。
final class MainBusyMeter {
    private var observer: CFRunLoopObserver?
    private var wake: CFAbsoluteTime = 0
    private(set) var busy: Double = 0
    private(set) var longest: Double = 0
    private(set) var turns = 0

    func start() {
        wake = CFAbsoluteTimeGetCurrent()
        let o = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.allActivities.rawValue,
                                                   true, CFIndex.max) { [unowned self] _, activity in
            let now = CFAbsoluteTimeGetCurrent()
            if activity == .afterWaiting {
                self.wake = now
            } else if activity == .beforeWaiting, self.wake > 0 {
                let d = now - self.wake
                self.busy += d
                self.longest = max(self.longest, d)
                self.turns += 1
                self.wake = 0
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        observer = o
    }

    func stop() {
        if let o = observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes) }
        observer = nil
    }
}

// MARK: - 测试数据

enum Fixtures {
    /// 生成一份每页都是真文字（有文字层，能拖选）的 PDF：A4，页眉 + 三十多行中英混排。
    static func makeTextPDF(at url: URL, pages: Int) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw SelfTest.Failure("建不了 PDF") }
        let font = CTFontCreateWithName("PingFang SC" as CFString, 12, nil)
        let head = CTFontCreateWithName("PingFang SC" as CFString, 18, nil)
        for p in 0..<pages {
            ctx.beginPDFPage(nil)
            let s = NSMutableAttributedString(string: "第 \(p + 1) 页　自测用的文字\n\n",
                                              attributes: [kCTFontAttributeName as NSAttributedString.Key: head])
            for line in 0..<34 {
                s.append(NSAttributedString(
                    string: "第 \(line + 1) 行：UniReader 自测，The quick brown fox jumps over the lazy dog \(p * 100 + line)。\n",
                    attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            }
            let setter = CTFramesetterCreateWithAttributedString(s)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 50, dy: 50), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
#endif
