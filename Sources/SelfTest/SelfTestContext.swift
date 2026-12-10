#if DEBUG
import AppKit
import UniCore

/// 用例共用的现场：那篇 200 页的 PDF 开在一扇窗口里，工作区、报告、随机种子都在这儿；外加用例共用的动作。
///
/// 🔴 `s` 固定是那篇 PDF 所在标签的会话（`pdfTab`），不随「当前标签」变（清理方案 §2.6 / AM D.6）；
/// 阅读区视图每次现取（窗格可能重建它）。
@MainActor
final class SelfTestContext {
    let app: AppModel
    let c: ReaderWindowController
    let ws: WorkspaceManager
    let docId: String
    let pageCount: Int
    /// 那篇 PDF 所在的标签（`c` 的标签，一扇窗口一个，固定不变）。
    let pdfTab: DocTabModel
    let out: URL
    let seed: UInt64
    let report: SelfTestReport
    /// 开跑时 PDF 那扇窗口的位置与大小（`make` 摆的，见 `homeFrame(in:)`）。
    let homeFrame: NSRect

    /// 屏幕可用区里四周各留 40pt、靠左上摆一扇 1280×860 的窗（屏小就缩）。
    /// 🔴 必须整扇落在可用区里（清理方案第 93 项）：原来写死 (40,60,1280,860)，笔记本屏底下 Dock 占 97pt 放不下，
    /// AppKit 按可用区把它推上去、压矮（另开标签、摆回位置时都会再推一次），推的那一刻 Dock 的大小不同结果就差几点，
    /// 现场核对于是时有时无地报「窗口位置变了」。落在可用区里的窗口，另开 / 关掉标签都不挪（实测）。
    static func homeFrame(in visible: NSRect) -> NSRect {
        let margin: CGFloat = 40
        let w = min(1280, visible.width - 2 * margin), h = min(860, visible.height - 2 * margin)
        return NSRect(x: visible.minX + margin, y: visible.maxY - margin - h, width: w, height: h).integral
    }

    var s: DocSession { pdfTab.session }

    private init(app: AppModel, c: ReaderWindowController, ws: WorkspaceManager, docId: String, homeFrame: NSRect,
                 out: URL, seed: UInt64, report: SelfTestReport) {
        self.app = app
        self.homeFrame = homeFrame
        self.c = c
        self.ws = ws
        self.docId = docId
        self.out = out
        self.seed = seed
        self.report = report
        pdfTab = c.tabs.tab
        pageCount = c.tabs.tab.session.pdf?.pageCount ?? 0
    }

    func rv() throws -> ReaderView {
        guard let v = c.selfTestReaderView else { throw SelfTestFailure("阅读区不在") }
        return v
    }

    // MARK: - 准备

