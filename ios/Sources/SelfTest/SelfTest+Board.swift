#if DEBUG
import UIKit
import UniCore
import UniStore

/// 画板笔记：分页（归页、上拉加页、插页）、放图、合上重开、改名、删除；无限画布。
extension SelfTest {
    func boards(_ split: WorkspaceSplitController) async throws {
        let ws = split.workspace
        let b = try ws.createBoard(title: "自测画板", spec: .init(paged: (CGSize(width: 595, height: 842), .lined, 2)))
        check(ws.boards.contains { $0.id == b.id }, "新建分页画板，进了列表")
        split.open(board: b.id)
        guard await wait(5, { split.board?.canvas.didPlace == true && split.board?.session.boardPages.count == 2 }), let vc = split.board else {
            throw Stop(description: "画板没打开")
        }
        let c = vc.canvas, s = vc.session, bid = b.id.uuidString
        check(ws.readers.tabs.count == 1, "登记为开着的会话（同步拉来的改动送得进来）")
        check(c.paged && c.currentPage == 0 && c.vp.toCanvas(.zero).y < 0, "停在第 1 页页顶", "第 \(c.currentPage) 页")
        c.tool = .write
        func draw(page i: Int) {   // 在第 i 页中间写一笔
            c.vp = c.pageTop(i)
            c.setNeedsLayout(); c.layoutIfNeeded()
            let r = s.boardLayout.rect(i)
            func at(_ k: Int) -> CGPoint {
                let q = CGPoint(x: r.midX - 60 + CGFloat(k) * 6, y: r.minY + 120 + sin(CGFloat(k) / 3) * 8)
                return CGPoint(x: (q.x - c.vp.origin.x) * c.vp.zoom, y: (q.y - c.vp.origin.y) * c.vp.zoom)
            }
            _ = c.beginStroke([(at(0), 0.5, false)])
            for k in 1...20 { c.moveStroke([(at(k), 0.5, false)]) }
            c.endStroke(cancelled: false)
        }
        draw(page: 0); draw(page: 1)
        check(s.scratchStrokes.map { s.boardPageIndex(of: $0) } == [0, 1], "两笔各归各的页", "\(s.scratchStrokes.map { s.boardPageIndex(of: $0) })")
        func items() -> [LibBoardItem] { (try? ws.store?.boardItems(boardId: bid)) ?? [] }
        check(await wait { items().count == 2 }, "画板笔迹落库", "\(items().count) 条")

        // 放一张图
        let png = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80)).pngData { x in UIColor.systemOrange.setFill(); x.fill(CGRect(x: 0, y: 0, width: 120, height: 80)) }
        c.insertImages([(png, "自测.png")], at: CGPoint(x: 0, y: s.boardLayout.rect(1).minY + 260))
        check(s.boardImages.count == 1 && c.lassoSel?.ids == [s.boardImages[0].id], "放一张图，放完即选中")
        check(await wait { c.imagesLayer.hasImage(s.boardImages[0].image) && items().count == 3 }, "图显示出来并落库", "\(items().count) 条")
        await pause(0.4)
        shot("11a-画板")
        besideLibrary(c, "画板")
        c.tool = .read

        // 到底接着往上拉：加一页，一次手势只加一页
        c.vp = c.pageTop(1)
        for _ in 0..<60 { c.dragBy(CGPoint(x: 0, y: -40)) }
        c.dragEnded()
        check(s.boardPages.count == 3, "拉到底接着拉：加一页，一次只加一页", "\(s.boardPages.count) 页")
        // 在第 2 页前面插一页：后面那笔和图跟着下移，页内位置不变
        let y = s.scratchStrokes[1].points[0].dy
        s.insertBoardPage(at: 1)
        check(s.boardPageIndex(of: s.scratchStrokes[1]) == 2 && abs(s.scratchStrokes[1].points[0].dy - y - s.boardLayout.stride) < 0.01
              && s.boardPageIndex(of: s.boardImages[0]) == 2, "前面插一页：后面的内容跟着自己的页走")
        check(await wait { ws.boardPages(id: b.id).count == 4 }, "页落库", "\(ws.boardPages(id: b.id).count) 页")

        // 合上再开：内容、位置都在
        c.vp = c.pageTop(2)
        c.setNeedsLayout(); c.layoutIfNeeded()
        let doc = ws.documents.first!.id
        split.open(documentId: doc)   // 换成别的书：画板先结清再收
        check(vc.docTab.closed && ws.readers.tabs.count == 1, "换成书：画板收掉了")
        split.open(board: b.id)
        check(await wait { split.board?.session.scratchStrokes.count == 2 && split.board?.session.boardImages.count == 1 }, "重开：笔迹和图都在",
              "\(split.board?.session.scratchStrokes.count ?? -1) 笔")
        check(await wait { split.board?.canvas.currentPage == 2 }, "重开：停在离开时那一页", "第 \(split.board?.canvas.currentPage ?? -1) 页（0 起）")

        // 改名、删除
        split.board?.change { $0.title = "改过的名字" }
        check(await wait { ws.boards.first { $0.id == b.id }?.title == "改过的名字" }, "改名进了列表")
        let trash = ws.folder.map { Trash.scan(in: $0).count } ?? -1
        try ws.trashBoard(id: b.id)
        check(await wait { split.board == nil && ws.readers.tabs.isEmpty }, "删掉开着的画板：界面退回")
        await pause(0.4)
        check(ws.board(id: b.id) == nil && items().isEmpty, "删掉的没有又被写回库里")
        check((ws.folder.map { Trash.scan(in: $0).count } ?? -1) == trash + 1, "进了回收站")

        // 无限画布：内容在远处，第一次打开就摆到看得见的地方
        let inf = try ws.createBoard(title: "无限")
        try ws.saveBoardStrokes(boardId: inf.id, upserts: [(InkStroke(page: 0, color: .defaultInk, width: 8, points: (0..<30).map { InkPoint(3000 + Double($0) * 10, 4000, 0.5) }, padId: inf.id), nil)], deletes: [])
        split.open(board: inf.id)
        check(await wait { split.board.map { $0.canvas.vp.visibleRect(viewport: $0.canvas.bounds.size).contains(CGPoint(x: 3100, y: 4000)) } ?? false }, "无限画布：第一次打开就看得见内容")
        await pause(0.3)
        try ws.trashBoard(id: inf.id)
        _ = await wait { split.board == nil }
    }
}
#endif
