import Foundation
import UniCore
import UniStore

/// 画板笔记的执行层（`BOARD-NOTE-PLAN.md §3`）：`board_note` / `board_item` 两张表的读写 + 侧栏列表。
/// 运行时的增量对账在 `DocTabModel+Board`，这里只做「一行一行地存 / 删」。
extension WorkspaceManager {

    /// 重读画板列表（侧栏与平板 `boards` 广播用）。增删改名、改纸样之后调；落笔不调。
    func refreshBoards() {
        // 库里按新建时间排（新的在前，打开不挪位置）；拖过的按手动顺序，新建的（没拖过）在最前（`SIDEBAR-DRAG-PLAN.md`）
        let list = SidebarOrder.apply(((try? store?.boards()) ?? []).compactMap(Self.boardNote), order: boardOrder,
                                      id: { $0.id.uuidString })
        if list != boards { boards = list }
    }

    func board(id: UUID) -> BoardNote? {
        ((try? store?.board(id: id.uuidString)) ?? nil).flatMap(Self.boardNote)
    }

    /// 库里一行 → 画板；id 坏了的跳过并记日志（清理方案 P0-18）。
    private static func boardNote(_ row: LibBoard) -> BoardNote? {
        guard let b = BoardNote(row: row) else { DiagLog.ws("[DATA] ⚠️ 画板行的 id 不是 UUID，跳过：\(row.id)"); return nil }
        return b
    }

    /// 新建画板时的选项（`BOARD-NOTE-PLAN.md §9.4`）。`paged == nil` = 无限画布。
    struct BoardSpec {
        var paged: (size: CGSize, template: BoardTemplate, count: Int)?
        static let infinite = BoardSpec(paged: nil)
    }

    /// 新建一篇画板：无限画布（点阵白纸），或分页（N 页同尺寸同背景）。
    @discardableResult
    func createBoard(title: String = "", spec: BoardSpec = .infinite) throws -> BoardNote {
        let store = try openStore()
        let now = Date.now
        var b = BoardNote(title: title, createdAt: now, updatedAt: now, lastOpenedAt: now)
        if spec.paged != nil { b.pattern = .plain }   // 分页画板的底纹由每页的模板管，纸本身不画点阵
        try store.upsertBoard(b.row)
        if let p = spec.paged {
            for i in 0..<max(1, min(p.count, 500)) {
                let page = BoardPage(sortKey: Double(i + 1), width: Double(p.size.width), height: Double(p.size.height),
                                     template: p.template, createdAt: now, updatedAt: now)
                try store.upsertBoardPage(page.toRow(boardId: b.id.uuidString))
            }
        }
        refreshBoards()
        return b
    }

    /// 一篇画板的页（按顺序；空 = 无限画布）。
    func boardPages(id: UUID) -> [BoardPage] {
        ((try? store?.boardPages(boardId: id.uuidString)) ?? []).compactMap(BoardPage.init(row:))
    }
    func saveBoardPage(boardId: UUID, _ p: BoardPage) throws {
        try openStore().upsertBoardPage(p.toRow(boardId: boardId.uuidString))
    }
    func deleteBoardPage(id: UUID) throws {
        try openStore().deleteBoardPage(id: id.uuidString)
    }

    /// 存画板那一行（改名 / 改纸样）。
    func saveBoard(_ b: BoardNote) throws {
        try openStore().upsertBoard(b.row)
        refreshBoards()
    }

    func renameBoard(id: UUID, title: String) {
        guard var b = board(id: id) else { return }
        b.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        b.updatedAt = .now
        try? saveBoard(b)   // 失败提示随清理方案 P0-7
    }

    /// 记「最近打开」（只给 ⌘P 的「最近打开在前」用，侧栏 / 平板的画板列表不按它排；不改 `updated_at`）。
    func boardWasOpened(id: UUID) {
        try? store?.touchBoardOpened(id: id.uuidString)
        refreshBoards()
    }

