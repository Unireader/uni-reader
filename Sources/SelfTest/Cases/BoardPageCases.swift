#if DEBUG
import AppKit
import UniCore
import UniStore

/// 分页画板的页操作（`BOARD-NOTE-PLAN.md §9-c`，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 插页 / 删页 / 改背景 / 改页面大小，笔迹跟着各自那页走（页内位置不变）、删掉的那页内容一起删、撤销栈清空；
/// 对账快照同样平移，落库时没动的行一行不重写；重开后每条笔迹还在原来那页的原来位置。
@MainActor
enum BoardPageCases {
    static func boardPages(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let board = try x.ws.createBoard(title: "自测-分页操作",
                                         spec: .init(paged: (size: CGSize(width: 400, height: 500), template: .blank, count: 3)))
        guard let c = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        let tab = c.tabs.tab
        tab.openBoard(board.id)
        let s = tab.session
        _ = await x.wait(3) { s.isPagedBoard && s.boardPages.count == 3 }
        guard s.isPagedBoard else { throw SelfTestFailure("画板没以分页装上") }

        // 每页一条笔迹，页内位置都是 (50, 60) 起
        func stroke(page i: Int) -> InkStroke {
            let o = s.boardLayout.origin(i)
            return InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                             points: (0..<10).map { InkPoint(o.x + 50 + Double($0) * 5, o.y + 60 + Double($0) * 3, 0.5) }, padId: board.id)
        }
        let ids = (0..<3).map { _ in UUID() }
        s.scratchStrokes = (0..<3).map { i in var st = stroke(page: i); st.id = ids[i]; return st }
        tab.flushPersist()
        _ = await x.wait(3) { s.persistedScratchStrokes.isClean(s.scratchStrokes) }
        func local(_ id: UUID) -> (page: Int, x: Double, y: Double)? {
            guard let st = s.scratchStrokes.first(where: { $0.id == id }), let p = st.points.first else { return nil }
            let i = s.boardPageIndex(of: st), o = s.boardLayout.origin(i)
            return (i, p.dx - o.x, p.dy - o.y)
        }
        func atHome(_ id: UUID, page: Int) -> Bool {
            guard let l = local(id) else { return false }
            return l.page == page && abs(l.x - 50) < 0.01 && abs(l.y - 60) < 0.01
        }
        s.scratchUndo.recordAdded(label: "自测", kind: .draw, strokes: [s.scratchStrokes[0]])

        // 在第 2 页前插一页：第 1 页的不动，后面的整体下移一页
        s.insertBoardPage(at: 1)
        x.check(s.boardPages.count == 4 && atHome(ids[0], page: 0) && atHome(ids[1], page: 2) && atHome(ids[2], page: 3),
                "插页：页数 4，第 1 页的笔迹不动，后面两条各下移一页、页内位置不变")
        x.check(s.scratchUndo.undoLabel == nil, "插页后撤销栈清空（栈里记的是旧位置）")
        x.check(s.persistedScratchStrokes.isClean(s.scratchStrokes), "对账快照一起平移：落库时这几条「没变」、不重写")

        // 删掉第 1 页：那页上的笔迹一起删，后面的上移补位
        s.deleteBoardPages([0])
        x.check(s.boardPages.count == 3 && s.scratchStrokes.count == 2 && atHome(ids[1], page: 1) && atHome(ids[2], page: 2),
                "删页：页数 3，那页上的笔迹一起删，后面的上移一页、页内位置不变")
        s.deleteBoardPages([0, 1, 2])
        x.check(s.boardPages.count == 3, "全选删页：至少留一页，不删")

        // 改背景：只动页
        s.setBoardTemplate(.grid, pages: [0, 2])
        x.check(s.boardPages.map(\.template) == [.grid, .blank, .grid] && atHome(ids[1], page: 1), "改背景：第 1、3 页成方格，内容不动")

        // 改页面大小：内容跟着各自那页的左上角走
        s.setBoardPageSize(width: 600, height: 800)
        x.check(abs(s.boardLayout.width - 600) < 0.01 && atHome(ids[1], page: 1) && atHome(ids[2], page: 2),
                "改页面大小：每条笔迹还在原来那页、页内位置不变")

