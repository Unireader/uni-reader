import Foundation
import UniCore
import UniSync

/// 画板笔记标签（`BOARD-NOTE-PLAN.md §3.1~3.2`）：装载 / 离开 / 增量对账落库。
///
/// 会话里的样子：`session.pdf == nil`、`session.board = 这篇`、`scratchPads = [board.asPad]`、
/// `openPadID = board.id`。草稿纸那条链路（`AppModel+Scratch`、`scratchUndo`、`ScratchPadNSView`、
/// 平板 `scratchpads`/`scratchStrokes`）原样工作；`persistScratchPads/Strokes` 看到 `isBoard` 就转到这里。
extension DocTabModel {

    /// 在本标签里打开一篇画板（侧栏点选 / 新建 / 平板 `boardOpen`）。已经开着它 → 空操作。
    func openBoard(_ id: UUID) {
        guard session.board?.id != id || staged else { return }
        if docID != nil || noteRef != nil || boardID != nil || exerciseScope != nil || showsSchedule || webDocID != nil || imageRef != nil { select(nil) }   // 先把上一篇（PDF / md / 画板 / 习题 / 日程）结清
        guard let b = workspace.board(id: id) else { return }
        staged = false
        loadBoard(b)
        workspace.boardWasOpened(id: id)
    }

    /// 冷启动恢复画板标签：只记身份，切过去时再装（同 `stage(_:)` 的懒装载）。
    func stageBoard(_ id: UUID) {
        guard docID == nil, noteRef == nil, boardID != id else { return }
        boardID = id
        staged = true
        session.title = workspace.boards.first { $0.id == id }?.displayName ?? ""
    }

    /// `realize()` 转过来：真正装载一个被 stage 过的画板。
    func realizeBoard(_ id: UUID) {
        staged = false
        guard let b = workspace.board(id: id) else { boardID = nil; session.title = ""; return }
        loadBoard(b)
    }

    /// 装一篇画板。🔴 **笔迹 / 图在后台读库、解码**（2026-11-28，用户：「页数多的 board 还是慢…窗口显示出来后再加载都可以」）：
    /// 这里当场只装画板本身和页（轻），草稿纸马上带着空白的页出来；笔迹和图读完回主线程一次放进去。
    /// 对账快照先置空、读完与内容一起换上——落库对账不会把「还没读到的」当成删掉；读的过程中新画的笔照样留着（合并进去）。
    private func loadBoard(_ b: BoardNote) {
        let pages = workspace.boardPages(id: b.id)
        let token = UUID()
        boardLoadToken = token
        session.store = workspace.store
        session.installBoard(b, pages: pages)   // 笔迹 / 图先空着，后台读完由 applyLoadedBoard 放进来
        boardID = b.id
        if isActive { app.setActive(session) }
        app.sessionChanged(session)
        app.sessionDocumentChanged(session)   // 标题 / 平板 `boards.kind` 都变了
        guard let store = workspace.store else { return }
        let id = b.id
        Task.detached(priority: .userInitiated) { [weak self] in
            let items = (try? store.boardItems(boardId: id.uuidString)) ?? []
            let (strokes, images) = WorkspaceManager.decodeBoardContents(items: items, pages: pages, boardId: id)
            await MainActor.run { [weak self] in
                self?.applyLoadedBoard(id: id, token: token, strokes: strokes, images: images)
            }
        }
    }

    /// 后台读完的笔迹 / 图放进来（口令对不上 = 期间换了别的内容或重装了，丢弃）。
    private func applyLoadedBoard(id: UUID, token: UUID, strokes: [InkStroke], images: [BoardImage]) {
        guard !closed, boardLoadToken == token, session.board?.id == id else { return }
        let strokeIDs = Set(strokes.map(\.id)), imageIDs = Set(images.map(\.id))
        // 读的过程中新画的 / 新贴的（库里还没有，或刚落的库后台没读到）：接在后面，别丢
        let newStrokes = session.scratchStrokes.filter { !strokeIDs.contains($0.id) }
        let newImages = session.boardImages.filter { !imageIDs.contains($0.id) }
        for s in strokes { session.persistedScratchStrokes[s.id] = s }   // 快照先于数组（同上）
        for im in images { session.persistedBoardImages[im.id] = im }
        session.scratchStrokes = strokes + newStrokes
        session.boardImages = images + newImages
        app.sessionChanged(session)
    }