    /// 存视口（离开时的原点 + 缩放，「记住上次滚动位置」；不改 `updated_at`，不需要 `refreshBoards()`——
    /// 视口不影响侧栏列表）。`ScratchPadNSView` 关闭/切走时调，节流后调。
    func saveBoardViewport(id: UUID, origin: CGPoint, zoom: CGFloat) {
        try? store?.saveBoardViewport(id: id.uuidString, x: Double(origin.x), y: Double(origin.y), zoom: Double(zoom))
    }

    /// 读一篇画板上的全部东西。笔迹的 `padId` 填画板 id（会话里它就是那张永远开着的草稿纸）。
    /// 分页画板：页内坐标 → 画布坐标按 `pages` 的布局换算（`BOARD-NOTE-PLAN.md §9.2`）。
    func boardContents(id: UUID, pages: [BoardPage] = []) -> (strokes: [InkStroke], images: [BoardImage]) {
        let items = (try? store?.boardItems(boardId: id.uuidString)) ?? []
        return Self.decodeBoardContents(items: items, pages: pages, boardId: id)
    }

    /// 画板条目 → 笔迹 + 图（纯计算，后台线程可调：打开画板时在后台解，`DocTabModel.loadBoard`）。
    nonisolated static func decodeBoardContents(items: [LibBoardItem], pages: [BoardPage], boardId id: UUID)
        -> (strokes: [InkStroke], images: [BoardImage]) {
        let layout = BoardLayout(pages: pages)
        var origins: [String: CGPoint] = [:]
        for (i, p) in pages.enumerated() { origins[p.id.uuidString] = layout.origin(i) }
        let origin: (String) -> CGPoint? = { origins[$0] }
        // 笔迹多核并行解（同 PDF 的 `InkStroke.decodeAll`）：每条都要解一段 JSON + 点集、分页的还要按页原点平移，
        // 原来逐条顺序解，页数越多越慢（2026-11-28，用户：「草稿纸页数越多打开越慢」）
        let strokes = InkStroke.decodeBoardItems(items.filter { $0.kind == InkStroke.boardItemKind }, padId: id, origin: origin)
        let images = items.filter { $0.kind != InkStroke.boardItemKind }.compactMap { BoardImage(item: $0, origin: origin) }
        return (strokes, images)
    }

    /// 一批画板笔迹一个事务写（收一笔 / 框选移动 / 擦除 / 粘贴都走这里）。`page` 非 nil = 分页画板：存页内坐标。
    /// 返回没写成的笔画 id → 原因；整批没写成就抛出（同 `saveInkBatch`）。
    func saveBoardStrokes(boardId: UUID, upserts: [(stroke: InkStroke, page: (id: UUID, origin: CGPoint)?)],
                          deletes: [UUID]) throws -> [UUID: Error] {
        let store = try openStore()
        Probe.hit("board.strokeBatch")                        // 画板笔迹落库一次（一个事务）
        Probe.hit("board.strokeRows", upserts.count + deletes.count)
        let now = Date.now
        let failed = try store.writeBoardItemsBatch(
            upserts: upserts.compactMap { $0.stroke.toBoardItem(boardId: boardId.uuidString, createdAt: now, now: now, page: $0.page) },
            deleteIds: deletes.map(\.uuidString))
        return Self.byUUID(failed)
    }

    /// 存一张画板上的图，并对账它指向的那张图（撤销删除 = 引用回来，要当场脱离待删除；对账失败同 `saveImageNote`）。
    func saveBoardImage(boardId: UUID, _ im: BoardImage, page: (id: UUID, origin: CGPoint)? = nil) throws {
        let store = try openStore()
        guard let item = im.toItem(boardId: boardId.uuidString, page: page) else { return }
        try store.upsertBoardItem(item)
        try? store.reconcileImageOrphans(only: [im.image])
    }

    func deleteBoardImage(id: UUID, image sha: String) throws {
        let store = try openStore()
        try store.deleteBoardItem(id: id.uuidString)
        try? store.reconcileImageOrphans(only: [sha])
    }
}
