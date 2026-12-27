#if DEBUG
import ObjectiveC
import PDFKit
import UIKit
import UniCore
import UniStore

/// iOS 版自测（只在 Debug 包里）：App 自己走一遍「建工作区 → 导入 → 读 → 标注 → 写字 → 合上再打开」，核对界面状态与库里的数据，
/// 沿途截图。环境变量 `UNIREADER_SELFTEST` = 报告放哪个目录；`bash ios/selftest.sh` 会另给一个临时家目录，不碰用户的数据。
@MainActor
final class SelfTest {
    let router: AppRouter
    private let window: UIWindow
    let out: URL
    private var lines: [String] = []
    private var failed = 0
    private let began = Date()
    /// 窗口在后面时系统会给 App 降速（定时器几秒才走一下），自测期间不许。
    private let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "selftest")

    init(router: AppRouter, window: UIWindow, out: URL) {
        self.router = router
        self.window = window
        self.out = out
        try? FileManager.default.removeItem(at: out.appendingPathComponent("report.txt"))
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    private static var exceptionFile = ""

    func start() {
        // Mac 上跑时事件循环会把 Objective-C 异常吞掉（真机上是闪退）：抛出的当下就记下原因和位置
        Self.exceptionFile = out.appendingPathComponent("exception.txt").path
        _ = objc_setExceptionPreprocessor { e in
            if let x = e as? NSException {
                let text = "\(x.name.rawValue)：\(x.reason ?? "")\n" + Thread.callStackSymbols.joined(separator: "\n") + "\n\n"
                let old = (try? String(contentsOfFile: SelfTest.exceptionFile, encoding: .utf8)) ?? ""
                try? (old + text).write(toFile: SelfTest.exceptionFile, atomically: true, encoding: .utf8)
            }
            return e
        }
        Task {
            // `UNIREADER_SELFTEST_PART`：read = 阅读与标注，rest = 笔记 / 画板 / 习题 / 连服务器，find = 网页 / 文字识别 / 书库搜索 / 备份；不给 = 都跑。
            // pad = 输入板，要另一头有 Mac 端（`ios/selftest.sh pad`）。pencil = 经系统触摸写字，要另一头替人画（`SelfTest+Pencil`）。
            // 互不依赖、各用各的工作区，Mac 上分三份同时跑
            let part = ProcessInfo.processInfo.environment["UNIREADER_SELFTEST_PART"]
            do {
                await pause(0.5)
                InkClipboard.board = .withUniqueName()   // 不碰用户的剪贴板
                let index = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-index-" + (part ?? "all"), isDirectory: true)
                try? FileManager.default.removeItem(at: index)
                SearchIndex.testRoot = index   // 搜索索引也不写进用户的
                Self.removeLeftovers()
                if part == "pad" {
                    try await pad()
                } else if part == "pencil" {
                    try await pencil()
                } else {
                    let all = !["read", "rest", "find"].contains(part)
                    if all || part == "read" { try await reading() }
                    if all || part == "rest" { try await writingThings(); try await starter(); try await serverSync() }
                    if all || part == "find" { try await finding() }
                }
            } catch { check(false, "中断：\(error)") }
            log(failed == 0 ? "结论：PASS" : "结论：FAIL（\(failed) 项）")
            exit(failed == 0 ? 0 : 1)
        }
    }

    func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
        if !ok { failed += 1 }
        let d = ok ? "" : detail()
        log("\(ok ? "✔" : "✘") \(what)\(d.isEmpty ? "" : "：\(d)")")
    }

    /// 边跑边写：中途卡住 / 崩了也看得到停在哪一步。
    func log(_ line: String) {
        lines.append(String(format: "%5.1fs ", Date().timeIntervalSince(began)) + line)
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// 等到条件成立（最多 `t` 秒）。
    func wait(_ t: Double = 5, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(t)
        while Date() < end { if cond() { return true }; await pause(0.03) }
        return cond()
    }

    func shot(_ name: String) {
        let img = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try? img.pngData()?.write(to: out.appendingPathComponent(name + ".png"))
    }

    struct Stop: Error, CustomStringConvertible { let description: String }

    // MARK: 用例

    /// 以前的自测中途崩了 / 被掐断会留下工作区（真机上用户在首页看得到）。只删自测自己起的名字：「自测-」+ 8 位十六进制。
    private static func removeLeftovers() {
        let root = WorkspaceRegistry.documentsRoot, fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name.wholeMatch(of: /自测-[0-9A-F]{8}\.unrd/) != nil {
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
        WorkspaceRegistry.shared.reload()
    }

    /// 笔记、画板、习题：要一个有一本书的工作区，书先开着。
    private func writingThings() async throws {
        let folder = WorkspaceRegistry.documentsRoot.appendingPathComponent("自测-" + UUID().uuidString.prefix(8) + ".unrd", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try WorkspaceManager.createWorkspace(at: folder)
        await router.open(folder)
        guard let split = router.current else { throw Stop(description: "工作区没打开") }
        let doc = try await importSample(into: split.workspace)
        split.open(documentId: doc)
        guard await wait(8, { split.reader?.reader?.didSetup == true }) else { throw Stop(description: "阅读区没落位") }
        try await notes(split, doc: doc)
        try await boards(split)
        try await exercises(split)
        try await schedule(split)
        router.showLauncher()
        await pause(0.3)
    }

    /// 网页、文字识别、书库搜索、备份：各用一个有一本书的工作区就够。
    private func finding() async throws {
        let folder = WorkspaceRegistry.documentsRoot.appendingPathComponent("自测-" + UUID().uuidString.prefix(8) + ".unrd", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try WorkspaceManager.createWorkspace(at: folder)
        await router.open(folder)
        guard let split = router.current else { throw Stop(description: "工作区没打开") }
        let doc = try await importSample(into: split.workspace)
        try await webPages(split, doc: doc)
        try await ocr(split)
        try await librarySearch(split, doc: doc)
        try await noteBlocks(split, doc: doc)
        try await tidy(split, doc: doc)
        try await backups(split, doc: doc)
        router.showLauncher()
        await pause(0.3)
    }

    private func reading() async throws {
        shot("1-首页")
        // 名字随机、跑完删掉：真机上跑时不碰用户自己的工作区
        let name = "自测-" + UUID().uuidString.prefix(8)
        let folder = WorkspaceRegistry.documentsRoot.appendingPathComponent(name + ".unrd", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try WorkspaceManager.createWorkspace(at: folder)
        WorkspaceRegistry.shared.reload()
        check(WorkspaceRegistry.shared.recents.contains { $0.name == name }, "新建的工作区出现在首页")
        await router.open(folder)
        guard let split = router.current else { throw Stop(description: "工作区没打开") }
        let ws = split.workspace

        let doc = try await importSample(into: ws)
        await pause(0.4)
        shot("2-书库")
        split.open(documentId: doc)
        guard await wait(8, { split.reader?.reader?.didSetup == true }), let r = split.reader?.reader else { throw Stop(description: "阅读区没落位") }
        let s = r.session
        check(await wait(8) { r.images[0]?.width == r.basePixelW && r.basePixelW > 0 }, "第 1 页出图", "宽 \(r.images[0]?.width ?? 0)，要 \(r.basePixelW)")
        check(abs(r.topDocY) < 1, "开书停在第一页顶端", "topDocY=\(r.topDocY)")
        shot("3-阅读")

        await scrolling(r)
        await zooming(r)
        await marking(r, ws: ws, doc: doc)
        await handles(r)
        await writing(r, ws: ws, doc: doc)
        await lasso(r, ws: ws, doc: doc)
        try await layers(r, ws: ws, doc: doc)
        if let vc = split.reader {
            await panels(vc)
            await annotation(vc)
            await scratch(vc, ws: ws, doc: doc)
            await reviews(vc, ws: ws, doc: doc)
        }
        await resizing(r)
        shot("6-标注与笔迹")
        NightMode.toggle()
        check(await wait { r.imagesNight && !r.nightFlipping }, "切到夜间模式")
        await pause(0.4)
        shot("7-夜间")
        NightMode.toggle()
        await pause(0.4)

        // 合上再打开：进度、标注、笔迹都在
        s.jump(page: 20, frac: 0.25, kind: .list)
        _ = await wait { s.currentPageIndex == 20 }
        await pause(1)
        let ink = s.strokes.count, hl = s.highlights.count, notes = s.textNotes.count
        split.reader?.close()
        check(ws.documents.first?.readPage == 20, "合上书后书库里的页码跟上", "\(ws.documents.first?.readPage ?? -1)")
        router.showLauncher()
        check(ws.store == nil, "离开工作区后库已关闭")
        await router.open(folder)
        router.current?.open(documentId: doc)
        guard await wait(8, { self.router.current?.reader?.reader?.didSetup == true }), let r2 = router.current?.reader?.reader else { throw Stop(description: "重开后阅读区没落位") }
        check(r2.session.currentPageIndex == 20, "重开回到原来那一页", "在第 \(r2.session.currentPageIndex) 页（0 起）")
        check(abs((r2.session.scrollAnchor?.frac ?? 0) - 0.25) < 0.02, "重开回到页内原处", "\(r2.session.scrollAnchor?.frac ?? -1)")
        r2.session.jump(page: 9, frac: 0, kind: .list)
        check(await wait { r2.session.strokes.count == ink }, "重开后笔迹都在", "\(r2.session.strokes.count) / \(ink)")
        check(r2.session.highlights.count == hl && r2.session.textNotes.count == notes, "重开后高亮与批注都在")
        router.showLauncher()
        await pause(0.3)
    }

    func importSample(into ws: WorkspaceManager) async throws -> String {
        // 临时目录是几份自测共用的：各放各的子目录
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("样书.pdf")
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { c in
            for i in 1...30 {
                c.beginPage()
                ("Page \(i)" as NSString).draw(at: CGPoint(x: 60, y: 50), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
                for l in 0..<30 {
                    ("Line \(l) of page \(i): the quick brown fox jumps over the lazy dog" as NSString)
                        .draw(at: CGPoint(x: 60, y: 110 + CGFloat(l) * 22), withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
                }
            }
        }
        let (d, isNew) = try await ws.importPDF(at: url)
        check(isNew && ws.documents.count == 1 && d.pageCount == 30, "导入 PDF")
        let locs = ws.locations(documentId: d.id)
        check(locs.count == 1 && locs[0].inWorkspace && !locs[0].path.hasPrefix("/"), "PDF 拷进了工作区，库里只记相对路径", "\(locs.map(\.path))")
        try FileManager.default.removeItem(at: url)
        return d.id
    }

    private func scrolling(_ r: ReaderView) async {
        let s = r.session
        s.jump(page: 9, frac: 0, kind: .list)
        check(await wait { s.currentPageIndex == 9 && !r.follower.isActive }, "跳到第 10 页")
        check(await wait { abs(r.topDocY - (r.pageLayout?.docY(page: 9, frac: 0) ?? -1)) < 2 }, "第 10 页贴着导航栏下沿", "差 \(r.topDocY - (r.pageLayout?.docY(page: 9, frac: 0) ?? 0))")
        check(await wait(8) { r.images[9]?.width == r.basePixelW }, "第 10 页出图")
        _ = await wait { !r.follower.isSuppressing && r.frameLink == nil }
        let h = r.pageFrame(9).height
        r.scrollView.contentOffset.y += h * 0.5
        await pause(0.4)
        check(s.scrollAnchor?.page == 9 && abs((s.scrollAnchor?.frac ?? 0) - 0.5) < 0.03, "本机滚动后位置上报正确", "\(s.scrollAnchor.map { "\($0.page) \($0.frac)" } ?? "无")")
        check(r.groups.count <= 8, "只给附近几页建图层", "\(r.groups.count) 页")
        r.scrollView.contentOffset.y -= h * 0.5
        await pause(0.3)
    }

    private func zooming(_ r: ReaderView) async {
        let at = r.topDocY
        r.scrollView.setZoomScale(4, animated: false)
        r.scrollViewDidEndZooming(r.scrollView, with: r.docView, atScale: 4)
        check(await wait(8) { !r.tiles.isEmpty }, "放大到 4 倍后补清晰贴片")
        check(abs(r.docView.frame.width - r.fitBasis * 4) < 1, "放大后内容宽度正确", "\(r.docView.frame.width)")
        shot("4-放大")
        check(await wait { r.session.scrollAnchor?.page == 9 || r.session.scrollAnchor?.page == 10 }, "放大后位置上报正确", "\(r.session.scrollAnchor?.page ?? -1)")
        r.scrollView.setZoomScale(1, animated: false)
        r.scrollViewDidEndZooming(r.scrollView, with: r.docView, atScale: 1)
        await pause(0.4)
        check(r.tiles.isEmpty, "回到适合宽度后撤掉贴片")
        let real = r.pageLayout?.locate(docY: r.topDocY)
        check(r.session.scrollAnchor?.page == real?.page, "缩回来后上报的就是眼下的位置", "报 \(r.session.scrollAnchor?.page ?? -1)，实际 \(real?.page ?? -1)")
        r.scroll(toPage: 9, frac: 0, hfrac: 0)
        check(abs(r.topDocY - at) < 3, "回到原处", "\(r.topDocY) / \(at)")
        await pause(0.3)
    }

    private func marking(_ r: ReaderView, ws: WorkspaceManager, doc: String) async {
        let s = r.session
        // 样书第 10 页的正文行（页面 595×842，第一行在 y≈110）
        r.pickWord(atDoc: r.docPoint(page: 9, nx: 75 / 595, ny: 118 / 842))
        check(r.selection?.text == "Line", "长按选中一个词", r.selection?.text ?? "没选中")
        r.extendSelection(toDoc: r.docPoint(page: 9, nx: 300 / 595, ny: 162 / 842))
        let text = r.selection?.text ?? ""
        check(text.hasPrefix("Line 0") && text.contains("Line 1"), "接着拖：从词头选到落点", text)
        shot("5-选字")
        r.highlightSelection(Highlight.palette[1].color)
        check(s.highlights.count == 1 && r.selection == nil, "铺高亮")
        check(await wait { ((try? ws.store?.notes(documentId: doc, kind: Highlight.noteKind)) ?? []).count == 1 }, "高亮落库")
        s.inkEdit("Note", kind: .note) {
            s.textNotes.append(TextNote(page: 9, anchor: CGRect(x: 0.5, y: 0.5, width: 0, height: 0), quote: "", text: "自测批注", rects: []))
        }
        check(await wait { r.pins.count == 1 }, "批注图钉出现在页面上")
        check(await wait { ((try? ws.store?.notes(documentId: doc, kind: TextNote.noteKind)) ?? []).count == 1 }, "批注落库")
    }

    private func writing(_ r: ReaderView, ws: WorkspaceManager, doc: String) async {
        let s = r.session
        r.tool = .write
        func draw(_ ny: CGFloat) {
            func p(_ i: Int) -> ReaderView.InkSample {
                .init(at: r.docPoint(page: 9, nx: 0.2 + CGFloat(i) * 0.01, ny: ny + sin(CGFloat(i) / 4) * 0.01), pressure: 0.5, isPencil: false)
            }
            _ = r.beginStroke([p(0)])
            for i in 1...50 { r.moveStroke([p(i)]) }
            r.endStroke(cancelled: false)
        }
        draw(0.6); draw(0.65); draw(0.7)
        check(s.strokes.count == 3 && s.liveStroke == nil && s.strokes.allSatisfy { $0.page == 9 && $0.points.count == 51 }, "写了三笔", "\(s.strokes.map(\.points.count))")
        check(await wait { r.groups[9]?.ink.strokes.count == 3 && r.groups[9]?.ink.contents != nil }, "笔迹画在页面上")
        func rows() -> Int { ((try? ws.store?.inkRows(documentId: doc, kind: InkStroke.noteKind)) ?? []).count }
        check(await wait { rows() == 3 }, "笔迹落库", "\(rows()) 行")
        _ = r.beginStroke([.init(at: r.docPoint(page: 9, nx: 0.3, ny: 0.8), pressure: 0.5, isPencil: false)])
        r.endStroke(cancelled: true)
        check(s.strokes.count == 3, "作废的一笔不留下")
        r.tool = .erase
        _ = r.beginStroke([.init(at: r.docPoint(page: 9, nx: 0.45, ny: 0.65), pressure: 0.5, isPencil: false)])
        r.endStroke(cancelled: false)
        check(s.strokes.count == 4, "从中间擦断一笔，变成两段", "\(s.strokes.count) 条")
        s.applyInkUndo(redo: false)
        let mode = InkPrefs.eraserMode
        InkPrefs.eraserMode = .stroke
        _ = r.beginStroke([.init(at: r.docPoint(page: 9, nx: 0.45, ny: 0.65), pressure: 0.5, isPencil: false)])
        r.endStroke(cancelled: false)
        InkPrefs.eraserMode = mode
        check(s.strokes.count == 2, "橡皮设成整笔：碰到就整笔删掉", "\(s.strokes.count) 条")
        s.applyInkUndo(redo: false)
        check(s.strokes.count == 3, "撤销擦除")
        s.applyInkUndo(redo: false)
        check(s.strokes.count == 2, "撤销一笔")
        s.applyInkUndo(redo: true)
        check(s.strokes.count == 3, "重做一笔")
        check(await wait { rows() == 3 }, "撤销重做后库与内存一致", "\(rows()) 行")
        r.tool = .read
    }

    /// 宽度变了（旋转 / 分屏）：页面跟着新宽度走，位置不跑。
    private func resizing(_ r: ReaderView) async {
        // 先跳到别处、不碰屏幕：重排要留在跳到的地方，不是上次自己滑到的地方
        let to = r.session.currentPageIndex == 5 ? 12 : 5
        r.session.jump(page: to, frac: 0.3, kind: .toc)
        _ = await wait { r.session.currentPageIndex == to && !r.follower.isActive }
        let full = r.frame, before = r.session.scrollAnchor
        r.frame = CGRect(x: 0, y: 0, width: full.width * 0.6, height: full.height)
        r.layoutIfNeeded()
        await pause(0.4)
        check(abs(r.fitBasis - r.fitAvail) < 1, "变窄后页宽跟着变")
        let a = r.pageLayout?.locate(docY: r.topDocY)
        check(a?.page == before?.page && abs((a?.frac ?? 0) - (before?.frac ?? 0)) < 0.02, "变窄后还在原处", "\(before?.page ?? -1) \(before?.frac ?? -1) → \(a?.page ?? -1) \(a?.frac ?? -1)")
        r.frame = full
        r.layoutIfNeeded()
        await pause(0.4)
    }
}
#endif