    /// 生成 200 页文字 PDF → 经 `MCPFacade` 建工作区 / 导入 / 打开 → 等阅读区出首屏页图。
    static func make(app: AppModel, outDir: URL, seed: UInt64, report: SelfTestReport) async throws -> SelfTestContext {
        let data = outDir.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let pdfURL = data.appendingPathComponent("selftest-200.pdf")
        let t0 = Date()
        try Fixtures.makeTextPDF(at: pdfURL, pages: 200)
        report.metric("生成测试 PDF（200 页文字）\(ms(since: t0))")

        let wsPath = data.appendingPathComponent("SelfTest.unrd").path
        let t1 = Date()
        let made = try MCPFacade.shared.createWorkspace(path: wsPath, activate: false)
        guard let wid = made["window_id"] as? String else { throw SelfTestFailure("建工作区没有返回窗口") }
        let imp = try await MCPTools.importPDF(path: pdfURL.path, workspacePath: wsPath, group: nil)
        guard let docId = (imp["document"] as? MCPObject)?["id"] as? String else { throw SelfTestFailure("导入没有返回文档") }
        let opened = try MCPFacade.shared.openDocument(documentId: docId, workspacePath: wsPath, windowId: wid,
                                                        page: 1, activate: false)
        let c = try MCPFacade.shared.controller(windowId: opened["window_id"] as? String ?? wid)
        let home = homeFrame(in: (c.window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
        c.window?.setFrame(home, display: true)
        let ready = await poll(20) {
            guard let v = c.selfTestReaderView else { return false }
            return v.didSetup && !v.groups.isEmpty && v.images[v.session.currentPageIndex] != nil
        }
        report.check(ready, "建工作区 → 导入 → 打开，阅读区出了首屏页图（\(ms(since: t1))）")
        guard ready, let ws = WorkspaceRegistry.shared.openManagers.first(where: { $0.document(id: docId) != nil }) else {
            throw SelfTestFailure("阅读区没就绪")
        }
        // 从已知的界面状态开始：侧栏展开（偏好设置里留着上一次收起的状态时，侧栏一行都看不见，点侧栏 / 读侧栏格子的用例全落空）
        if c.sidebarItem.isCollapsed { c.sidebarItem.isCollapsed = false }
        try await Task.sleep(nanoseconds: 500_000_000)
        report.check(c.window?.frame == home, "PDF 那扇窗口摆在屏幕可用区里 \(home)（实际 \(c.window.map { "\($0.frame)" } ?? "无")）")
        return SelfTestContext(app: app, c: c, ws: ws, docId: docId, homeFrame: home, out: outDir, seed: seed, report: report)
    }

    // MARK: - 记录与等待

    func check(_ ok: Bool, _ msg: String) { report.check(ok, msg) }
    func metric(_ msg: String) { report.metric(msg) }

    func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    /// 等条件成立（每 50ms 看一次），超时返回假。
    func wait(_ timeout: Double, _ cond: () -> Bool) async -> Bool { await Self.poll(timeout, cond) }

    private static func poll(_ timeout: Double, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return cond()
    }

    static func ms(since t: Date) -> String { "\(Int(Date().timeIntervalSince(t) * 1000))ms" }
    func ms(since t: Date) -> String { Self.ms(since: t) }

    /// 做一次改动，等 `done` 成立（最多 `timeout` 秒），返回这段时间里的计数和等没等到。
    func counting(_ change: () -> Void, until done: () -> Bool, timeout: Double = 3) async -> (counts: ProbeCounts, settled: Bool) {
        _ = Probe.take()
        change()
        let settled = await wait(timeout, done)
        return (Probe.take(), settled)
    }

    // MARK: - 共用动作

    /// 按平板节奏画几笔（每笔 60 点，8ms 一点 ≈ 平板 125Hz），回传笔点数。
    @discardableResult
    func drawStrokes(count: Int, row0: Int = 0) async -> Int {
        let page = s.currentPageIndex, n = 60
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
    func goto(page: Int) async -> Bool {
        s.jump(page: page, frac: 0, kind: .toc, label: "自测", origin: "selftest")
        let ok = await wait(5) { self.s.currentPageIndex == page }
        await sleep(0.4)
        return ok
    }

    /// 竖着滚一段（占视口高的比例），等停手后的补渲跑完。
    func pan(_ rv: ReaderView, by frac: CGFloat, settle: Double = 0.35) async {
        var o = rv.clipView.bounds.origin
        o.y += rv.clipView.bounds.height * frac
        rv.scrollClip(to: o)
        await sleep(settle)
    }

    /// 以视口中心为锚一下缩到 `target` 倍（⌘+滚轮那条路），等缩放停、补渲跑完。
    func zoom(_ rv: ReaderView, to target: CGFloat, settle: Double = 0.6) async {
        guard abs(rv.zoom - target) > 0.01 else { return }
        let b = rv.clipView.bounds
        _ = rv.commandWheel(factor: target / rv.zoom, docPoint: NSPoint(x: b.midX, y: b.midY))
        _ = await wait(5) { !rv.isZooming }
        await sleep(settle)
    }

    /// 等会话里的笔迹与「已落库」快照对上（落库是订阅里跳一拍才做的）。
    @discardableResult
    func waitInkPersisted(_ timeout: Double = 10) async -> Bool {
        await wait(timeout) { self.s.persistedStrokes.isClean(self.s.strokes) }
    }

    /// 库里这篇 PDF 的全部笔迹 id（不只是内存里那几页：`session.strokes` 只装着看得见附近的页，见 `INK-PAGING-PLAN.md`）。
    func inkSnapshot() -> Set<String> {
        Set(((try? ws.store?.inkRows(documentId: docId, kind: InkStroke.noteKind)) ?? []).map(\.id))
    }

    /// 删掉 `before`（`inkSnapshot()`）之后加的笔迹：内存里有的从会话里删（对账照常删库），已经卸出内存的页直接从库里删。
    func removeInk(addedSince before: Set<String>) async {
        await waitInkPersisted()
        let added = Set(inkSnapshot().subtracting(before).compactMap(UUID.init(uuidString:)))
        guard !added.isEmpty else { return }
        s.strokes.removeAll { added.contains($0.id) }
        _ = try? ws.saveInkBatch(documentId: docId, upserts: [], deletes: Array(added))
        await waitInkPersisted()
    }

    /// 收掉用例开出来的一个标签：另开的窗口关掉；开在了 PDF 那个标签里（换了它的内容）就换回那篇 PDF。
    func dismiss(_ other: ReaderWindowController) {
        if other === c { pdfTab.select(docId); return }
        other.window?.close()
    }

    /// Inspector 回到信息页并收起（用例开跑前的样子）。
    func resetInspector() async {
        c.selfTestInspector.show(tab: .info)
        c.setInspector(open: false)
        await sleep(0.7)
    }

    /// 自测窗口不抢前台、当不了真正的前台窗口；要量前台窗口的行为（实化范围多一屏）时把它当作前台窗口。
    /// 阅读区「算不算前台窗口」只认窗口外壳的 `WindowChrome.isKeyWindow` 这一个输入（清理方案 §2.6 / AM D.8），这里只改它；
    /// 窗格下一拍刷新时交给阅读区。
    func treatAsFrontWindow(_ on: Bool) {
        c.chrome.isKeyWindow = on || (c.window?.isKeyWindow ?? false)
    }

    // MARK: - 现场

    /// 用例开跑前的样子。每项用例跑完都要回到这样（`SelfTestCase` 的规矩）。
    struct Scene: Equatable {
        var windows: Set<ObjectIdentifier>
        var content: TabContent?
        var missingDoc: Bool
        /// 倍率按 0.05 一档比（缩回 1 倍有浮点误差）。
        var zoomStep: Int?
        var inspectorOpen: Bool
        var inspectorTab: InspectorTab
        var searchQuery: String
        var frame: NSRect?
        var treatedAsFront: Bool
        /// 库里这篇 PDF 的笔迹 / 文字批注 / 高亮各几条（用例加的数据要自己删掉）。
        var inkRows: Int
        var textNotes: Int
        var highlights: Int

        func differences(from want: Scene) -> [String] {
            var d: [String] = []
            if windows != want.windows { d.append("窗口 \(want.windows.count) → \(windows.count) 扇") }
            if content != want.content || missingDoc != want.missingDoc { d.append("PDF 那个标签没显示回那篇 PDF") }
            if zoomStep != want.zoomStep {
                d.append("倍率 \(want.zoomStep.map { String(format: "%.2f", Double($0) / 20) } ?? "无") → \(zoomStep.map { String(format: "%.2f", Double($0) / 20) } ?? "无")")
            }
            if inspectorOpen != want.inspectorOpen || inspectorTab != want.inspectorTab { d.append("Inspector 没摆回（\(inspectorOpen ? "开着" : "收着")、\(inspectorTab)）") }
            if searchQuery != want.searchQuery { d.append("查找词还在（\(searchQuery)）") }
            if frame != want.frame { d.append("窗口位置 / 大小变了（\(want.frame.map { "\($0)" } ?? "无") → \(frame.map { "\($0)" } ?? "无")）") }
            if treatedAsFront != want.treatedAsFront { d.append("还当着前台窗口") }
            if inkRows != want.inkRows { d.append("库里的笔迹 \(want.inkRows) → \(inkRows) 笔") }
            if textNotes != want.textNotes { d.append("库里的文字批注 \(want.textNotes) → \(textNotes) 条") }
            if highlights != want.highlights { d.append("库里的高亮 \(want.highlights) → \(highlights) 条") }
            return d
        }
    }

    func scene() -> Scene {
        let rv = try? rv()
        return Scene(windows: Set((AppDelegate.shared?.readerWindowControllers ?? []).map(ObjectIdentifier.init)),
                     content: pdfTab.content, missingDoc: pdfTab.missingDoc != nil,
                     zoomStep: rv.map { Int(($0.zoom * 20).rounded()) },
                     inspectorOpen: !c.selfTestInspectorCollapsed, inspectorTab: c.selfTestInspector.currentTab,
                     searchQuery: s.searchQuery, frame: c.window?.frame,
                     treatedAsFront: c.chrome.isKeyWindow && !(c.window?.isKeyWindow ?? false),
                     inkRows: (try? ws.store?.inkCount(documentId: docId)) ?? -1,
                     textNotes: ws.textNotes(documentId: docId).count, highlights: ws.highlights(documentId: docId).count)
    }

    /// 跑完一项后核对现场；对不上记一条失败，并把界面摆回（数据摆不回，就以眼下为准），免得连累后面的用例。
    /// 返回下一项用例的开跑现场。
    func expectScene(_ want: Scene, after key: String) async -> Scene {
        let diffs = scene().differences(from: want)
        guard !diffs.isEmpty else { return want }
        check(false, "「\(key)」没收拾好现场：\(diffs.joined(separator: "；"))")
        await restore(want)
        return scene()
    }

    private func restore(_ want: Scene) async {
        for other in AppDelegate.shared?.readerWindowControllers ?? [] where !want.windows.contains(ObjectIdentifier(other)) {
            other.window?.close()
        }
        if pdfTab.content != want.content || pdfTab.missingDoc != nil { pdfTab.select(docId) }
        if !s.searchQuery.isEmpty { s.clearSearch() }
        treatAsFrontWindow(false)
        if let f = want.frame, c.window?.frame != f {
            c.window?.setFrame(f, display: true)
            try? rv().refitNow()
        }
        if let step = want.zoomStep, let v = try? rv() { await zoom(v, to: CGFloat(step) / 20) }
        c.selfTestInspector.show(tab: want.inspectorTab)
        c.setInspector(open: want.inspectorOpen)
        await sleep(0.7)
    }
}

/// 用例里「前提不成立 / 走不下去」时抛的错（报告里记成「执行出错」）。
struct SelfTestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

extension ProbeCounts {
    /// 整页笔迹层在主线程上整页画了几次（画成位图 `inkLayerRender` + 万一走了系统现画那条路 `inkLayerDraw`）。
    var fullInkRenders: Int { self[.inkLayerRender] + self[.inkLayerDraw] }
}
#endif