    /// 开着服务器工作区时别的设备改了这篇画板（行已经写进库）：整篇重读（`SERVER-MODE-PLAN.md §13.13`）。
    /// 先把本机还没落库的结清（对账是按差量写的，不会把刚拉下来的行冲掉），再从库里装一遍。
    /// 正在写的那一笔不打断——这一次先不动，下一次别的设备再有改动时一起跟上。撤销栈随重读清空。
    func applyRemoteBoard(_ rows: [SyncWire.PulledRow]) {
        guard session.isBoard, !staged, let id = session.board?.id else { return }
        let key = id.uuidString
        func same(_ s: String?) -> Bool { s?.caseInsensitiveCompare(key) == .orderedSame }
        let hit = rows.contains { r in
            switch r.table {
            case "board_note": return same(r.rowId)
            case "board_item", "board_page":
                if r.deleted {
                    guard let u = UUID(uuidString: r.rowId) else { return false }
                    return session.persistedScratchStrokes[u] != nil || session.persistedBoardImages[u] != nil
                        || session.boardPages.contains { $0.id == u }
                }
                return same(r.row.map(SyncWire.sqliteRow)?["board_id"] as? String)
            default: return false
            }
        }
        guard hit, session.scratchLive == nil else { return }
        session.flushBoard(workspace)
        guard let b = workspace.board(id: id) else { return }   // 别处把这篇删了：留着眼前这份，不替用户关
        loadBoard(b)
    }

    /// 离开画板（换成 PDF / md / 空标签，或关标签前）：先同步结清落库，再清状态。不是画板 → 空操作。
    func leaveBoard() {
        guard boardID != nil else { return }
        if session.isBoard { session.flushBoard(workspace) }
        boardID = nil
        staged = false
        session.clearBoard()
    }

    /// 这篇画板被删了（侧栏删除 / 镜像合并掉了）→ 标签退回空态。
    func closeBoardIfGone() {
        guard let bid = boardID, workspace.board(id: bid) == nil else { return }
        // 已经不在库里了：别再落库（对账会把它当新增写回去），直接清状态。
        boardID = nil
        staged = false
        session.clearBoard()
        session.title = ""
        app.sessionDocumentChanged(session)
    }

}

/// 画板会话的装配 / 清理 / 增量对账落库（画板标签 `DocTabModel` 与题目草稿纸 `ExerciseScratchHost` 共用，清理方案 64.3）。
/// 会话里只有一张永远开着的纸，四样东西各对各的快照（`persisted*`）。
/// 🔴 装配、清理一律**先换快照、再给数组赋值**：数组一赋值就触发订阅 → 对账，快照若还是上一篇的，
/// 会把刚读出来的东西当成「新增」再写一遍，或把上一篇的东西当成「已删」删库。原来两处各写一遍、靠注释维持。
@MainActor
extension DocSession {

    /// 装一篇画板。[pages] / [strokes] / [images] 是库里已有的（记进快照）；[unsavedStrokes] 是还没落库的
    /// （题目草稿纸从以前的手写换算来的），不记快照，接下来的对账会把它们写进库。撤销栈清空。
    func installBoard(_ b: BoardNote, pages: [BoardPage] = [], strokes: [InkStroke] = [],
                      images: [BoardImage] = [], unsavedStrokes: [InkStroke] = []) {
        persistedBoard = b
        persistedBoardPages.load(pages)
        persistedScratchPads.load([b.asPad])
        persistedScratchStrokes.load(strokes)
        persistedBoardImages.load(images)
        scratchUndo.reset()
        inkUndo.reset()
        boardScrollAnchor = nil   // 上一篇的同步位置别补发给平板（这一篇的等画板视图摆好再报）
        scratchLive = nil
        board = b
        title = b.displayName
        boardPages = pages
        scratchPads = [b.asPad]
        scratchStrokes = strokes + unsavedStrokes
        boardImages = images
        openPadID = b.id
    }