        // 落库后重开：每条还在原来那页的原来位置
        tab.flushPersist()
        _ = await x.wait(3) { s.persistedScratchStrokes.isClean(s.scratchStrokes) }
        tab.select(x.docId)
        await x.sleep(0.3)
        tab.openBoard(board.id)
        _ = await x.wait(3) { s.isPagedBoard && s.scratchStrokes.count == 2 }
        x.check(s.boardPages.count == 3 && s.boardPages.map(\.template) == [.grid, .blank, .grid] && abs(s.boardLayout.height - 800) < 0.01,
                "重开：页数、背景、页面大小都是改过的")
        x.check(atHome(ids[1], page: 1) && atHome(ids[2], page: 2) && local(ids[0]) == nil, "重开：笔迹在原来那页的原来位置，删掉的那条没回来")
    }

    /// 分页画板打开与上拉加页（`BOARD-NOTE-PLAN.md §9` a、b，原写「待用户实测」）：没存过视口的分页画板打开 → 按页宽适配、停在第 1 页顶、
    /// 工具条写「1 / N」；滚到底后继续上拉超过一段 → 末尾加一页、背景沿用最后一页，一次手势只加一页。
    /// 上拉直接喂画板视图的上拉计数（`notePull`，滚轮 / 拖动都走它；合成滚轮不可靠）。
    static func boardOpenAndPull(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let board = try x.ws.createBoard(title: "自测-分页打开",
                                         spec: .init(paged: (size: CGSize(width: 500, height: 700), template: .grid, count: 3)))
        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        c.tabs.tab.openBoard(board.id)
        let s = c.tabs.tab.session
        var view: ScratchPadNSView?
        _ = await x.wait(4) { view = s.boardView as? ScratchPadNSView; return view.map { $0.bounds.width > 1 && s.boardScrollAnchor != nil } ?? false }
        guard let v = view else { throw SelfTestFailure("画板视图没出来") }
        await x.sleep(0.3)
        let want = v.pageTop(0)
        let fit = min(max((v.bounds.width - 48) / 500, ScratchViewport.zoomMin), 2)
        x.check(abs(v.vp.zoom - fit) < 0.01 && abs(v.vp.origin.y - want.origin.y) < 1,
                "打开：按页宽适配（缩放 \(String(format: "%.3f", v.vp.zoom))，应为 \(String(format: "%.3f", fit))）、停在第 1 页顶")
        x.check(v.bar.selfTestPageLabel == String(format: L("Page %d of %d"), 1, 3),
                "工具条写第 1 / 3 页（\(v.bar.selfTestPageLabel ?? "无")）")

        v.notePull(60, ended: false)
        x.check(s.boardPages.count == 3, "上拉一小段：不加页")
        v.notePull(60, ended: false)
        x.check(s.boardPages.count == 4 && s.boardPages.last?.template == .grid, "上拉超过一段：末尾加一页、背景沿用最后一页（方格）")
        v.notePull(200, ended: false)
        x.check(s.boardPages.count == 4, "同一次手势里接着拉：不再加")
        v.notePull(0, ended: true)
        v.notePull(120, ended: false)
        x.check(s.boardPages.count == 5, "松手后再拉一次：又加一页")
    }

    /// BINARY-INK §7「真机打开时间」Mac 那半（原写「待用户实测」）：1640 条、约 16.8 万点的画板——
    /// 解码这一段（读库之后、上屏之前，多核并行）有上限；整块打开（选中标签 → 笔迹全部到位）也有上限。Debug 包比发布包慢几倍，线按 Debug 定。
    static func bigBoardOpen(_ x: SelfTestContext) async throws {
        let ws = x.ws
        let board = try ws.createBoard(title: "自测大画板\(UUID().uuidString.prefix(4))")
        defer { try? ws.trashBoard(id: board.id) }
        let n = 1640, perStroke = 103
        let strokes = (0..<n).map { i -> InkStroke in
            let y0 = Double(i / 40) * 30, x0 = Double(i % 40) * 25
            return InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                             points: (0..<perStroke).map { k in InkPoint(x0 + Double(k) * 0.2, y0 + sin(Double(k) / 8) * 6, 0.5) }, padId: board.id)
        }
        let failed = try ws.saveBoardStrokes(boardId: board.id, upserts: strokes.map { ($0, nil) }, deletes: [])
        x.check(failed.isEmpty, "\(n) 条、\(n * perStroke) 点写进画板")
        let tr = CFAbsoluteTimeGetCurrent()
        guard let items = try ws.store?.boardItems(boardId: board.id.uuidString) else { throw SelfTestFailure("读不出画板条目") }
        x.metric("读库 \(items.count) 条：\(Int((CFAbsoluteTimeGetCurrent() - tr) * 1000)) ms")
        let t0 = CFAbsoluteTimeGetCurrent()
        let decoded = WorkspaceManager.decodeBoardContents(items: items, pages: [], boardId: board.id)
        let decodeMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        x.metric("解码 \(decoded.strokes.count) 条 / \(decoded.strokes.reduce(0) { $0 + $1.points.count }) 点：\(Int(decodeMs)) ms")
        x.check(decoded.strokes.count == n && decodeMs < 400, "解码 \(n) 条：\(Int(decodeMs)) ms（Debug 线 400 ms）")

        let initial = Set(ws.readers.all.map(ObjectIdentifier.init))
        let meter = MainBusyMeter()
        meter.start()
        let t1 = CFAbsoluteTimeGetCurrent()
        let (c, tab) = try AppDelegate.shared!.show(.board(board.id), in: ws, window: x.c, activate: false)
        defer {
            for cc in ws.readers.all where !initial.contains(ObjectIdentifier(cc)) { x.dismiss(cc) }
            if x.c.tabs.tab.docID != x.docId { x.c.tabs.tab.select(x.docId) }
            x.c.tabs.focusWindow()
        }
        _ = await x.wait(8) { tab.session.scratchStrokes.count == n }
        let openMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        meter.stop()
        x.metric("打开画板到 \(n) 条笔迹全部到位：\(Int(openMs)) ms；这期间主线程共忙 \(Int(meter.busy * 1000)) ms、最长一拍 \(Int(meter.longest * 1000)) ms、\(meter.turns) 拍")
        x.check(tab.session.scratchStrokes.count == n, "打开后笔迹全部到位（\(tab.session.scratchStrokes.count) / \(n)）")
        x.check(openMs < 1500, "整块打开 \(Int(openMs)) ms（Debug 线 1500 ms；小地图骨架原来整条路径一次描时 5.7 秒）")
        _ = c
    }
}
#endif
