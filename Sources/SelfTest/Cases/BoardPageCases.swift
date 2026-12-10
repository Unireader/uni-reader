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
}
#endif