    /// 清掉画板（离开画板 / 画板被删了）。不落库——要落库的先 `flushBoard`。
    func clearBoard() {
        persistedBoard = nil
        board = nil
        boardScrollAnchor = nil
        persistedBoardPages.clear()
        boardPages = []
        persistedBoardImages.clear()
        boardImages = []
        clearScratch()
        scratchUndo.reset()
    }

    /// 清空草稿纸 / 纸上笔迹与两份快照（换文档、无文档、离开画板时）。
    func clearScratch() {
        openPadID = nil
        scratchLive = nil
        persistedScratchPads.clear()
        persistedScratchStrokes.clear()
        scratchPads = []
        scratchStrokes = []
    }

    /// 画板四样东西同步对账落库（离开画板、收远端重读前）。
    func flushBoard(_ ws: WorkspaceManager) {
        persistBoardRow(ws)
        persistBoardPages(ws)
        persistBoardStrokes(ws)
        persistBoardImages(ws)
    }

    /// 画板那一行：草稿纸那边改了名字 / 纸样 → 写回 `board_note`。返回 true = 写了。
    @discardableResult
    func persistBoardRow(_ ws: WorkspaceManager) -> Bool {
        guard var b = board, let pad = scratchPads.first(where: { $0.id == b.id }) else { return false }
        b.absorb(pad)
        guard b != persistedBoard else { return false }
        board = b
        title = b.displayName
        do {
            try ws.saveBoard(b)
            persistedBoard = b
        } catch {
            logPersistFailure("画板", count: 1, error)   // 快照不动：下次改动时再写
        }
        return true
    }

    /// 画板笔迹 ↔ `board_item` kind=1（同 `persistScratchStrokes` 的套路，一次对账一个事务）。
    func persistBoardStrokes(_ ws: WorkspaceManager) {
        guard let bid = board?.id else { return }
        let diff = persistedScratchStrokes.diff(scratchStrokes)
        guard !diff.isEmpty else { return }
        // 分页画板：按第一个点归页、存页内坐标（`BOARD-NOTE-PLAN.md §9.1`）
        let upserts = diff.changed.map { ($0, boardPageRef(index: boardPageIndex(of: $0))) }
        commitBatch(&persistedScratchStrokes, diff, what: "画板笔迹") {
            try ws.saveBoardStrokes(boardId: bid, upserts: upserts, deletes: diff.goneIDs)
        }
    }

    /// 分页画板的页 ↔ `board_page`（v17）。删掉的页：它上面的条目在页操作里已经从数组摘掉，由另外两个对账删行。
    func persistBoardPages(_ ws: WorkspaceManager) {
        guard let bid = board?.id else { return }
        let current = boardPages
        logPersistFailure("画板页", persistedBoardPages.write(current,
            upsert: { try ws.saveBoardPage(boardId: bid, $0) },
            delete: { gone, _ in try ws.deleteBoardPage(id: gone) }))
    }

    /// 画板图片 ↔ `board_item` kind=2；删的那张要对账图片引用（最后一处引用没了 → 进待删除）。
    func persistBoardImages(_ ws: WorkspaceManager) {
        guard let bid = board?.id else { return }
        let current = boardImages
        let pageOf = Dictionary(current.map { ($0.id, boardPageRef(index: boardPageIndex(of: $0))) }, uniquingKeysWith: { a, _ in a })
        logPersistFailure("画板图片", persistedBoardImages.write(current,
            upsert: { im in try ws.saveBoardImage(boardId: bid, im, page: pageOf[im.id] ?? nil) },
            delete: { gone, old in try ws.deleteBoardImage(id: gone, image: old.image) }))
    }
}
