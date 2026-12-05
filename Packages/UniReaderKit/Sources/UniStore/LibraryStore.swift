import Foundation
#if canImport(CoreGraphics)
import CoreGraphics    // Linux 上 CGRect 等由 Foundation 提供（服务器经符号链接编这个文件）
#endif

/// 打开工作区库失败的原因（`LibraryStore.init(workspaceFolder:)`）。
public enum LibraryStoreError: Error, Equatable, LocalizedError {
    /// 库是更新版本的 UniReader 写的（结构版本比本版本认识的新）：不碰它，请用户升级。
    case newerSchema(found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case .newerSchema(let found, let supported):
            return String(format: NSLocalizedString("This workspace was saved by a newer version of UniReader (format %d; this version understands up to %d). Update UniReader to open it.", comment: ""), found, supported)
        }
    }
}

/// 一个工作区的持久层：`<工作区>/UniReader/library.sqlite`（自有 schema，跨平台可读）。
/// 单一真相源；所有读写走这里。非线程安全，请在主线程使用（`storedID` 那张小表自带锁：笔迹窄查在后台线程跑）。
public final class LibraryStore {
    private let db: SQLiteDB
    public let fileURL: URL
    public static let schemaVersion = 29

    /// 打开/创建工作区库（文件夹须已存在）。会建表并跑迁移。
    public init(workspaceFolder: URL) throws {
        let dir = workspaceFolder.appendingPathComponent("UniReader", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("library.sqlite")
        db = try SQLiteDB(path: fileURL.path)
        try migrate()
    }

    // MARK: - 别端写的非规范 id（安卓 2026-10-29 之前的小写 UUID）

    /// 模型层把 `note` / `ink_layer` / `scratch_pad` 的 id 解析成 `UUID`、写回时用 `uuidString`（大写）。
    /// 安卓 2026-10-29 之前建的行是**小写** UUID 串——直接按大写去 upsert / delete 会对不上（改了多出一行、删了删不掉）。
    /// 所以读行时记下「大写 → 库里原样」，写 / 删时换回库里那份。**不改库里已有的 id**：改了会让离线镜像的基线
    /// （`sync_base` 按 row id 记）对不上。行总是先被读进来才会被改 / 删，所以记到的一定够用。
    private let idAliasLock = NSLock()
    private var storedIDs: [String: String] = [:]

    /// 读到一行：id 里有小写字母就记下来（规范的大写 UUID 一个字节都不多存）。
    private func remember(_ id: String) {
        guard id.utf8.contains(where: { $0 >= 0x61 && $0 <= 0x7A }) else { return }
        idAliasLock.lock()
        storedIDs[id.uppercased()] = id
        idAliasLock.unlock()
    }

    /// 写 / 删时用的 id：读到过的非规范 id 换回库里原样，其余原样返回。
    public func storedID(_ id: String) -> String {
        idAliasLock.lock()
        defer { idAliasLock.unlock() }
        if storedIDs.isEmpty { return id }
        return storedIDs[id.uppercased()] ?? id
    }

    /// **显式**关闭底层连接（幂等）；之后所有读写自动退化成 no-op。
    /// 为什么不能只靠 ARC/`deinit`：见 `SQLiteDB.close()`（可移动硬盘弹不出去）。
    public func close() { db.close() }

    // MARK: - 整库操作（离线镜像用，`MirrorBuilder`）

    /// 把 `-wal` 合并回主库。搬运/复制工作区前必做——只拷 `.sqlite` 会静默丢掉最近的写入
    /// （安卓端为此踩过坑，`ANDROID-STANDALONE-PLAN.md §9.2`）。
    /// FAT32/exFAT 上 WAL 建不起来时这是空操作，不报错。
    public func checkpointTruncate() { try? db.exec("PRAGMA wal_checkpoint(TRUNCATE)") }

    /// 把整库一致地拷到 [path]（`VACUUM INTO`）。
    ///
    /// **为什么不是 `cp` 那三个文件**：`.sqlite`/`-wal`/`-shm` 分三次拷不是原子的，中间还有写入
    /// 就拿到一份撕裂的库；而 `VACUUM INTO` 在一个读事务里生成，天生一致，还顺带压缩、不需要停写。
    /// 目标文件**已存在会失败**（SQLite 的行为），正好挡住误覆盖。
    public func vacuumInto(_ path: String) throws {
        try db.run("VACUUM INTO ?", [.text(path)])
    }

    /// 定时备份用的快照：同 `vacuumInto`，但 **WAL 下另开一条只读连接跑**。
    ///
    /// 🔴 为什么（2026-12-05 性能排查）：`SQLiteDB` 每条语句从头到尾持着自己的锁，`VACUUM INTO` 是一条语句，
    /// 库大、在慢卷上要跑好几秒——在本连接上跑，这几秒里主线程上的每次读写（落笔存库、换文档装载）都在等它，
    /// 而第一次定时备份正好在打开工作区 8 秒后。只读连接读的是 WAL 下的一致快照（已提交的内容），不挡写，
    /// 也就不用先 `wal_checkpoint(TRUNCATE)`。
    /// 不是 WAL（FAT32 / exFAT 上建不起来）时退回原来的做法：回滚日志模式下读者会挡写，另开连接反而会让主线程的写在
    /// 3 秒后报 busy 失败。
    public func snapshotInto(_ path: String) throws {
        let mode = (try? db.query("PRAGMA journal_mode"))?.first?["journal_mode"] as? String
        if mode?.lowercased() == "wal", let ro = try? SQLiteDB(readOnlyPath: fileURL.path) {
            defer { ro.close() }
            try ro.run("VACUUM INTO ?", [.text(path)])
            return
        }
        checkpointTruncate()
        try vacuumInto(path)
    }

    /// 本库里**参与同步的全部行**（离线镜像三方合并的一个输入，见 `MirrorStore.snapshot`）。
    /// 走这里而不是把 `db` 开放出去：这个类的约定是「所有读写走 DAO」，
    /// 为一个功能破例交出连接，下一个功能就会照着做。
    public func mirrorSnapshot() throws -> MirrorDiff.Snapshot { try MirrorStore.snapshot(db) }

    /// 本库 `ocr_page` 的全部键（纯 additive 表，不进基线，见 `MirrorStore.ocrKeys`）。
    public func mirrorOCRKeys() throws -> Set<MirrorDiff.OCRKey> { try MirrorStore.ocrKeys(db) }

    /// 本工作区拿得出来的图片（有行且文件在，见 `MirrorStore.imageKeys`）。同 OCR 那条 additive 通道。
    public func mirrorImageKeys() throws -> Set<String> { try MirrorStore.imageKeys(db, folder: workspaceFolder) }

    /// 本库 `page_align` 的「内容 hash → updated_at」（扫描页对齐那条通道，见 `MirrorStore.alignStamps`）。
    public func mirrorAlignStamps() throws -> [String: String] { try MirrorStore.alignStamps(db) }

    /// 工作区包的根（`fileURL` 是 `<根>/UniReader/library.sqlite`）。
    public var workspaceFolder: URL { fileURL.deletingLastPathComponent().deletingLastPathComponent() }

    /// 镜像基线（`sync_base`）。不是镜像时返回空 —— 那张表只在镜像库里存在。
    public func syncBase() throws -> [String: [String: String]] { try MirrorStore.syncBase(db) }

    /// 重算基线（合并完成后要重置成「此刻两端一致」的样子）。
    @discardableResult
    public func rebuildSyncBase() throws -> Int { try MirrorStore.rebuildSyncBase(db) }

    /// 把底层连接**限时**交给离线镜像的合并逻辑（`MirrorApply`）。
    ///
    /// 这是本类「所有读写走 DAO」这条约定的**唯一例外**，理由在于合并要对**任意表**做通用的
    /// upsert/delete（列由 `PRAGMA table_info` 现取），给它写一套 DAO 等于把 `MirrorApply`
    /// 抄进这个文件。作用域式交出、只此一处、名字里带 `mirror` 便于 grep ——
    /// **别拿它当"拿连接的口子"用**，下一个功能照着做，这个类就名存实亡了。
    public func withMirrorDB<T>(_ body: (SQLiteDB) throws -> T) rethrows -> T { try body(db) }

    // MARK: - 回收站（`BACKUP-PLAN.md §2`，实现在 `TrashStore`）
    //
    // 同 `mirrorSnapshot` 那几条的口径：连接不出这个类，只把四个具体动作开出去。
    // 搬运要按列通用地复制整张表（列由 `PRAGMA table_info` 现取），故实现另起一个文件。

    /// 把一篇文档的全部行归档进 [path] 的新快照库。🔴 **归档成功之后才允许调 `deleteDocument`**。
    public func archiveDocument(id: String, to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveDocument(db, documentId: id, to: path)
    }
    public func archiveBoard(id: String, to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveBoard(db, boardId: id, to: path)
    }

    /// 把一个笔迹图层连同它那些笔画归档。判定与 `deleteInkStrokes` 同一套（默认层含无 `layerId` 的老行）。
    public func archiveInkLayer(documentId: String, layerId: String, isDefaultLayer: Bool,
                         to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveInkLayer(db, documentId: documentId, layerId: layerId,
                                       rowId: storedID(Self.inkLayerRowID(layerId, documentId: documentId)),
                                       isDefaultLayer: isDefaultLayer, to: path)
    }

    /// 把一篇文档里指定的几条批注（`note` 行，按 id）归档。
    public func archiveNotes(documentId: String, ids: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveNotes(db, documentId: documentId, ids: ids, to: path)
    }

    /// 把几道习题（连同作答记录）归档。
    public func archiveExercises(ids: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveExercises(db, ids: ids, to: path)
    }

    /// 清除做题记录前归档：那几道题 + 它们在 App 里做的作答（不含书上的作答）。
    public func archiveExerciseAttempts(ids: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveExerciseAttempts(db, ids: ids, to: path)
    }

    /// 这几道题里，有几道在 App 里做过（有 `source <> mark` 的作答）——清除做题记录只管这些。返回那几道的 id。
    public func exercisesWithAttempts(ids: [String]) throws -> [String] {
        guard !ids.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        return try db.query("""
        SELECT DISTINCT exercise_id FROM exercise_attempt WHERE exercise_id IN (\(marks)) AND source <> ?
        """, ids.map { .text($0) } + [.text(LibExerciseAttempt.markSource)], row: { $0.text(0) })
    }

    /// 清除做题记录（`EXERCISE-PLAN.md §31`，调用方先归档）：删掉这几道题在 App 里做的全部作答，**书上的作答留着**；
    /// 错题本按剩下的记录重算——书上的作答是错的仍留在错题本，否则移出（用户 2026-11-15 定：错题本跟着更新）。
    /// 一个事务。返回删了几条作答。
    @discardableResult
    public func clearExerciseAttempts(ids: [String]) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let params = ids.map { SQLiteDB.Value.text($0) }
        let mark = SQLiteDB.Value.text(LibExerciseAttempt.markSource)
        var removed = 0
        try db.transaction {
            removed = try db.query("""
            SELECT COUNT(*) FROM exercise_attempt WHERE exercise_id IN (\(marks)) AND source <> ?
            """, params + [mark], row: { Int($0.int64(0)) }).first ?? 0
            try db.run("DELETE FROM exercise_attempt WHERE exercise_id IN (\(marks)) AND source <> ?", params + [mark])
            let stillWrong = "EXISTS (SELECT 1 FROM exercise_attempt a WHERE a.exercise_id = exercise.id AND a.correct = 0)"
            try db.run("""
            UPDATE exercise SET wrong = \(stillWrong), updated_at = ?
            WHERE id IN (\(marks)) AND wrong <> \(stillWrong)
            """, [.text(ISO.string(.now))] + params)
        }
        return removed
    }

    /// 把几份 Agent 上下文归档（v23）。
    public func archiveAgentContexts(ids: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveAgentContexts(db, ids: ids, to: path)
    }

    /// 把几条 Agent 记忆归档（v25）。
    public func archiveAgentMemories(ids: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveAgentMemories(db, ids: ids, to: path)
    }

    /// 工作区统计（MCP `workspace_stats`，`MCP-PLAN.md §38`）：只 COUNT / SUM / GROUP BY，不读正文。实现在 `StatsStore`。
    public func stats(_ q: StatsStore.Query) throws -> StatsStore.Report { try StatsStore.collect(db, q) }

    /// 把日程归档（v26）：几份计划连同名下的事项 + 几件单独的事项。
    public func archiveSchedule(planIds: [String], itemIds: [String], to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveSchedule(db, planIds: planIds, itemIds: itemIds, to: path)
    }

    /// 恢复前探路：这份快照的 PDF 已经被重新导入过吗（返回要并入的那篇文档 id）。
    public func trashMergeTarget(snapshot path: String) throws -> String? {
        try TrashStore.mergeTarget(db, snapshot: path)
    }

    /// 把快照写回主库（`remapDocumentId` 非 nil = 并入现有那篇，见 `TrashStore.restore`）。
    @discardableResult
    public func restoreTrash(snapshot path: String, remapDocumentId: String?) throws -> Int {
        try TrashStore.restore(db, snapshot: path, remapDocumentId: remapDocumentId)
    }

    /// 重新数一份快照里有什么（manifest 丢了 / 版本对不上时用）。
    public func trashSummary(snapshot path: String) throws -> TrashStore.Archived {
        try TrashStore.summary(db, snapshot: path)
    }

    // MARK: - Schema / 迁移

    /// 打开时把库升到本版本的结构（清理方案 P0-5，`SchemaVersionTests`）：
    /// - 库比本版本新（更新版本的 UniReader 写的）→ 抛 `.newerSchema`，**一个字节都不动**（原来会把版本号改小，
    ///   之后无法从版本号判断表结构；规则同安卓 `Schema.kt` 只往上写、服务器 `HostedWorkspace.install` 拒收）；
    /// - 升级整体放在一个事务里：中途任何一步失败都退回升级前的样子（原来会留下升到一半的库）。
    private func migrate() throws {
        let found = metaInt("schema_version")
        if let found, found > Self.schemaVersion {
            throw LibraryStoreError.newerSchema(found: found, supported: Self.schemaVersion)
        }
        try db.transaction { try applySchema(fresh: found == nil) }
    }

    /// 建表 / 补列 / 记版本（`migrate` 在一个事务里调）。版本号只会往上写：比本版本新的库进不到这里。
    private func applySchema(fresh: Bool) throws {
        // 建表（含最新列；已存在则不动）。
        try db.exec("""
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS document (
          id TEXT PRIMARY KEY, title TEXT NOT NULL, page_count INTEGER NOT NULL,
          added_at TEXT NOT NULL, last_opened_at TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
          read_page INTEGER NOT NULL DEFAULT 0, read_frac REAL NOT NULL DEFAULT 0,
          read_zoom REAL NOT NULL DEFAULT 1, read_hfrac REAL NOT NULL DEFAULT 0,
          group_name TEXT NOT NULL DEFAULT '', canvas_mode INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS variant (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          content_hash TEXT NOT NULL UNIQUE, page_count INTEGER NOT NULL, added_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_variant_document ON variant(document_id);
        CREATE TABLE IF NOT EXISTS location (
          id TEXT PRIMARY KEY,
          variant_id TEXT NOT NULL REFERENCES variant(id) ON DELETE CASCADE,
          path TEXT NOT NULL, is_valid INTEGER NOT NULL DEFAULT 1, last_validated_at TEXT,
          in_workspace INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_location_variant ON location(variant_id);
        CREATE TABLE IF NOT EXISTS note (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL, page INTEGER NOT NULL,
          anchor_x REAL NOT NULL, anchor_y REAL NOT NULL, anchor_w REAL NOT NULL, anchor_h REAL NOT NULL,
          payload BLOB NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
          points BLOB, points_at TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_note_document_page ON note(document_id, page);
        -- 2026-09-10：按类读（`notes(documentId:kind:)` / 笔迹按页窗口 `inkRows(pages:)`）走这条。
        -- 只有上面那条索引时，`document_id=? AND kind=?` 要把这篇文档**每一行**的表页都翻一遍再筛 kind——
        -- 一篇 2616 笔的文档就是三百多个表页；库在外置盘、页缓存冷的时候，开文档第一条碰 note 表的查询
        -- 要为此等上百毫秒（账本上先是「笔迹读库 158ms」，笔迹挪到后台后变成「注解 154ms」，同一笔账换了个名字）。
        -- 索引不是数据契约（安卓 `Schema.kt` 只管建新库，老库由这里补），故不升 schema_version。
        CREATE INDEX IF NOT EXISTS idx_note_document_kind_page ON note(document_id, kind, page);
        -- 2026-12-05：不带文档的按类读（`notes(kind:)` 回顾点标签、`imageRefCounts` / `imageRefCount` 图片引用计数）
        -- 原来只能整表扫，而 note 表大半是笔迹行；存一张图片笔记、开一次回顾点对话框就把整张表翻一遍。同上，不升 schema_version。
        CREATE INDEX IF NOT EXISTS idx_note_kind ON note(kind);
        -- v3：扫描页 OCR 结果缓存（跨平台契约）。按内容 hash（= variant 物理内容）+ 页 + 引擎 缓存，
        -- 随文件移动/换机复用；payload = JSON {w,h,runs:[{text,x,y,w,h}]}（归一化 0~1，左上原点）。
        CREATE TABLE IF NOT EXISTS ocr_page (
          content_hash TEXT NOT NULL, page INTEGER NOT NULL, provider TEXT NOT NULL,
          payload BLOB NOT NULL, lang TEXT, created_at TEXT NOT NULL,
          PRIMARY KEY (content_hash, page, provider)
        );
        -- v7：多层笔迹的图层注册表（挂逻辑文档，全版本共用，同 note）。笔画本身仍在 note(kind=2)，
        -- 靠 payload 里的 layer_id 关联到这里的一行；这张表只存图层的名字/颜色/顺序/可见性。
        CREATE TABLE IF NOT EXISTS ink_layer (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          name TEXT NOT NULL, color_key TEXT NOT NULL DEFAULT '',
          sort_order INTEGER NOT NULL DEFAULT 0, visible INTEGER NOT NULL DEFAULT 1,
          created_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_ink_layer_document ON ink_layer(document_id);
        -- v8：草稿纸（盖在 PDF 之上的无限白板，不改 PDF 原文）。挂逻辑文档，全版本共用，同 note。
        -- 锚点 = 创建时所在页 + 页内归一化点（页面上那枚图钉）；草稿纸上的笔迹仍在 note，但 kind=4、
        -- payload 里带 pad_id 指回这里，且点集是**画布坐标（逻辑点，可负无界）**而非页内 0~1 归一化。
        -- 视口（滚动/缩放）刻意不落库：三端各自独立，打开一律回画布原点。
        CREATE TABLE IF NOT EXISTS scratch_pad (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          title TEXT NOT NULL DEFAULT '',
          anchor_page INTEGER NOT NULL DEFAULT 0,
          anchor_x REAL NOT NULL DEFAULT 0, anchor_y REAL NOT NULL DEFAULT 0,
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)',
          pattern TEXT NOT NULL DEFAULT 'dots',
          show_page INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_scratch_pad_document ON scratch_pad(document_id);
        -- 2026-09-10：页面几何缓存（本端私有的纯 additive 缓存表，同 ocr_page 的性质：按内容 hash、
        -- 不进镜像基线、不升 schema_version、别的端不必认识）。`PageLayout` 只要每页「高/宽 × 参考宽」
        -- 一个数，开文档遍历 340 页 `page.bounds` 在冷的外置盘上要 ~100ms（账本 `布局计算 96(316页)`），
        -- 有这张表就一行 5KB 读完开画。heights = JSON 数组（文档单位，见 PageLayout.refWidth）。
        CREATE TABLE IF NOT EXISTS page_geom (
          content_hash TEXT PRIMARY KEY, page_count INTEGER NOT NULL,
          heights BLOB NOT NULL, created_at TEXT NOT NULL
        );
        -- v13：图片本体注册表（`IMAGE-NOTE-PLAN.md §2`，跨端契约）。文件在 `<工作区>/Images/<sha256>.<ext>`，
        -- **主键就是内容 SHA-256**（同图只存一份；两端各自导入同一张图在镜像合并时天然合一）。
        -- 引用 = note 表 kind=6 的 payload `image` 键指向这里，**不存计数列**——数出来的永远对
        -- （`imageRefCounts`）。orphaned_at 非 NULL = 从那一刻起没有引用（待删除），30 天后 `purgeImages` 真删。
        -- 离线镜像走 OCR 那条纯 additive 通道（不进 sync_base，`MirrorApply.fillImages`）。
        CREATE TABLE IF NOT EXISTS image (
          sha256 TEXT PRIMARY KEY,
          ext TEXT NOT NULL,
          width INTEGER NOT NULL, height INTEGER NOT NULL, bytes INTEGER NOT NULL,
          created_at TEXT NOT NULL,
          orphaned_at TEXT
        );
        -- v14：扫描页对齐（`SCAN-ALIGN-PLAN.md §3`，跨端契约）。按内容 hash（同 ocr_page）：每页旋转 + 平移参数 +
        -- 开关。payload = JSON {"v":1,"w":目标页宽,"pages":[[rot,dx,dy,sw,sh],…]}。**只有 Mac 写**（测量要跑像素统计），
        -- 安卓只读。关开关不删行（enabled=0，再开不用重测）。离线镜像按 updated_at 取新（方案 §5），不进 sync_base。
        CREATE TABLE IF NOT EXISTS page_align (
          content_hash TEXT PRIMARY KEY,
          enabled INTEGER NOT NULL DEFAULT 0,
          page_count INTEGER NOT NULL,
          payload BLOB NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        -- v15：工作区里的 Markdown 笔记（`MARKDOWN-NOTES-PLAN.md §2`）。**与 PDF 分表**，理由见方案 §2.1
        -- （`document` 一半的列对 md 是垃圾；`variant/content_hash` 是给不可变文件设计的，md 每存一次就换 hash；
        --  混表还要在 8 处消费方各加一道 kind 过滤，漏一处就是一个 bug）。
        -- 🔴 **正文不进库**：就是 `<工作区>/Notes/…` 下的 md 文件本身（那个目录用 Obsidian 打开仍是正常 vault）。
        -- 这张表只存元数据；库与文件对不上时**以文件系统为真源**。
        -- `id` 就是 `[[名字|<id>]]` 里的那个 id，**一旦写进文件就不许换**（换了所有指向它的链接同时断）。
        CREATE TABLE IF NOT EXISTS md_doc (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          rel_path TEXT NOT NULL,
          group_name TEXT NOT NULL DEFAULT '',
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          last_opened_at TEXT NOT NULL
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_md_doc_path ON md_doc(rel_path);
        -- v16：画板笔记（`BOARD-NOTE-PLAN.md §2`，跨端契约）。工作区里一篇独立的无限白板，**不挂 document**。
        -- 纸样两列与 scratch_pad 同语义；group_name 预留一级分组（同 document.group_name）。
        -- 🔴 安卓模式1 在没有这两张表的库上会用**逐字相同**的语句补建（方案 §2.4），改这里必须同步 `Schema.kt`。
        CREATE TABLE IF NOT EXISTS board_note (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)',
          pattern TEXT NOT NULL DEFAULT 'dots',
          group_name TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          viewport_x REAL NOT NULL DEFAULT 0,
          viewport_y REAL NOT NULL DEFAULT 0,
          viewport_zoom REAL NOT NULL DEFAULT 0,
          last_opened_at TEXT
        );
        -- 画板上的东西，一条一行（离线镜像按行合并）：kind 1 = 笔迹（payload 同草稿纸 kind=4，不带 padId）、
        -- 2 = 图片（payload {image,caption,source}）。x/y/w/h = 画布坐标包围盒（左上原点，逻辑点）。
        CREATE TABLE IF NOT EXISTS board_item (
          id TEXT PRIMARY KEY,
          board_id TEXT NOT NULL REFERENCES board_note(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL,
          x REAL NOT NULL, y REAL NOT NULL, w REAL NOT NULL, h REAL NOT NULL,
          payload BLOB NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          points BLOB, points_at TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_board_item_board ON board_item(board_id);
        -- v17：分页画板的页（`BOARD-NOTE-PLAN.md §9`）。一个画板有页 = 分页模式，没有页 = 无限画布。
        -- 分页画板上的条目在 payload 里带 "page"（这里的 id），点与 x/y/w/h 是**页内坐标**。
        -- sort_key = 小数排序键（插页取前后两页中点）；width/height 整本统一（每页存同一个值、一起改）；
        -- template = 背景模板（blank / lined / grid / dots / cornell / twoColumn）。
        CREATE TABLE IF NOT EXISTS board_page (
          id TEXT PRIMARY KEY,
          board_id TEXT NOT NULL REFERENCES board_note(id) ON DELETE CASCADE,
          sort_key REAL NOT NULL,
          width REAL NOT NULL, height REAL NOT NULL,
          template TEXT NOT NULL DEFAULT 'blank',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_board_page_board ON board_page(board_id, sort_key);
        -- 2026-12-05：画板条目按类读（图片引用计数；条目大半是笔迹），同 `idx_note_kind`。放在 v16 那段外面：
        -- 那两张表的建表语句安卓要逐字照抄补建，索引不是契约、不必跟。
        CREATE INDEX IF NOT EXISTS idx_board_item_kind ON board_item(kind);
        -- v20：习题（`EXERCISE-PLAN.md §2`）。一行一道题；题目内容在 payload（JSON），可筛选 / 排序的放列。
        -- page 0 起（可空）；seq = 同页内的先后；kind 0 单选 / 1 多选；starred 收藏；wrong 在错题本里。
        -- chapter = 所属章节在目录里的路径，JSON 字符串数组（从顶层到最深一级，`["第二章 导数","2.3 求导法则"]`），
        -- 空串 = 没设章节（§2.3）。
        -- v24：tags = 题目标签（真题 / 模拟 …，自由添加），JSON 字符串数组，空串 = 没有；重导题目时 Agent 给了才覆盖。
        -- v27（§32）：marks = 用户在题干 / 文章 / 选项上划的高亮，JSON 数组 `[{"field","text","nth"}]`，空串 = 没有；
        -- 同 note 是用户状态，重导题目不动它。
        -- v22（§12）：note = 用户给这道题写的笔记（Markdown + `$…$`），空串 = 没写；同收藏 / 错题是用户状态，重导题目不动它。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS exercise (
          id TEXT PRIMARY KEY,
          document_id TEXT REFERENCES document(id) ON DELETE CASCADE,
          page INTEGER,
          seq INTEGER NOT NULL DEFAULT 0,
          kind INTEGER NOT NULL DEFAULT 0,
          number TEXT NOT NULL DEFAULT '',
          section TEXT NOT NULL DEFAULT '',
          payload BLOB NOT NULL,
          starred INTEGER NOT NULL DEFAULT 0,
          wrong INTEGER NOT NULL DEFAULT 0,
          source TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          chapter TEXT NOT NULL DEFAULT '',
          note TEXT NOT NULL DEFAULT '',
          tags TEXT NOT NULL DEFAULT '',
          marks TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX IF NOT EXISTS idx_exercise_doc ON exercise(document_id, page, seq);
        -- 每次作答一行。answer：选择题 = 选中的选项键按字母序拼起来（"B" / "AC"）；填空 = JSON 字符串数组（每空一格）；
        -- 主观题 = 写的文字。correct 1 对 / 0 错 / NULL 还没判（没答案没法判，或等自己判 / Agent 判）。
        -- source '' = 在 App 里练的；'mark' = 从用户在文档上的作答（高亮 / 手写）认出来的，每道题至多一条（§2.4）。
        -- v21（§11）：ink = 手写（JSON，可空）；judged_by = 谁判的（'' 程序判或还没判 / 'self' / 'agent'，后判的为准）；
        -- feedback = Agent 批改的评语（Markdown）。
        CREATE TABLE IF NOT EXISTS exercise_attempt (
          id TEXT PRIMARY KEY,
          exercise_id TEXT NOT NULL REFERENCES exercise(id) ON DELETE CASCADE,
          answer TEXT NOT NULL,
          correct INTEGER,
          elapsed_ms INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT '',
          ink BLOB,
          judged_by TEXT NOT NULL DEFAULT '',
          feedback TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX IF NOT EXISTS idx_exercise_attempt_ex ON exercise_attempt(exercise_id, created_at);
        -- v23：Agent 上下文（`ACP-AGENT-PLAN.md §12`）。一段 Agent 对话的交接摘要（那个 Agent 自己写的 Markdown），
        -- 换一个 Agent（Kimi / Claude Code / Qwen…）新开对话时带上它接着聊。工作区级，不挂文档。
        -- agent = 写摘要的 Agent 的名字；session_id = 那段对话在它那边的会话 id（只对同一个 Agent 有意义，空串 = 不知道）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS agent_context (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          summary TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          session_id TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        -- v25：Agent 记忆（`ACP-AGENT-PLAN.md §21`）。Agent 记下、以后每段新对话自动带上的长期备忘（一两句话，Markdown）：
        -- 用户的偏好、学到哪了、某本书的约定……工作区级，不挂文档。agent = 写下它的 Agent 的名字。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS agent_memory (
          id TEXT PRIMARY KEY,
          content TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        -- v25：Agent 对话记录（`ACP-AGENT-PLAN.md §22`）。一轮一行：用户那句话 + Agent 的回复（不含工具输出、思考过程），
        -- 只追加不改；进全工作区搜索（开了语义搜索就算向量），Agent 用 search 查以前聊过什么。
        -- conversation_id = App 这边的一段对话（几轮共用）；session_id = 那个 Agent 的会话 id（空串 = 不知道）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS agent_turn (
          id TEXT PRIMARY KEY,
          conversation_id TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          session_id TEXT NOT NULL DEFAULT '',
          user_text TEXT NOT NULL DEFAULT '',
          reply_text TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_agent_turn_conversation ON agent_turn(conversation_id, created_at);
        -- v26：日程（`SCHEDULE-PLAN.md`）。计划 = 一组事项（多半是 Agent 一次排出来的，比如「第三章复习，两周」），
        -- goal = 这份计划要达成什么；agent = 排它的 Agent 的名字（用户自己建的为空串）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS schedule_plan (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          goal TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        -- v26：日程事项。plan_id 空串 = 不属于哪份计划（用户随手加的）。day = 'YYYY-MM-DD'（本地日历日，不带时区），
        -- 空串 = 还没排日期；start_min = 当天第几分钟开始（-1 = 不定时），duration_min = 预计多少分钟（0 = 没说）；
        -- done_at = 做完的时间（ISO 8601，空串 = 没做完），result = 做完后写的一句「做得怎样」（Agent 据此调整后面的计划）；
        -- seq = 同一天里的先后。detail 是 Markdown，可写 [[书名#page=12]] 这类链接（关系只从正文里认，不另存）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS schedule_item (
          id TEXT PRIMARY KEY,
          plan_id TEXT NOT NULL DEFAULT '',
          title TEXT NOT NULL DEFAULT '',
          detail TEXT NOT NULL DEFAULT '',
          day TEXT NOT NULL DEFAULT '',
          start_min INTEGER NOT NULL DEFAULT -1,
          duration_min INTEGER NOT NULL DEFAULT 0,
          done_at TEXT NOT NULL DEFAULT '',
          result TEXT NOT NULL DEFAULT '',
          seq INTEGER NOT NULL DEFAULT 0,
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_schedule_item_day ON schedule_item(day);
        CREATE INDEX IF NOT EXISTS idx_schedule_item_plan ON schedule_item(plan_id);
        -- v28（随 v28 一起发布，`WEB-DOC-PLAN.md §2`）：网页 = 静态 HTML 课件（一个文件夹：html + 图片 / css / js）。
        -- 文件本体在 `<工作区>/Web/<sha256>`（按内容寻址，同 `Images/`）；这里一行一份，manifest = 清单
        -- JSON 数组 `[{"p":相对路径,"h":sha256,"n":字节数}]`（按路径排序，`WebAssets.encode`）；entry = 入口页的相对路径；
        -- bytes = 全部文件的字节数之和（显示用）。内容只读：改了课件就重新导入（换清单、改 updated_at）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS web_doc (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          entry TEXT NOT NULL DEFAULT 'index.html',
          manifest TEXT NOT NULL DEFAULT '[]',
          bytes INTEGER NOT NULL DEFAULT 0,
          group_name TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          last_opened_at TEXT
        );
        -- 网页自己存的数据（`WEB-DOC-PLAN.md §5`）：页面里的 `window.unireader.set(key, value)` 写到这里，
        -- 学到哪了、做题记录之类，随同步到别的设备。一个键一行；id = web_id + 0x1F + key（同步按单列主键认行）；
        -- value = JSON 文本。删网页时连它们一起删（进回收站）。
        -- 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        CREATE TABLE IF NOT EXISTS web_kv (
          id TEXT PRIMARY KEY,
          web_id TEXT NOT NULL,
          key TEXT NOT NULL,
          value TEXT NOT NULL DEFAULT 'null',
          updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_web_kv_web ON web_kv(web_id);
        """)
        // 已有库补列（幂等：列已存在则跳过）。v1 → v2 加入 阅读进度 + in_workspace。
        // v2 → v3 只新增 ocr_page 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        try addColumnIfMissing("document", "read_page", "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfMissing("document", "read_frac", "REAL NOT NULL DEFAULT 0")
        try addColumnIfMissing("location", "in_workspace", "INTEGER NOT NULL DEFAULT 0")
        // v3 → v4：记住上次缩放（相对 fit-width 的倍率，1=贴合宽度）。
        try addColumnIfMissing("document", "read_zoom", "REAL NOT NULL DEFAULT 1")
        // v4 → v5：记住上次横向滚动比例（offsetX / pageW，缩放态才非 0）。
        try addColumnIfMissing("document", "read_hfrac", "REAL NOT NULL DEFAULT 0")
        // v5 → v6：外部文件与工作区同盘（移动硬盘等）时，path 存工作区相对路径而非绝对路径。
        try addColumnIfMissing("location", "is_relative", "INTEGER NOT NULL DEFAULT 0")
        // v7 → v8 只新增 scratch_pad 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // 草稿纸笔迹复用 note 表（kind=4），故 note 也不用改结构。
        // v8 → v9：草稿纸加底纹（无/点阵/小格）。已有的纸补列即得默认 dots，与 v8 的观感一致。
        try addColumnIfMissing("scratch_pad", "pattern", "TEXT NOT NULL DEFAULT 'dots'")
        // v9 → v10：草稿纸可以把它锚定的那一页垫在纸下面当参照。**已有的纸补列即 0（关）**——
        // 老纸的观感一点不变；只有新建的纸默认开（见 `ScratchPad.showPage`）。
        try addColumnIfMissing("scratch_pad", "show_page", "INTEGER NOT NULL DEFAULT 0")
        // v10 → v11：文档一级分组（工作区内再分组，快速筛选用）。空串 = 未分组；不建分组表——
        // 分组没有独立元数据（顺序按名字排），一个字符串列最省，跨端读取也零成本兼容。
        try addColumnIfMissing("document", "group_name", "TEXT NOT NULL DEFAULT ''")
        // v11 → v12：画板模式（页面两侧空白也能写字）。逐文档记；已有文档补列即 0（关），观感不变。
        // 页边笔迹仍是页内笔迹（note kind=2），只是归一化 x 越出 0~1，故 note 表不用动。
        try addColumnIfMissing("document", "canvas_mode", "INTEGER NOT NULL DEFAULT 0")
        // v12 → v13 只新增 image 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // 图片笔记复用 note 表（kind=6），故 note 也不用改结构。
        // v13 → v14 只新增 page_align 表（同上，无需 ALTER）。
        // v14 → v15 只新增 md_doc 表（同上，无需 ALTER）。Markdown 笔记正文在文件里，不动其它表。
        // v15 → v16 只新增 board_note / board_item 两张表（同上，无需 ALTER）。
        // v16 → v17 只新增 board_page 表（同上，无需 ALTER）；页内坐标的 "page" 键在 payload 里，不动 board_item 结构。
        // v17 → v18：笔迹点集改存二进制（`BINARY-INK-PLAN.md`）。points = `InkPointsBlob`，points_at = 写它那一刻
        // 这一行的 updated_at（不相等 = 旧版 App 之后改过这一行，二进制已过期，读 JSON）。payload 一个键不删。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致。
        try addColumnIfMissing("note", "points", "BLOB")
        try addColumnIfMissing("note", "points_at", "TEXT")
        try addColumnIfMissing("board_item", "points", "BLOB")
        try addColumnIfMissing("board_item", "points_at", "TEXT")
        // v18 → v19：画板笔记记住上次的视口（原点 + 缩放），打开时回到离开那一刻而不是画布原点
        // （用户 2026-09-26 提；与 `document.read_zoom` 同类，故意不进 `MirrorFingerprint`——
        // 单纯翻看不改内容，进指纹会把「只是看了看」的画板判成「改过」）。
        try addColumnIfMissing("board_note", "viewport_x", "REAL NOT NULL DEFAULT 0")
        try addColumnIfMissing("board_note", "viewport_y", "REAL NOT NULL DEFAULT 0")
        try addColumnIfMissing("board_note", "viewport_zoom", "REAL NOT NULL DEFAULT 0")
        // v19 → v20 新增 exercise / exercise_attempt 两张表（上面 CREATE TABLE IF NOT EXISTS 已覆盖）。
        // 下面两列是 v20 发布前补的（2026-10-11，章节 + 书上作答）：开发包里已经建过这两张表的库靠它们补上。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致。
        try addColumnIfMissing("exercise", "chapter", "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing("exercise_attempt", "source", "TEXT NOT NULL DEFAULT ''")
        // v20 → v21：填空 / 主观题（`EXERCISE-PLAN.md §11`）——作答带手写、谁判的、Agent 评语。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是离线镜像 `MirrorFp.specs` 的列序）。
        try addColumnIfMissing("exercise_attempt", "ink", "BLOB")
        try addColumnIfMissing("exercise_attempt", "judged_by", "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing("exercise_attempt", "feedback", "TEXT NOT NULL DEFAULT ''")
        // v21 → v22：题目笔记（`EXERCISE-PLAN.md §12`）。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        try addColumnIfMissing("exercise", "note", "TEXT NOT NULL DEFAULT ''")
        // v22 → v23 只新增 agent_context 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // v23 → v24：题目标签。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        try addColumnIfMissing("exercise", "tags", "TEXT NOT NULL DEFAULT ''")
        // v24 → v25 只新增 agent_memory、agent_turn 两张表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // v25 → v26 只新增 schedule_plan、schedule_item 两张表（同上，无需 ALTER）。
        // v26 → v27：题目上的高亮（`EXERCISE-PLAN.md §32`）。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        try addColumnIfMissing("exercise", "marks", "TEXT NOT NULL DEFAULT ''")
        // v27 → v28：不改表。习题可以不关联 PDF（`exercise.document_id` 为空，`EXERCISE-PLAN.md §33`），
        // 删文档 / 解除关联时题目留下——合并写入要先把题从要删的文档上摘下来（`MirrorApply.write`），
        // 老版本没有这一步、会连题带作答级联删掉。升版本号只为让新旧版本不混着同步（服务器要求两边版本号相同）。
        if fresh { try setMeta("created_at", ISO.string(.now)) }
        try setMeta("schema_version", String(Self.schemaVersion))
    }

    private func tableColumns(_ table: String) -> Set<String> {
        let rows = (try? db.query("PRAGMA table_info(\(table))")) ?? []
        return Set(rows.compactMap { $0["name"] as? String })
    }
    private func addColumnIfMissing(_ table: String, _ column: String, _ decl: String) throws {
        if !tableColumns(table).contains(column) {
            try db.exec("ALTER TABLE \(table) ADD COLUMN \(column) \(decl)")
        }
    }

    /// 只读偷看工作区名字（迁移命名用）：独立短连接打开库取 `workspace_name`，用完即关。
    /// 库不存在/损坏/无此 meta → nil。须在主 store 打开**之前**调用（避免双连接）。
    public static func peekWorkspaceName(folder: URL) -> String? {
        let file = folder.appendingPathComponent("UniReader/library.sqlite")
        guard FileManager.default.fileExists(atPath: file.path),
              let db = try? SQLiteDB(path: file.path) else { return nil }
        return (try? db.query("SELECT value FROM meta WHERE key=?", [.text("workspace_name")]))?
            .first?["value"] as? String
    }

    /// 一个工作区的**身份**：它是谁、是不是离线副本、源在哪。
    public struct Identity {
        public var id: String?          // workspace_id
        public var name: String?
        /// 非 nil = 这是一份离线副本，值是它源工作区的 `workspace_id`
        public var mirrorOf: String?
        /// 这份副本自己的 id（源库那边的借出记录按它记账）
        public var mirrorId: String?
        /// 副本记下的「上次见到源盘在哪」。只用来给一句人话/迁移兜底，**不作判据**
        public var sourceHint: String?
    }

    /// 瞄一眼这个工作区的身份。
    ///
    /// 给「最近工作区」这类只想看一眼、不打算持有连接的地方用：不建 `LibraryStore` 实例，
    /// 用完当场 `close()`（不靠 deinit —— 理由见 `SQLiteDB.close()`：可移动硬盘会弹不出去）。
    /// 目录不在（盘没插）就是 nil，调用方不必先自己判断存在性。
    public static func peekIdentity(folder: URL) -> Identity? {
        let file = folder.appendingPathComponent("UniReader/library.sqlite")
        guard FileManager.default.fileExists(atPath: file.path),
              let db = try? SQLiteDB(path: file.path) else { return nil }
        defer { db.close() }
        func v(_ key: String) -> String? {
            let s = (try? db.query("SELECT value FROM meta WHERE key=?", [.text(key)]))?
                .first?["value"] as? String
            return (s?.isEmpty ?? true) ? nil : s
        }
        return Identity(id: v("workspace_id"), name: v("workspace_name"),
                        mirrorOf: v(MirrorStore.metaMirrorOf),
                        mirrorId: v(MirrorStore.metaMirrorId),
                        sourceHint: v(MirrorStore.metaMirrorSourceHint))
    }

    // MARK: - meta

    public func meta(_ key: String) -> String? {
        (try? db.query("SELECT value FROM meta WHERE key=?", [.text(key)]))?.first?["value"] as? String
    }
    private func metaInt(_ key: String) -> Int? { meta(key).flatMap { Int($0) } }
    public func setMeta(_ key: String, _ value: String) throws {
        try db.run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                   [.text(key), .text(value)])
    }
    public var workspaceName: String {
        get { meta("workspace_name") ?? "" }
    }
    public func setWorkspaceName(_ name: String) throws { try setMeta("workspace_name", name) }

    /// 工作区的**稳定身份**（离线镜像用，见 `OFFLINE-MIRROR-PLAN.md` §5.1）。只读，不存在返回 nil。
    ///
    /// 为什么不能拿 `workspace_name` 或路径当身份：名字会被改、路径换台机器/换挂载点必变，
    /// 而镜像要靠它认出「我的源盘是哪一个」——插上任意一块盘都能自动匹配，靠路径就得让用户手指。
    public var workspaceId: String? { meta("workspace_id").flatMap { $0.isEmpty ? nil : $0 } }

    /// 取工作区 id，没有就地补一个。**只在真的要用到时调**（建镜像/同步），
    /// 不塞进 `migrate()`：那样每个老库一打开就被写一次，而绝大多数工作区永远不会做镜像。
    /// 库只读（镜像挂在只读卷上等）时写入会失败 → 抛错，调用方据此提示，不静默当成功。
    @discardableResult
    public func ensureWorkspaceId() throws -> String {
        if let id = workspaceId { return id }
        let id = UUID().uuidString
        try setMeta("workspace_id", id)
        return id
    }

    /// 工作区当前打开的文档集合（多窗口会话，存 meta·JSON，随文件夹移动而保留）。
    public func openDocuments() -> [String] {
        guard let s = meta("open_documents"), let data = s.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return arr
    }
    public func setOpenDocuments(_ ids: [String]) throws {
        let data = (try? JSONSerialization.data(withJSONObject: ids)) ?? Data("[]".utf8)
        try setMeta("open_documents", String(data: data, encoding: .utf8) ?? "[]")
    }

    // MARK: - Document

    public func allDocuments() throws -> [LibDocument] {
        try db.query("SELECT * FROM document ORDER BY sort_order ASC, last_opened_at DESC").map(Self.doc)
    }
    public func document(id: String) throws -> LibDocument? {
        try db.query("SELECT * FROM document WHERE id=?", [.text(id)]).first.map(Self.doc)
    }
    public func updateLastOpened(documentId: String, at date: Date = .now) throws {
        try db.run("UPDATE document SET last_opened_at=? WHERE id=?", [.text(ISO.string(date)), .text(documentId)])
    }
    /// 记录阅读进度（视口顶部所在页 + 页内比例 + 缩放倍率 + 横向滚动比例）。
    /// `hfrac` = offsetX / 页宽：画板模式（v12）下页两侧还有页边，它可以大于 1，
    /// 故上限按 `CanvasMargin.limit` 那一侧的最大可能值放宽（原来硬 clamp 到 1 会把横向位置截断）。
    public func updateProgress(documentId: String, page: Int, frac: Double, zoom: Double, hfrac: Double) throws {
        try db.run("UPDATE document SET read_page=?, read_frac=?, read_zoom=?, read_hfrac=? WHERE id=?",
                   [.int(Int64(page)), .double(min(max(0, frac), 1)), .double(zoom),
                    .double(min(max(0, hfrac), 20)), .text(documentId)])
    }
    /// 画板模式开关（v12，逐文档）。
    public func setCanvasMode(documentId: String, on: Bool) throws {
        try db.run("UPDATE document SET canvas_mode=? WHERE id=?", [.int(on ? 1 : 0), .text(documentId)])
    }
    public func rename(documentId: String, title: String) throws {
        try db.run("UPDATE document SET title=? WHERE id=?", [.text(title), .text(documentId)])
    }
    /// 设置文档分组（v11；空串 = 未分组）。调用方负责 trim。
    public func setGroup(documentId: String, group: String) throws {
        try db.run("UPDATE document SET group_name=? WHERE id=?", [.text(group), .text(documentId)])
    }
    /// 设置文档在侧栏里的手动位次（侧栏拖拽排序，2026-09-03）。
    /// ⚠️ 与 `allDocuments` 的 `ORDER BY sort_order ASC, last_opened_at DESC` 配套：
    /// 手动排过的一律 ≥1，**没排过的仍是 0 → 排在最前**（新加的书还是出现在顶上，与拖拽之前的观感一致）。
    public func setSortOrder(documentId: String, order: Int) throws {
        try db.run("UPDATE document SET sort_order=? WHERE id=?", [.int(Int64(order)), .text(documentId)])
    }
    /// 整组改名（to 为空串 = 解散该组，文档回未分组）。
    public func renameGroup(from: String, to: String) throws {
        try db.run("UPDATE document SET group_name=? WHERE group_name=?", [.text(to), .text(from)])
    }
    public func deleteDocument(id: String) throws {
        try db.run("DELETE FROM document WHERE id=?", [.text(id)])   // variant/location/note 级联删
    }

    // MARK: - Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md §2`）

    /// 全部 md 笔记。排序口径与 `allDocuments` 一致（手动排过的 ≥1 在后，没排过的 0 在前、按最近打开）。
    public func allMarkdownDocs() throws -> [LibMarkdownDoc] {
        try db.query("SELECT * FROM md_doc ORDER BY sort_order ASC, last_opened_at DESC").map(Self.mdDoc)
    }
    public func markdownDoc(id: String) throws -> LibMarkdownDoc? {
        try db.query("SELECT * FROM md_doc WHERE id=?", [.text(id)]).first.map(Self.mdDoc)
    }
    public func markdownDoc(relPath: String) throws -> LibMarkdownDoc? {
        try db.query("SELECT * FROM md_doc WHERE rel_path=?", [.text(relPath)]).first.map(Self.mdDoc)
    }
    /// 插入一行。`id` 由调用方给——导入时要**先分配 id 建好索引、再重写链接**（方案 §4.2），
    /// 所以这里不自己生成。`rel_path` 唯一，撞了就抛（调用方负责先避让，见 `MarkdownImport`）。
    @discardableResult
    public func addMarkdownDoc(id: String, title: String, relPath: String, group: String = "",
                        at date: Date = .now) throws -> LibMarkdownDoc {
        let ts = ISO.string(date)
        try db.run("""
        INSERT INTO md_doc(id,title,rel_path,group_name,sort_order,created_at,updated_at,last_opened_at)
        VALUES(?,?,?,?,0,?,?,?)
        """, [.text(id), .text(title), .text(relPath), .text(group), .text(ts), .text(ts), .text(ts)])
        return LibMarkdownDoc(id: id, title: title, relPath: relPath, group: group,
                              createdAt: date, updatedAt: date, lastOpenedAt: date)
    }
    /// 改标题。**只改这一行**——指向它的 `[[名字|<id>]]` 一个字都不用动（显示名由 `name(forID:)` 现查）。
    public func renameMarkdownDoc(id: String, title: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET title=?, updated_at=? WHERE id=?",
                   [.text(title), .text(ISO.string(date)), .text(id)])
    }
    /// 换文件路径（笔记在工作区内挪目录）。同样不碰任何链接。
    public func setMarkdownPath(id: String, relPath: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET rel_path=?, updated_at=? WHERE id=?",
                   [.text(relPath), .text(ISO.string(date)), .text(id)])
    }
    /// 正文存盘后打时间戳（离线镜像按它取新）。
    public func touchMarkdownDoc(id: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET updated_at=? WHERE id=?", [.text(ISO.string(date)), .text(id)])
    }
    public func updateMarkdownLastOpened(id: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET last_opened_at=? WHERE id=?", [.text(ISO.string(date)), .text(id)])
    }
    public func setMarkdownGroup(id: String, group: String) throws {
        try db.run("UPDATE md_doc SET group_name=? WHERE id=?", [.text(group), .text(id)])
    }
    public func setMarkdownSortOrder(id: String, order: Int) throws {
        try db.run("UPDATE md_doc SET sort_order=? WHERE id=?", [.int(Int64(order)), .text(id)])
    }
    /// 删行。**不删文件**——文件的去留由 `WorkspaceManager` 决定（同 `deleteLocation` 的分工）。
    public func deleteMarkdownDoc(id: String) throws {
        try db.run("DELETE FROM md_doc WHERE id=?", [.text(id)])
    }

    // MARK: - Variant / Location

    public func variant(hash: String) throws -> LibVariant? {
        try db.query("SELECT * FROM variant WHERE content_hash=?", [.text(hash)]).first.map(Self.variant)
    }
    public func variant(id: String) throws -> LibVariant? {
        try db.query("SELECT * FROM variant WHERE id=?", [.text(id)]).first.map(Self.variant)
    }
    /// 给已有文档添加一个新版本（重定位到内容不同但用户认定为同一文档的文件时用）。
    @discardableResult
    public func addVariant(documentId: String, hash: String, pageCount: Int, path: String, inWorkspace: Bool = false, isRelative: Bool = false) throws -> LibVariant {
        let now = Date.now, varId = UUID().uuidString
        try db.transaction {
            try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES(?,?,?,?,?)",
                       [.text(varId), .text(documentId), .text(hash), .int(Int64(pageCount)), .text(ISO.string(now))])
            try db.run("INSERT INTO location(id,variant_id,path,is_valid,last_validated_at,in_workspace,is_relative) VALUES(?,?,?,1,?,?,?)",
                       [.text(UUID().uuidString), .text(varId), .text(path), .text(ISO.string(now)), .int(inWorkspace ? 1 : 0), .int(isRelative ? 1 : 0)])
        }
        return LibVariant(id: varId, documentId: documentId, contentHash: hash, pageCount: pageCount, addedAt: now)
    }
    public func variants(documentId: String) throws -> [LibVariant] {
        try db.query("SELECT * FROM variant WHERE document_id=? ORDER BY added_at ASC", [.text(documentId)]).map(Self.variant)
    }
    public func locations(variantId: String) throws -> [LibLocation] {
        try db.query("SELECT * FROM location WHERE variant_id=? ORDER BY is_valid DESC", [.text(variantId)]).map(Self.location)
    }
    /// 逻辑文档的全部路径（跨版本），有效优先。用于打开时探测可用路径。
    public func locations(documentId: String) throws -> [LibLocation] {
        try db.query("""
        SELECT location.* FROM location
        JOIN variant ON location.variant_id = variant.id
        WHERE variant.document_id=? ORDER BY location.is_valid DESC
        """, [.text(documentId)]).map(Self.location)
    }
    public func setLocationValidity(id: String, isValid: Bool, at date: Date = .now) throws {
        try db.run("UPDATE location SET is_valid=?, last_validated_at=? WHERE id=?",
                   [.int(isValid ? 1 : 0), .text(ISO.string(date)), .text(id)])
    }
    /// 逻辑文档下所有「已复制进工作区」的 location（path 为工作区相对路径）。
    public func inWorkspaceLocations(documentId: String) throws -> [LibLocation] {
        try db.query("""
        SELECT location.* FROM location JOIN variant ON location.variant_id = variant.id
        WHERE variant.document_id=? AND location.in_workspace=1
        """, [.text(documentId)]).map(Self.location)
    }
    @discardableResult
    public func addLocation(variantId: String, path: String, inWorkspace: Bool, isRelative: Bool = false) throws -> LibLocation {
        let id = UUID().uuidString, now = Date.now
        try db.run("INSERT INTO location(id,variant_id,path,is_valid,last_validated_at,in_workspace,is_relative) VALUES(?,?,?,1,?,?,?)",
                   [.text(id), .text(variantId), .text(path), .text(ISO.string(now)), .int(inWorkspace ? 1 : 0), .int(isRelative ? 1 : 0)])
        return LibLocation(id: id, variantId: variantId, path: path, isValid: true, lastValidatedAt: now, inWorkspace: inWorkspace, isRelative: isRelative)
    }
    public func removeLocation(id: String) throws { try db.run("DELETE FROM location WHERE id=?", [.text(id)]) }

    /// 有没有哪条 location 记着这个路径（不分版本）。下载时挑落盘路径用：`PDFs/<哈希>.pdf` 可能已被别的版本占着
    /// （原地改过内容、关联为新版本之后，新版本的文件仍叫旧哈希的名字），照名字下下去会把新内容盖掉。
    public func locationExists(path: String) throws -> Bool {
        try db.query("SELECT 1 FROM location WHERE path=? LIMIT 1", [.text(path)]).first != nil
    }

    // MARK: - 文件原地改了内容（「关联为新版本」，2026-11-02）

    /// 按内容哈希记的三样（OCR 结果 / 扫描页对齐 / 页高）照抄一份到新哈希下，新哈希已有的不覆盖。
    /// 只在**页数没变**时由调用方调：原地加目录 / 改元数据这类改动页面本身没动，这三样照旧有效；
    /// 不抄的话新版本要重新识别（云端 OCR 再收一次费）、重新测对齐（开着对齐的书，批注会对不上页面）。
    public func copyContentCaches(from oldHash: String, to newHash: String) throws {
        guard !oldHash.isEmpty, !newHash.isEmpty, oldHash != newHash else { return }
        let p: [SQLiteDB.Value] = [.text(newHash), .text(oldHash)]
        try db.transaction {
            try db.run("""
            INSERT OR IGNORE INTO ocr_page(content_hash,page,provider,payload,lang,created_at)
            SELECT ?, page, provider, payload, lang, created_at FROM ocr_page WHERE content_hash=?
            """, p)
            try db.run("""
            INSERT OR IGNORE INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at)
            SELECT ?, enabled, page_count, payload, created_at, updated_at FROM page_align WHERE content_hash=?
            """, p)
            try db.run("""
            INSERT OR IGNORE INTO page_geom(content_hash,page_count,heights,created_at)
            SELECT ?, page_count, heights, created_at FROM page_geom WHERE content_hash=?
            """, p)
        }
    }

    /// 被新内容取代的旧版本：本机已经没有任何路径指向它、而且这篇文档还有别的版本时，删掉这一行。
    ///
    /// 为什么要删：不删的话它在服务器上照样是这篇文档的一个版本，而下载 / 网页阅读器都先取**最早**的版本，
    /// 别的设备与网页就一直拿旧文件（2026-11-02 用户报「加了目录没更新」）。删掉后同步把删除带过去，
    /// 别的设备上它连同本机的 location 一起没了，于是去下新版本。
    /// 不经回收站：这一行只有哈希 / 页数 / 时间，对应的文件本机已经被新内容盖掉了，归档也恢复不出东西；
    /// 服务器收到删除照常先归档再删。返回删了没有。
    @discardableResult
    public func deleteVariantIfUnused(id: String) throws -> Bool {
        guard let v = try variant(id: id) else { return false }
        let refs = try db.query("SELECT 1 FROM location WHERE variant_id=? LIMIT 1", [.text(id)])
        guard refs.isEmpty else { return false }
        let siblings = try db.query("SELECT 1 FROM variant WHERE document_id=? AND id<>? LIMIT 1",
                                    [.text(v.documentId), .text(id)])
        guard !siblings.isEmpty else { return false }   // 文档至少留一个版本
        try db.run("DELETE FROM variant WHERE id=?", [.text(id)])
        return true
    }

    /// 补救 2026-11-02 之前「关联为新版本」留下的旧版本（那时只挪路径、不删旧行，旧版本在本机就一条路径都不剩了）。
    /// 认法：旧版本本机没有任何路径；同一篇有一个**更晚加进来**、本机有路径的版本；两者页数相同，
    /// 或新版本的文件正是 `PDFs/<旧版本哈希>.pdf`（从服务器按哈希下下来的那份被原地改了内容）。
    /// ⚠️ 服务器工作区里「别的设备拉过来、本机还没下载」的版本也是一条路径都没有：同一篇在别的设备上「关联为同一文档」
    /// 合并过两版、旧的那版这里没下载时会被认成被取代——所以只在升级后每个工作区跑**一次**（调用方记标记），
    /// 之后的「关联为新版本」当场就删（`WorkspaceManager.rekeyLocation`），不再靠它。
    /// 页数没变的照 `copyContentCaches` 抄一份缓存。返回删了几行。
    @discardableResult
    public func dropSupersededVariants() throws -> Int {
        let rows = try db.query("""
        SELECT v.id AS old_id, v.content_hash AS old_hash, v.page_count AS old_pages,
               w.content_hash AS new_hash, w.page_count AS new_pages
        FROM variant v
        JOIN variant w ON w.document_id = v.document_id AND w.id <> v.id AND w.added_at > v.added_at
        JOIN location l ON l.variant_id = w.id
        WHERE NOT EXISTS (SELECT 1 FROM location x WHERE x.variant_id = v.id)
          AND (w.page_count = v.page_count OR (l.in_workspace = 1 AND l.path = 'PDFs/' || v.content_hash || '.pdf'))
        ORDER BY w.added_at DESC
        """)
        var n = 0
        var done = Set<String>()
        for r in rows {
            guard let id = r["old_id"] as? String, done.insert(id).inserted,
                  let oldHash = r["old_hash"] as? String, let newHash = r["new_hash"] as? String else { continue }
            if let a = r["old_pages"] as? Int64, let b = r["new_pages"] as? Int64, a == b, a > 0 {
                try copyContentCaches(from: oldHash, to: newHash)
            }
            if try deleteVariantIfUnused(id: id) { n += 1 }
        }
        return n
    }

    /// 文档的总页数跟着新版本走（换了内容、页数变了时）。
    public func setPageCount(documentId: String, pageCount: Int) throws {
        try db.run("UPDATE document SET page_count=? WHERE id=? AND page_count<>?",
                   [.int(Int64(pageCount)), .text(documentId), .int(Int64(pageCount))])
    }

    // MARK: - 导入：按 hash + 路径「找到或创建」

    /// 打开一个 PDF 时调用（已算出 hash）。返回其逻辑文档与该版本。
    /// - hash 已知 → 复用其 document/variant，并确保 path 作为 location 存在。
    /// - hash 未知 → 新建 document + variant + location。
    @discardableResult
    public func findOrCreate(hash: String, title: String, pageCount: Int, path: String, isRelative: Bool = false) throws -> (document: LibDocument, variant: LibVariant) {
        if let v = try variant(hash: hash) {
            try ensureLocation(variantId: v.id, path: path, isRelative: isRelative)
            try updateLastOpened(documentId: v.documentId)
            let doc = try document(id: v.documentId) ?? { throw SQLiteError.step("variant 指向的 document 缺失") }()
            return (doc, v)
        }
        let now = Date.now
        let docId = UUID().uuidString, varId = UUID().uuidString
        try db.transaction {
            try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at,sort_order) VALUES(?,?,?,?,?,0)",
                       [.text(docId), .text(title), .int(Int64(pageCount)), .text(ISO.string(now)), .text(ISO.string(now))])
            try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES(?,?,?,?,?)",
                       [.text(varId), .text(docId), .text(hash), .int(Int64(pageCount)), .text(ISO.string(now))])
            try db.run("INSERT INTO location(id,variant_id,path,is_valid,last_validated_at,is_relative) VALUES(?,?,?,1,?,?)",
                       [.text(UUID().uuidString), .text(varId), .text(path), .text(ISO.string(now)), .int(isRelative ? 1 : 0)])
        }
        let doc = LibDocument(id: docId, title: title, pageCount: pageCount, addedAt: now, lastOpenedAt: now, sortOrder: 0)
        let v = LibVariant(id: varId, documentId: docId, contentHash: hash, pageCount: pageCount, addedAt: now)
        return (doc, v)
    }

    /// 确保某 variant 下存在该路径的 location（去重）。
    private func ensureLocation(variantId: String, path: String, isRelative: Bool = false) throws {
        let exists = try db.query("SELECT id FROM location WHERE variant_id=? AND path=?",
                                  [.text(variantId), .text(path)]).first != nil
        if exists {
            try db.run("UPDATE location SET is_valid=1, last_validated_at=? WHERE variant_id=? AND path=?",
                       [.text(ISO.string(.now)), .text(variantId), .text(path)])
        } else {
            try db.run("INSERT INTO location(id,variant_id,path,is_valid,last_validated_at,is_relative) VALUES(?,?,?,1,?,?)",
                       [.text(UUID().uuidString), .text(variantId), .text(path), .text(ISO.string(.now)), .int(isRelative ? 1 : 0)])
        }
    }

    /// 「关联为同一文档」：把源 document 的**全部** variant 与 note 并入目标 document，再删源 document。
    /// 用于侧栏「关联到…」把 B 认定为 A 的另一版本。返回是否成功。
    @discardableResult
    public func mergeDocument(sourceId: String, intoTargetId targetId: String) throws -> Bool {
        guard sourceId != targetId,
              try document(id: sourceId) != nil, try document(id: targetId) != nil else { return false }
        try db.transaction {
            try db.run("UPDATE variant SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE note SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            // 源文档的默认图层行（行 id = 源文档 id，v29）：目标已有默认层就删掉它，否则改成目标的 id
            if try db.query("SELECT 1 FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(targetId)]).isEmpty {
                try db.run("UPDATE ink_layer SET id=? WHERE id=? COLLATE NOCASE", [.text(targetId), .text(sourceId)])
            } else {
                try db.run("DELETE FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(sourceId)])
            }
            try db.run("UPDATE ink_layer SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE scratch_pad SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE exercise SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("DELETE FROM document WHERE id=?", [.text(sourceId)])
        }
        return true
    }

    /// 「关联为同一文档」：把某 variant 挪到目标 document 名下（多 hash 合并，笔记随目标 document 共用）。
    /// 若源 document 变空则删除。返回是否成功。
    @discardableResult
    public func linkVariant(variantId: String, toDocumentId targetDocId: String) throws -> Bool {
        guard let v = try db.query("SELECT * FROM variant WHERE id=?", [.text(variantId)]).first.map(Self.variant),
              try document(id: targetDocId) != nil else { return false }
        let sourceDocId = v.documentId
        if sourceDocId == targetDocId { return true }
        try db.transaction {
            try db.run("UPDATE variant SET document_id=? WHERE id=?", [.text(targetDocId), .text(variantId)])
            let remaining = try db.query("SELECT COUNT(*) AS n FROM variant WHERE document_id=?", [.text(sourceDocId)]).first?["n"] as? Int64 ?? 0
            if remaining == 0 { try db.run("DELETE FROM document WHERE id=?", [.text(sourceDocId)]) }
        }
        return true
    }

    // MARK: - Note

    /// 整个工作区的笔记条数（笔迹一笔也算一条）。借出记录里存一份纯展示用，
    /// 让用户在源盘那端一眼看出「借走时是 3800 条」。
    public func noteCount() -> Int {
        let r = (try? db.query("SELECT COUNT(*) AS n FROM note")) ?? []
        return Int((r.first?["n"] as? Int64) ?? 0)
    }

    public func notes(documentId: String) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? ORDER BY page ASC, created_at ASC", [.text(documentId)]).map(noteRow)
    }
    /// 只取某一类。**开文档必须用它**：`note` 表混着五类（文字注解 0 / AI 会话 1 / 页内笔迹 2 /
    /// 高亮 3 / 草稿纸笔迹 4），而 `load()` 里五个 loader 各要一类——都用上面那个不带 kind 的版本，
    /// 就是把整张表连同全部 payload **读五遍**再在 Swift 里筛。
    /// 2026-09-02 实测（3506 行 / 13.9MB 的文档）：五次全表读 1090ms，换成五次窄查约 220ms。
    public func notes(documentId: String, kind: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? AND kind=? ORDER BY page ASC, created_at ASC",
                     [.text(documentId), .int(Int64(kind))]).map(noteRow)
    }
    /// 整个工作区的某一类（回顾点 kind=8 要跨文档列）。
    public func notes(kind: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE kind=? ORDER BY document_id ASC, page ASC, created_at ASC",
                     [.int(Int64(kind))]).map(noteRow)
    }
    /// 一个事务里删掉 [deleteIds]、写入 [upserts]（自建目录整份替换用：中途失败就全不改）。
    public func replaceNotes(deleteIds: [String], upserts: [LibNote]) throws {
        try db.transaction {
            for id in deleteIds { try deleteNote(id: id) }
            for n in upserts { try upsertNote(n) }
        }
    }
    /// 一批笔记的增删一个事务写（`batchWrite`：单条失败跳过、不连累别的；开不了事务就逐条写，宁可慢也不丢）。
    public func writeNotesBatch(upserts: [LibNote], deleteIds: [String]) {
        batchWrite {
            for n in upserts { try? upsertNote(n) }
            for id in deleteIds { try? deleteNote(id: id) }
        }
    }

    /// 一批逐条容错的写放进一个事务（一次落盘）。连接上已经有别的事务在进行（另一条线程 BEGIN 了、还没提交）就不另开，
    /// 逐条照写——写进它那个事务里，随它提交（`SQLiteDB.exclusiveTransaction`）。事务本身失败（提交不了）也退回逐条写。
    /// `body` 里每条都 `try?`：一条写不进不连累别的（与原来逐条提交时一样）。
    private func batchWrite(_ body: () -> Void) {
        if (try? db.exclusiveTransaction(body)) == true { return }
        body()
    }

    public func notes(documentId: String, page: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? AND page=? ORDER BY created_at ASC",
                     [.text(documentId), .int(Int64(page))]).map(noteRow)
    }
    /// 笔迹专用窄查询（kind=2 页内 / kind=4 草稿纸）：只取四列、按位置读、不走 `[String: Any]`。
    /// 排序与 `notes(documentId:kind:)` 一致（页 → 落库时间 = 绘制叠放序）。
    /// 开文档最热的一条读（`DocTabModel.loadInk`），在后台线程调；一条语句一把锁，与主线程互不干扰。
    public func inkRows(documentId: String, kind: Int) throws -> [LibInkRow] {
        try db.query("SELECT id, kind, page, payload, points, points_at IS updated_at FROM note WHERE document_id=? AND kind=? ORDER BY page ASC, created_at ASC",
                     [.text(documentId), .int(Int64(kind))]) { r in
            let row = Self.inkRow(r)
            self.remember(row.id)
            return row
        }
    }

    /// 读一行 note 并记下非规范 id（见 `storedID`）。
    private func noteRow(_ r: [String: Any]) -> LibNote {
        let n = Self.note(r)
        remember(n.id)
        return n
    }

    /// `SELECT id, kind, page, payload, points, points_at IS updated_at` 的一行（v18：第 5 列二进制点集，
    /// 第 6 列「二进制是否最新」——`IS` 让两边都是 NULL 时也为真，但那时 points 为空、不会被用）。
    private static func inkRow(_ r: SQLiteDB.Row) -> LibInkRow {
        let pts = r.blob(4)
        return LibInkRow(id: r.text(0), kind: Int(r.int64(1)), page: Int(r.int64(2)), payload: r.blob(3),
                         points: pts.isEmpty ? nil : pts, pointsValid: r.int64(5) != 0)
    }

    // MARK: 页内笔迹按页窗口装载（`INK-PAGING-PLAN.md §4`）——下面这几条都不读 payload 里的点

    /// 某页区间的页内笔迹行（kind=2），排序同上。走 `idx_note_document_page`；`kind` 在几十行里过滤。
    public func inkRows(documentId: String, kind: Int, pages: ClosedRange<Int>) throws -> [LibInkRow] {
        try db.query("""
        SELECT id, kind, page, payload, points, points_at IS updated_at FROM note
        WHERE document_id=? AND kind=? AND page BETWEEN ? AND ? ORDER BY page ASC, created_at ASC
        """, [.text(documentId), .int(Int64(kind)), .int(Int64(pages.lowerBound)), .int(Int64(pages.upperBound))]) { r in
            let row = Self.inkRow(r)
            self.remember(row.id)
            return row
        }
    }

    /// 全篇按页汇总（笔数 / 最小 y / 出现过的笔色），给检查器的按页列表。一条 GROUP BY；
    /// `json_extract` 要解每行 payload 的 JSON（几千行几十毫秒），调用方放后台。
    public func inkPageSummaries(documentId: String) throws -> [LibInkPageSummary] {
        try db.query("""
        SELECT page, COUNT(*), MIN(anchor_y), json_group_array(DISTINCT json_extract(payload, '$.color'))
        FROM note WHERE document_id=? AND kind=? GROUP BY page ORDER BY page ASC
        """, [.text(documentId), .int(Int64(2))]) { r in
            LibInkPageSummary(page: Int(r.int64(0)), count: Int(r.int64(1)), minY: r.double(2), colorsJSON: r.text(3))
        }
    }

    /// 各图层的笔数（图层面板的「删除会连带 N 笔」）。键是 payload 里的 `layerId`，统一成**大写**
    /// （Swift 写的本来就是大写 UUID，别的端写小写也归到一起）；老数据没这个键 → 空串，调用方按默认图层算。
    public func inkLayerCounts(documentId: String) throws -> [String: Int] {
        let rows = try db.query("""
        SELECT UPPER(COALESCE(json_extract(payload, '$.layerId'), '')), COUNT(*)
        FROM note WHERE document_id=? AND kind=? GROUP BY 1
        """, [.text(documentId), .int(Int64(2))]) { r in (r.text(0), Int(r.int64(1))) }
        return Dictionary(rows, uniquingKeysWith: +)
    }

    /// 删整层的笔迹（窗口外那些内存里没有、对账删不到的行）。`layerId` 传 UUID 字符串（大小写不论）；
    /// 传默认图层 id 时把没有 `layerId` 键的老行一并算进去。返回删掉的行数。
    @discardableResult
    public func deleteInkStrokes(documentId: String, layerId: String, isDefaultLayer: Bool) throws -> Int {
        let cond = isDefaultLayer
            ? "(json_extract(payload, '$.layerId') = ? COLLATE NOCASE OR json_extract(payload, '$.layerId') IS NULL)"
            : "json_extract(payload, '$.layerId') = ? COLLATE NOCASE"
        let before = try inkCount(documentId: documentId)
        try db.run("DELETE FROM note WHERE document_id=? AND kind=? AND \(cond)",
                   [.text(documentId), .int(Int64(2)), .text(layerId)])
        return before - (try inkCount(documentId: documentId))
    }

    /// 页内笔迹总数。
    public func inkCount(documentId: String) throws -> Int {
        let r = try db.query("SELECT COUNT(*) FROM note WHERE document_id=? AND kind=?",
                             [.text(documentId), .int(Int64(2))]) { Int($0.int64(0)) }
        return r.first ?? 0
    }

    /// 挂在**页面坐标**上的批注条数：文字笔记 0 / 页内笔迹 2 / 高亮 3 / 书签 5 / 图片笔记 6 + 草稿纸（锚点在页上）。
    /// 不含 AI 会话（1）与草稿纸上的笔迹（4，画布坐标）。扫描页对齐切换前提示「多少条会偏」用。
    public func pageAnchoredNoteCount(documentId: String) throws -> Int {
        let notes = try db.query("SELECT COUNT(*) FROM note WHERE document_id=? AND kind IN (0,2,3,5,6)",
                                 [.text(documentId)]) { Int($0.int64(0)) }
        let pads = try db.query("SELECT COUNT(*) FROM scratch_pad WHERE document_id=?",
                                [.text(documentId)]) { Int($0.int64(0)) }
        return (notes.first ?? 0) + (pads.first ?? 0)
    }

    /// 按 kind 数一篇文档的 note 行（删除确认框那句「2616 笔笔迹、12 条笔记…」用）。
    /// 一条 GROUP BY，不读 payload。
    public func noteKindCounts(documentId: String) throws -> [Int: Int] {
        let rows = try db.query("SELECT kind, COUNT(*) FROM note WHERE document_id=? GROUP BY kind",
                                [.text(documentId)]) { r in (Int(r.int64(0)), Int(r.int64(1))) }
        return Dictionary(rows, uniquingKeysWith: +)
    }

    /// 全篇页内笔迹的横向范围（归一化，anchor 列 = 包围盒）：画板模式页边宽度的首值
    /// （`CanvasMargin`），不必把整篇点装进内存扫一遍。没有笔迹 → nil。
    public func inkXExtent(documentId: String) throws -> (minX: Double, maxX: Double)? {
        let r = try db.query("""
        SELECT COUNT(*), MIN(anchor_x), MAX(anchor_x + anchor_w) FROM note WHERE document_id=? AND kind=?
        """, [.text(documentId), .int(Int64(2))]) { r in (Int(r.int64(0)), r.double(1), r.double(2)) }
        guard let row = r.first, row.0 > 0 else { return nil }
        return (row.1, row.2)
    }
    public func upsertNote(_ n: LibNote) throws {
        let up = ISO.string(n.updatedAt)
        try db.run("""
        INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at,points,points_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, page=excluded.page,
          anchor_x=excluded.anchor_x, anchor_y=excluded.anchor_y, anchor_w=excluded.anchor_w, anchor_h=excluded.anchor_h,
          payload=excluded.payload, updated_at=excluded.updated_at, points=excluded.points, points_at=excluded.points_at
        """, [.text(storedID(n.id)), .text(n.documentId), .int(Int64(n.kind)), .int(Int64(n.page)),
              .double(n.anchor.origin.x), .double(n.anchor.origin.y), .double(n.anchor.size.width), .double(n.anchor.size.height),
              .blob(inkPayloadForWrite(n.payload, points: n.points)), .text(ISO.string(n.createdAt)), .text(up),
              n.points.map { .blob($0) } ?? .null, n.points == nil ? .null : .text(up)])
    }

    /// 写库前的笔迹 payload（`BINARY-INK-PLAN.md §4`）：这一行带二进制 → 把 JSON 点摘成 `[]`（点只存二进制）。
    /// 所有写口（页内 / 草稿纸 / 画板）都经这里；上层照旧产出带点的完整 JSON（剪贴板等别处要用）。
    private func inkPayloadForWrite(_ payload: Data, points: Data?) -> Data {
        guard points != nil else { return payload }
        return InkPayloadFast.stripPoints(payload)?.rest ?? payload
    }
    public func deleteNote(id: String) throws { try db.run("DELETE FROM note WHERE id=?", [.text(storedID(id))]) }

    // MARK: - 笔迹图层（ink_layer，v7）

    /// 默认图层的 id（模型里的 `InkLayer.defaultID`；老笔迹 payload 没有 `layerId` 键时也归它）。
    public static let defaultInkLayerID = "00000000-0000-0000-0000-000000000001"

    /// 🔴 **默认图层在库里的行 id = 所属文档的 id**（v29，2026-11-24，`REQUIREMENTS.md §8`）。
    /// `ink_layer.id` 是全库主键，而默认图层在每篇文档里都叫 `00…01`：v28 及以前只能有一篇占着这一行，
    /// 别的文档「补建默认层」其实是改掉那篇的名字 / 颜色 / 可见性，自己仍然没有图层行，每次打开都再补一次。
    /// 模型与笔迹里照旧用 `00…01`（笔迹一个不改），换算只在这一层：读 = 行 id 等于文档 id → `00…01`，写 / 删反过来。
    /// 安卓 `LibraryStore.inkLayerRowId` 与服务器网页阅读器（`HostedWorkspace+Web`）是同一条规则。
    public static func inkLayerRowID(_ layerId: String, documentId: String) -> String {
        layerId.caseInsensitiveCompare(defaultInkLayerID) == .orderedSame ? documentId : layerId
    }
    public static func inkLayerModelID(rowId: String, documentId: String) -> String {
        rowId.caseInsensitiveCompare(documentId) == .orderedSame ? defaultInkLayerID : rowId
    }

    public func inkLayers(documentId: String) throws -> [LibInkLayer] {
        try db.query("SELECT * FROM ink_layer WHERE document_id=? ORDER BY sort_order ASC", [.text(documentId)]).map(Self.inkLayer)
            .map { l in
                remember(l.id)
                var m = l
                m.id = Self.inkLayerModelID(rowId: l.id, documentId: l.documentId)
                return m
            }
    }
    public func upsertInkLayer(_ l: LibInkLayer) throws {
        try db.run("""
        INSERT INTO ink_layer(id,document_id,name,color_key,sort_order,visible,created_at)
        VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET name=excluded.name, color_key=excluded.color_key,
          sort_order=excluded.sort_order, visible=excluded.visible
        """, [.text(storedID(Self.inkLayerRowID(l.id, documentId: l.documentId))), .text(l.documentId), .text(l.name),
              .text(l.colorKey), .int(Int64(l.sortOrder)), .int(l.visible ? 1 : 0), .text(ISO.string(l.createdAt))])
    }
    public func deleteInkLayer(id: String, documentId: String) throws {
        try db.run("DELETE FROM ink_layer WHERE id=?", [.text(storedID(Self.inkLayerRowID(id, documentId: documentId)))])
    }

    /// 把 v29 之前的老默认图层行（id 是固定的 `00…01`）改成所属文档的 id。**App 打开工作区时调**（Mac / 安卓各一份），
    /// 改动照常同步出去；服务器不调（它不在本机改用户数据，改了客户端也看不到）。主键所限这样的行至多一条。
    /// 返回改了几行（0 / 1）。
    @discardableResult
    public func normalizeDefaultInkLayers() throws -> Int {
        guard let doc = try db.query("SELECT document_id FROM ink_layer WHERE id=? COLLATE NOCASE",
                                     [.text(Self.defaultInkLayerID)]).first?["document_id"] as? String else { return 0 }
        try db.transaction {
            if try db.query("SELECT 1 FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(doc)]).isEmpty {
                try db.run("UPDATE ink_layer SET id=? WHERE id=? COLLATE NOCASE", [.text(doc), .text(Self.defaultInkLayerID)])
            } else {
                try db.run("DELETE FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(Self.defaultInkLayerID)])
            }
        }
        return 1
    }

    // MARK: - 草稿纸（scratch_pad，v8）

    public func scratchPads(documentId: String) throws -> [LibScratchPad] {
        try db.query("SELECT * FROM scratch_pad WHERE document_id=? ORDER BY created_at ASC",
                     [.text(documentId)]).map(Self.scratchPad)
            .map { p in remember(p.id); return p }
    }
    public func upsertScratchPad(_ p: LibScratchPad) throws {
        try db.run("""
        INSERT INTO scratch_pad(id,document_id,title,anchor_page,anchor_x,anchor_y,bg,pattern,show_page,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, anchor_page=excluded.anchor_page,
          anchor_x=excluded.anchor_x, anchor_y=excluded.anchor_y, bg=excluded.bg,
          pattern=excluded.pattern, show_page=excluded.show_page, updated_at=excluded.updated_at
        """, [.text(storedID(p.id)), .text(p.documentId), .text(p.title), .int(Int64(p.anchorPage)),
              .double(p.anchorX), .double(p.anchorY), .text(p.bg), .text(p.pattern),
              .int(p.showPage ? 1 : 0),
              .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }
    /// 删除一张草稿纸。**纸上的笔迹（note kind=4）不在这里删**——它们由上层的 `session.scratchStrokes`
    /// 对账机制按 id 删除（与擦除同一条路径）。这里多删一次只会和对账重复。
    public func deleteScratchPad(id: String) throws {
        try db.run("DELETE FROM scratch_pad WHERE id=?", [.text(storedID(id))])
    }

    // MARK: - 网页（web_doc / web_kv，`WEB-DOC-PLAN.md §2`）

    public func webDocs() throws -> [LibWebDoc] {
        try db.query("SELECT * FROM web_doc ORDER BY COALESCE(last_opened_at, created_at) DESC").map(Self.webDoc)
    }
    public func webDoc(id: String) throws -> LibWebDoc? {
        try db.query("SELECT * FROM web_doc WHERE id=?", [.text(id)]).map(Self.webDoc).first
    }
    public func upsertWebDoc(_ w: LibWebDoc) throws {
        try db.run("""
        INSERT INTO web_doc(id,title,entry,manifest,bytes,group_name,created_at,updated_at,last_opened_at)
        VALUES(?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, entry=excluded.entry, manifest=excluded.manifest,
          bytes=excluded.bytes, group_name=excluded.group_name, updated_at=excluded.updated_at,
          last_opened_at=excluded.last_opened_at
        """, [.text(w.id), .text(w.title), .text(w.entry), .text(w.manifest), .int(w.bytes), .text(w.groupName),
              .text(ISO.string(w.createdAt)), .text(ISO.string(w.updatedAt)),
              w.lastOpenedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只记「最近打开」（不动 `updated_at`，同画板：打开不算改动）。
    public func touchWebDocOpened(id: String, at: Date = .now) throws {
        try db.run("UPDATE web_doc SET last_opened_at=? WHERE id=?", [.text(ISO.string(at)), .text(id)])
    }
    /// 删一份网页连同它存的数据（一个事务）。归档进回收站由上层先做。
    public func deleteWebDoc(id: String) throws {
        try db.transaction {
            try db.run("DELETE FROM web_kv WHERE web_id=?", [.text(id)])
            try db.run("DELETE FROM web_doc WHERE id=?", [.text(id)])
        }
    }
    /// 全部网页清单里用到的文件哈希（清理 `Web/`、同步补文件用）。
    public func webFileHashes() throws -> Set<String> {
        var out = Set<String>()
        for m in try db.query("SELECT manifest FROM web_doc", row: { $0.text(0) }) { out.formUnion(WebAssets.hashes(m)) }
        return out
    }

    public static func webKVId(webId: String, key: String) -> String { webId + "\u{1F}" + key }

    public func webKV(webId: String) throws -> [(key: String, value: String)] {
        try db.query("SELECT key, value FROM web_kv WHERE web_id=? ORDER BY key", [.text(webId)],
                     row: { ($0.text(0), $0.text(1)) })
    }
    public func webKVValue(webId: String, key: String) throws -> String? {
        try db.query("SELECT value FROM web_kv WHERE id=?", [.text(Self.webKVId(webId: webId, key: key))],
                     row: { $0.text(0) }).first
    }
    /// 写一个键（值是 JSON 文本）。值没变就不写（不改 `updated_at`，免得同步当成改动）。
    public func setWebKV(webId: String, key: String, value: String, at: Date = .now) throws {
        let id = Self.webKVId(webId: webId, key: key)
        try db.run("""
        INSERT INTO web_kv(id,web_id,key,value,updated_at) VALUES(?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at
        WHERE web_kv.value <> excluded.value
        """, [.text(id), .text(webId), .text(key), .text(value), .text(ISO.string(at))])
    }
    public func removeWebKV(webId: String, key: String) throws {
        try db.run("DELETE FROM web_kv WHERE id=?", [.text(Self.webKVId(webId: webId, key: key))])
    }
    public func clearWebKV(webId: String) throws {
        try db.run("DELETE FROM web_kv WHERE web_id=?", [.text(webId)])
    }
    /// 一份网页存了几个键、共多少字节（上限检查用）。
    public func webKVUsage(webId: String) throws -> (count: Int, bytes: Int) {
        try db.query("SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(value AS BLOB)) + LENGTH(CAST(key AS BLOB))),0) FROM web_kv WHERE web_id=?",
                     [.text(webId)], row: { (Int($0.int64(0)), Int($0.int64(1))) }).first ?? (0, 0)
    }

    /// 把一份网页（那一行 + 它存的数据）归档。
    public func archiveWebDoc(id: String, to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveWebDoc(db, webId: id, to: path)
    }

    // MARK: - 画板笔记（board_note / board_item，v16；`BOARD-NOTE-PLAN.md §2`）

    /// 画板笔记里的图片条目 kind（同 `imageNoteKind`：引用计数的 SQL 要用）。
    public static let boardImageKind = 2

    /// 题目草稿纸（`EXERCISE-PLAN.md §29`）：一道题一张，存成画板（`board_note.id` = 题目 id），
    /// `group_name` 记这个值——不是画板笔记，列表 / 统计里都不算。
    public static let exerciseScratchGroup = "exercise"

    /// 画板笔记列表（不含题目草稿纸）。按新建时间排、新的在前：打开 / 编辑都不挪位置（用户 2026-11-20 定，所有端一致）。
    public func boards() throws -> [LibBoard] {
        try db.query("SELECT * FROM board_note WHERE group_name <> ? ORDER BY created_at DESC, id",
                     [.text(Self.exerciseScratchGroup)]).map(Self.board)
    }
    public func board(id: String) throws -> LibBoard? {
        try db.query("SELECT * FROM board_note WHERE id=?", [.text(id)]).map(Self.board).first
    }
    public func upsertBoard(_ b: LibBoard) throws {
        try db.run("""
        INSERT INTO board_note(id,title,bg,pattern,group_name,created_at,updated_at,viewport_x,viewport_y,viewport_zoom,last_opened_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, bg=excluded.bg, pattern=excluded.pattern,
          group_name=excluded.group_name, updated_at=excluded.updated_at, last_opened_at=excluded.last_opened_at
        """, [.text(b.id), .text(b.title), .text(b.bg), .text(b.pattern), .text(b.groupName),
              .text(ISO.string(b.createdAt)), .text(ISO.string(b.updatedAt)),
              .double(b.viewportX), .double(b.viewportY), .double(b.viewportZoom),
              b.lastOpenedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只记「最近打开」（不动 `updated_at`——打开不算改动，否则离线镜像会把没改过的画板当成改过）。
    public func touchBoardOpened(id: String, at: Date = .now) throws {
        try db.run("UPDATE board_note SET last_opened_at=? WHERE id=?", [.text(ISO.string(at)), .text(id)])
    }
    /// 只记视口（离开时的原点 + 缩放，`BOARD-NOTE-PLAN.md`「记住上次滚动位置」）：同上，不动 `updated_at`，
    /// 单纯挪动视口不算内容修改，否则离线镜像/协作会把只是看了看的画板判成「改过」。
    public func saveBoardViewport(id: String, x: Double, y: Double, zoom: Double) throws {
        try db.run("UPDATE board_note SET viewport_x=?, viewport_y=?, viewport_zoom=? WHERE id=?",
                   [.double(x), .double(y), .double(zoom), .text(id)])
    }
    /// 删一篇画板笔记，连同上面的全部条目（外键 CASCADE）。归档进回收站由上层先做。
    public func deleteBoard(id: String) throws {
        try db.run("DELETE FROM board_note WHERE id=?", [.text(id)])
    }
    public func boardItems(boardId: String) throws -> [LibBoardItem] {
        try db.query("SELECT * FROM board_item WHERE board_id=? ORDER BY created_at ASC",
                     [.text(boardId)]).map(Self.boardItem)
    }
    public func boardItemCounts() throws -> [String: Int] {
        let rows = try db.query("SELECT board_id, COUNT(*) FROM board_item GROUP BY board_id") { r in
            (r.text(0), Int(r.int64(1)))
        }
        return Dictionary(rows, uniquingKeysWith: +)
    }
    public func upsertBoardItem(_ i: LibBoardItem) throws {
        let up = ISO.string(i.updatedAt)
        try db.run("""
        INSERT INTO board_item(id,board_id,kind,x,y,w,h,payload,created_at,updated_at,points,points_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, x=excluded.x, y=excluded.y, w=excluded.w, h=excluded.h,
          payload=excluded.payload, updated_at=excluded.updated_at, points=excluded.points, points_at=excluded.points_at
        """, [.text(i.id), .text(i.boardId), .int(Int64(i.kind)),
              .double(i.rect.origin.x), .double(i.rect.origin.y), .double(i.rect.width), .double(i.rect.height),
              .blob(inkPayloadForWrite(i.payload, points: i.points)), .text(ISO.string(i.createdAt)), .text(up),
              i.points.map { .blob($0) } ?? .null, i.points == nil ? .null : .text(up)])
    }
    public func deleteBoardItem(id: String) throws { try db.run("DELETE FROM board_item WHERE id=?", [.text(id)]) }

    /// 一批画板条目的增删一个事务写（同 `writeNotesBatch`）。
    public func writeBoardItemsBatch(upserts: [LibBoardItem], deleteIds: [String]) {
        batchWrite {
            for i in upserts { try? upsertBoardItem(i) }
            for id in deleteIds { try? deleteBoardItem(id: id) }
        }
    }

    // MARK: - 笔迹点集二进制（v18，`BINARY-INK-PLAN.md`）

    /// 装笔迹的两张表与各自的笔迹 kind
    private static let inkTables: [(table: String, kinds: String)] = [("note", "2,4"), ("board_item", "1")]

    /// 打开工作区时的整理（§5，用户 2026-09-26 定：**默认就清掉 JSON 点，不要兼容模式、不要备份**）：
    /// 找出「二进制缺失 / 过期，或 payload 里还带 JSON 点」的笔迹行，一行一次写好——
    ///  · 二进制有效（`points_at == updated_at`）→ 以二进制为准，只摘 JSON 点；
    ///  · 否则以 JSON 点为准（旧版 App 写的 / 改过的 / v17 的老行）→ 编成二进制，同时摘 JSON 点。
    /// `updated_at` 不动（`points_at` 仍等于它）；payload 变了，离线镜像两边各自整理完字节相同。
    /// 按 id 翻页（解不出点的行不会让它原地打转），每批一个事务；写时再核一次 `updated_at`
    /// （批与批之间主线程改过这一行就跳过，下次打开再整理）。后台线程调，返回整理了几行。
    /// `jsonPoints` = 从 payload 读 JSON 点（App 层传带 `JSONDecoder` 兜底的那版，默认只用字节快读——存储层不依赖 App 层）。
    @discardableResult
    public func compactInkPoints(batch: Int = 400,
                          jsonPoints: (Data) -> [SIMD3<Float>]? = { InkPayloadFast.splitPoints($0)?.points }) -> Int {
        var total = 0
        for (table, kinds) in Self.inkTables {
            var after = ""
            while true {
                // LIKE 在 BLOB 上按文本比；`[` 不是 LIKE 的通配符。两端写 JSON 都是紧凑形态（`"points":[[`）
                let rows = (try? db.query("""
                SELECT id, payload, updated_at, points, points_at IS updated_at FROM \(table)
                WHERE kind IN (\(kinds)) AND id > ?
                  AND (points IS NULL OR points_at IS NOT updated_at OR payload LIKE '%"points":[[%')
                ORDER BY id LIMIT ?
                """, [.text(after), .int(Int64(batch))]) { r -> (String, Data, String, Data, Bool) in
                    (r.text(0), r.blob(1), r.text(2), r.blob(3), r.int64(4) != 0)
                }) ?? []
                guard let last = rows.last else { break }
                after = last.0
                let fills = rows.compactMap { row -> (id: String, blob: Data, payload: Data, up: String)? in
                    let (id, payload, up, blob, valid) = row
                    if valid, !blob.isEmpty, InkPointsBlob.decode(blob) != nil {
                        guard let s = InkPayloadFast.stripPoints(payload), s.hadPoints else { return nil }
                        return (id, blob, s.rest, up)
                    }
                    guard let pts = jsonPoints(payload), !pts.isEmpty else { return nil }
                    return (id, InkPointsBlob.encode(pts), InkPayloadFast.stripPoints(payload)?.rest ?? payload, up)
                }
                guard !fills.isEmpty else { continue }
                do {
                    try db.transaction {
                        for f in fills {
                            try db.run("""
                            UPDATE \(table) SET points=?, points_at=updated_at, payload=? WHERE id=? AND updated_at=?
                            """, [.blob(f.blob), .blob(f.payload), .text(f.id), .text(f.up)])
                        }
                    }
                    total += fills.count
                } catch {
                    NSLog("[InkBlob] 整理 \(table) 一批失败：\(error)")
                    break
                }
            }
        }
        return total
    }

    // 分页画板的页（board_page，v17；`BOARD-NOTE-PLAN.md §9`）
    public func boardPages(boardId: String) throws -> [LibBoardPage] {
        try db.query("SELECT * FROM board_page WHERE board_id=? ORDER BY sort_key ASC, created_at ASC",
                     [.text(boardId)]).map(Self.boardPage)
    }
    public func upsertBoardPage(_ p: LibBoardPage) throws {
        try db.run("""
        INSERT INTO board_page(id,board_id,sort_key,width,height,template,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET sort_key=excluded.sort_key, width=excluded.width, height=excluded.height,
          template=excluded.template, updated_at=excluded.updated_at
        """, [.text(p.id), .text(p.boardId), .double(p.sortKey), .double(p.width), .double(p.height),
              .text(p.template), .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }
    public func deleteBoardPage(id: String) throws { try db.run("DELETE FROM board_page WHERE id=?", [.text(id)]) }

    // MARK: - 图片本体（image，v13；`IMAGE-NOTE-PLAN.md §2~3`）

    /// 图片笔记的 note kind。定义在 Store 层而不是 App 层：引用计数是 SQL 算的，这个数字 DAO 自己要用。
    public static let imageNoteKind = 6
    /// 待删除多久后真删（秒）：30 天。
    public static let imagePurgeAfter: TimeInterval = 30 * 86_400

    public func images() throws -> [LibImage] {
        try db.query("SELECT * FROM image ORDER BY created_at ASC").map(Self.image)
    }
    public func image(sha256: String) throws -> LibImage? {
        try db.query("SELECT * FROM image WHERE sha256=?", [.text(sha256)]).map(Self.image).first
    }
    /// 登记一张图（已存在则不动——同图只有一行，`orphaned_at` 由对账管）。
    public func insertImageIfAbsent(_ im: LibImage) throws {
        try db.run("""
        INSERT OR IGNORE INTO image(sha256,ext,width,height,bytes,created_at,orphaned_at) VALUES(?,?,?,?,?,?,?)
        """, [.text(im.sha256), .text(im.ext), .int(Int64(im.width)), .int(Int64(im.height)),
              .int(Int64(im.bytes)), .text(ISO.string(im.createdAt)),
              im.orphanedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只删行。**文件由调用方删**（`ImageAssets.remove`）——DAO 不碰文件系统，spike 才能只测库。
    public func deleteImage(sha256: String) throws {
        try db.run("DELETE FROM image WHERE sha256=?", [.text(sha256)])
    }

    /// 每张图当前被引用几次（**数出来的**：`note` kind=6 + `board_item` kind=2 的 payload `image` 键）。
    /// 没被引用的图不在结果里。图片条目几十条顶天，`json_extract` 这点开销可忽略。
    /// 🔴 画板上的图（v16）必须一起数，否则会被当成没人用、30 天后删掉（`BOARD-NOTE-PLAN.md §2.3`）。
    public func imageRefCounts() throws -> [String: Int] {
        var out: [String: Int] = [:]
        for (sha, n) in try db.query("""
        SELECT img, COUNT(*) FROM (
          SELECT json_extract(payload, '$.image') AS img FROM note WHERE kind=?
          UNION ALL
          SELECT json_extract(payload, '$.image') AS img FROM board_item WHERE kind=?
        ) GROUP BY img
        """, [.int(Int64(Self.imageNoteKind)), .int(Int64(Self.boardImageKind))],
             row: { r in (r.text(0), Int(r.int64(1))) }) where !sha.isEmpty {
            out[sha] = n
        }
        return out
    }
    public func imageRefCount(sha256: String) throws -> Int {
        let r = try db.query("""
        SELECT (SELECT COUNT(*) FROM note WHERE kind=? AND json_extract(payload, '$.image')=?)
             + (SELECT COUNT(*) FROM board_item WHERE kind=? AND json_extract(payload, '$.image')=?)
        """, [.int(Int64(Self.imageNoteKind)), .text(sha256),
              .int(Int64(Self.boardImageKind)), .text(sha256)]) { r in Int(r.int64(0)) }
        return r.first ?? 0
    }

    /// 对账 `orphaned_at`（方案 §3 规则 1）：有引用 → 清空；无引用且此前为空 → 记下 `now`。
    /// **已经非空的不重置**——否则「删了又恢复又删」把 30 天越拖越长。返回状态**变了**的 sha 列表。
    /// `only` 非 nil 时只对账那几张（删一条笔记后只需要看它指向的那一张）。
    @discardableResult
    public func reconcileImageOrphans(now: Date = .now, only: Set<String>? = nil) throws -> [String] {
        let refs = try imageRefCounts()
        var changed: [String] = []
        for im in try images() {
            if let only, !only.contains(im.sha256) { continue }
            let referenced = (refs[im.sha256] ?? 0) > 0
            if referenced, im.orphanedAt != nil {
                try db.run("UPDATE image SET orphaned_at=NULL WHERE sha256=?", [.text(im.sha256)])
                changed.append(im.sha256)
            } else if !referenced, im.orphanedAt == nil {
                try db.run("UPDATE image SET orphaned_at=? WHERE sha256=?", [.text(ISO.string(now)), .text(im.sha256)])
                changed.append(im.sha256)
            }
        }
        return changed
    }

    /// 待删除且已到期的图（`orphaned_at < before`）。调用方删文件 + `deleteImage`。
    /// `before` 传「现在」= 立即清理全部待删除；传「现在 − 30 天」= 常规到期清理。
    public func purgeableImages(before: Date) throws -> [LibImage] {
        try db.query("SELECT * FROM image WHERE orphaned_at IS NOT NULL AND orphaned_at < ?",
                     [.text(ISO.string(before))]).map(Self.image)
    }

    /// 设置页那一行要的数：总数 / 待删除数 / 总字节。
    public func imageStats() -> (total: Int, orphaned: Int, bytes: Int64) {
        let r = (try? db.query("""
        SELECT COUNT(*), SUM(orphaned_at IS NOT NULL), COALESCE(SUM(bytes), 0) FROM image
        """) { r in (Int(r.int64(0)), Int(r.int64(1)), r.int64(2)) }) ?? []
        return r.first ?? (0, 0, 0)
    }

    // MARK: - 习题（exercise / exercise_attempt，v20；`EXERCISE-PLAN.md §2`）

    /// 习题，按「文档 → 页 → 页内先后」排（练习顺序）。`documentId` nil = 整个工作区。
    public func exercises(documentId: String? = nil) throws -> [LibExercise] {
        if let documentId {
            return try db.query("SELECT * FROM exercise WHERE document_id=? ORDER BY page, seq, created_at",
                                [.text(documentId)]).map(Self.exercise)
        }
        return try db.query("SELECT * FROM exercise ORDER BY document_id, page, seq, created_at").map(Self.exercise)
    }
    public func exercise(id: String) throws -> LibExercise? {
        try db.query("SELECT * FROM exercise WHERE id=?", [.text(id)]).map(Self.exercise).first
    }
    /// 同一篇文档同一页的习题（导入去重时拿来比，`EXERCISE-PLAN.md §2.1`）。`page` nil = 不知道页的那些。
    public func exercises(documentId: String, page: Int?) throws -> [LibExercise] {
        if let page {
            return try db.query("SELECT * FROM exercise WHERE document_id=? AND page=?",
                                [.text(documentId), .int(Int64(page))]).map(Self.exercise)
        }
        return try db.query("SELECT * FROM exercise WHERE document_id=? AND page IS NULL",
                            [.text(documentId)]).map(Self.exercise)
    }
    /// 不关联 PDF 的题（`document_id` 为空，`EXERCISE-PLAN.md §33`），按页内先后排。
    public func looseExercises() throws -> [LibExercise] {
        try db.query("SELECT * FROM exercise WHERE document_id IS NULL ORDER BY seq, created_at").map(Self.exercise)
    }
    /// 不关联 PDF 的题在侧栏的数里记在这个「文档 id」底下（= App 层 `ExerciseScope.looseId`，§33）。
    public static let looseExerciseOwner = "-"
    /// 写一道题的**内容**。已存在（同 id）时只覆盖内容列，`starred` / `wrong` / `note` / `marks` / `created_at` 一个不动——
    /// 那是用户状态，Agent 重导题目不能把收藏、错题本和笔记冲掉（笔记另走 `setExerciseNote`）。
    /// 章节也在这里写（它是题的归属，不是用户状态；要不要沿用旧值由上层定，见 `WorkspaceManager.importExercises`）。
    public func upsertExercise(_ e: LibExercise) throws {
        try db.run("""
        INSERT INTO exercise(id,document_id,page,seq,kind,number,section,payload,starred,wrong,source,created_at,updated_at,chapter,note,tags,marks)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, page=excluded.page, seq=excluded.seq,
          kind=excluded.kind, number=excluded.number, section=excluded.section, payload=excluded.payload,
          source=excluded.source, updated_at=excluded.updated_at, chapter=excluded.chapter, tags=excluded.tags
        """, [.text(e.id), e.documentId.map { .text($0) } ?? .null, e.page.map { .int(Int64($0)) } ?? .null,
              .int(Int64(e.seq)), .int(Int64(e.kind)), .text(e.number), .text(e.section), .blob(e.payload),
              .int(e.starred ? 1 : 0), .int(e.wrong ? 1 : 0), .text(e.source),
              .text(ISO.string(e.createdAt)), .text(ISO.string(e.updatedAt)), .text(Self.chapterText(e.chapter)),
              .text(e.note), .text(Self.chapterText(e.tags)), .text(e.marks)])
    }

    /// 章节路径 ↔ 库里那一列（JSON 字符串数组；空路径存空串，便于 `chapter=''` 直接筛）。
    public static func chapterText(_ path: [String]) -> String {
        guard !path.isEmpty, let d = try? JSONSerialization.data(withJSONObject: path, options: [.withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }
    public static func chapterPath(_ text: String) -> [String] {
        guard !text.isEmpty, let d = text.data(using: .utf8),
              let a = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return a
    }

    /// 改几道题的章节（列表右键「设置章节…」）。
    public func setExerciseChapter(ids: [String], _ path: [String], at: Date = .now) throws {
        try db.transaction {
            for id in ids {
                try db.run("UPDATE exercise SET chapter=?, updated_at=? WHERE id=?",
                           [.text(Self.chapterText(path)), .text(ISO.string(at)), .text(id)])
            }
        }
    }

    /// 不关联 PDF 的题记在 `looseExerciseOwner` 底下（§33）。
    /// 每篇文档每个章节几道题、最早在第几页、几道在错题本里、几道收藏了（侧栏的章节树用：数 + 排序；一条 GROUP BY，不读 payload）。
    /// 没页码的题不参与「最早」（全没页码 → `Int.max`）。
    public func exerciseChapterCounts() throws -> [(documentId: String, chapter: [String], count: Int, firstPage: Int, wrong: Int,
                                             starred: Int)] {
        try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), chapter, COUNT(*), MIN(page), SUM(wrong), SUM(starred)
        FROM exercise GROUP BY document_id, chapter
        """, row: { r in (r.text(0), Self.chapterPath(r.text(1)), Int(r.int64(2)), r.isNull(3) ? Int.max : Int(r.int64(3)),
                          Int(r.int64(4)), Int(r.int64(5))) })
    }
    /// 每篇文档每个章节**做过**的题数，以及其中收藏了的几道（侧栏习题行尾「已做 / 共」用，`EXERCISE-PLAN.md §16`）。
    /// 「做过」= 至少一次作答（含书上的作答），同「只看没做过」的标准。一条 GROUP BY，不读 payload。
    public func exerciseDoneCounts() throws -> [(documentId: String, chapter: [String], done: Int, starred: Int)] {
        try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), chapter, COUNT(*), SUM(starred) FROM exercise e
        WHERE EXISTS (SELECT 1 FROM exercise_attempt a WHERE a.exercise_id = e.id)
        GROUP BY document_id, chapter
        """, row: { r in (r.text(0), Self.chapterPath(r.text(1)), Int(r.int64(2)), Int(r.int64(3))) })
    }
    /// 一批题一个事务（MCP `import_exercises` 一次几十道，中途出错整批不落）。
    public func upsertExercises(_ rows: [LibExercise]) throws {
        try db.transaction { for e in rows { try upsertExercise(e) } }
    }
    /// 侧栏要的几个数：总数 / 错题本 / 收藏 / 每篇文档几道（一条 GROUP BY；不关联 PDF 的题记在 `looseExerciseOwner` 底下）。
    public func exerciseCounts() throws -> (total: Int, wrong: Int, starred: Int, byDocument: [String: Int]) {
        var total = 0, wrong = 0, starred = 0
        var byDoc: [String: Int] = [:]
        for (doc, n, w, s) in try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), COUNT(*), SUM(wrong), SUM(starred)
        FROM exercise GROUP BY document_id
        """, row: { r in (r.text(0), Int(r.int64(1)), Int(r.int64(2)), Int(r.int64(3))) }) {
            total += n; wrong += w; starred += s
            byDoc[doc] = n
        }
        return (total, wrong, starred, byDoc)
    }
    public func setExerciseStarred(id: String, _ on: Bool, at: Date = .now) throws {
        try db.run("UPDATE exercise SET starred=?, updated_at=? WHERE id=?",
                   [.int(on ? 1 : 0), .text(ISO.string(at)), .text(id)])
    }
    public func setExerciseWrong(id: String, _ on: Bool, at: Date = .now) throws {
        try db.run("UPDATE exercise SET wrong=?, updated_at=? WHERE id=?",
                   [.int(on ? 1 : 0), .text(ISO.string(at)), .text(id)])
    }
    /// 题目标签（v24）：整组替换。改 `updated_at`，离线镜像按它取新。
    public func setExerciseTags(id: String, _ tags: [String], at: Date = .now) throws {
        try db.run("UPDATE exercise SET tags=?, updated_at=? WHERE id=?",
                   [.text(Self.chapterText(tags)), .text(ISO.string(at)), .text(id)])
    }
    /// 一批题的标签一个事务。
    public func setExercisesTags(_ list: [(id: String, tags: [String])], at: Date = .now) throws {
        try db.transaction { for c in list { try setExerciseTags(id: c.id, c.tags, at: at) } }
    }
    /// 题目上的高亮（v27，`EXERCISE-PLAN.md §32`）：JSON 数组，空串 = 没有。改 `updated_at`，离线镜像按它取新。
    public func setExerciseMarks(id: String, _ marks: String, at: Date = .now) throws {
        try db.run("UPDATE exercise SET marks=?, updated_at=? WHERE id=?",
                   [.text(marks), .text(ISO.string(at)), .text(id)])
    }
    /// 题目笔记（v22，`EXERCISE-PLAN.md §12`）：空串 = 删掉笔记。改 `updated_at`，离线镜像按它取新。
    public func setExerciseNote(id: String, _ note: String, at: Date = .now) throws {
        try db.run("UPDATE exercise SET note=?, updated_at=? WHERE id=?",
                   [.text(note), .text(ISO.string(at)), .text(id)])
    }
    /// 删几道题（作答记录随外键级联删掉）。归档进回收站由上层先做。
    public func deleteExercises(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        try db.run("DELETE FROM exercise WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    /// 记一次作答；答错（`correct == false`）时同一个事务里把题放进错题本（`EXERCISE-PLAN.md` 拍板 ③：
    /// 答错进、只能手动出，所以答对**不**动 `wrong`）。
    public func recordExerciseAttempt(_ a: LibExerciseAttempt) throws {
        try db.transaction { try insertAttempt(a) }
    }

    /// 一批书上的作答（`source = mark`）一个事务。每道题至多一条：先删这道题旧的那条再写，重导不会越记越多。
    public func recordMarkedAttempts(_ list: [LibExerciseAttempt]) throws {
        try db.transaction { for a in list { try insertAttempt(a) } }
    }

    /// 撤掉一道题书上的作答（`update_exercises` 给 `user_answer: ""`）。错题本不跟着动（只能手动出）。
    public func deleteMarkedAttempt(exerciseId: String) throws {
        try db.run("DELETE FROM exercise_attempt WHERE exercise_id=? AND source=?",
                   [.text(exerciseId), .text(LibExerciseAttempt.markSource)])
    }

    /// 不开事务（调用方包）。书上的作答先删旧的；答错同时进错题本。
    private func insertAttempt(_ a: LibExerciseAttempt) throws {
        if a.source == LibExerciseAttempt.markSource { try deleteMarkedAttempt(exerciseId: a.exerciseId) }
        try db.run("""
        INSERT INTO exercise_attempt(id,exercise_id,answer,correct,elapsed_ms,created_at,source,ink,judged_by,feedback)
        VALUES(?,?,?,?,?,?,?,?,?,?)
        """, [.text(a.id), .text(a.exerciseId), .text(a.answer),
              a.correct.map { .int($0 ? 1 : 0) } ?? .null, .int(Int64(a.elapsedMs)), .text(ISO.string(a.createdAt)),
              .text(a.source), a.ink.map { .blob($0) } ?? .null, .text(a.judgedBy), .text(a.feedback)])
        if a.correct == false { try markWrong(a.exerciseId) }
    }

    /// 放进错题本（已在里面就不动，`updated_at` 也不改）。不开事务。
    private func markWrong(_ exerciseId: String) throws {
        try db.run("UPDATE exercise SET wrong=1, updated_at=? WHERE id=? AND wrong=0",
                   [.text(ISO.string(.now)), .text(exerciseId)])
    }

    /// 判一次作答（自己判 / Agent 判，`EXERCISE-PLAN.md §11.3`）：同一次作答只留一个结论，后判的覆盖前面的。
    /// `feedback` nil = 评语不动（自己判时保留 Agent 原来写的）；判错的同一个事务进错题本（判对不移出，拍板 ③）。
    /// 返回那次作答所属的题；没有这一条 → nil。
    @discardableResult
    public func judgeExerciseAttempt(id: String, correct: Bool, by: String, feedback: String? = nil) throws -> String? {
        var exerciseId: String?
        try db.transaction {
            guard let a = try exerciseAttempt(id: id) else { return }
            exerciseId = a.exerciseId
            if let feedback {
                try db.run("UPDATE exercise_attempt SET correct=?, judged_by=?, feedback=? WHERE id=?",
                           [.int(correct ? 1 : 0), .text(by), .text(feedback), .text(id)])
            } else {
                try db.run("UPDATE exercise_attempt SET correct=?, judged_by=? WHERE id=?",
                           [.int(correct ? 1 : 0), .text(by), .text(id)])
            }
            if !correct { try markWrong(a.exerciseId) }
        }
        return exerciseId
    }

    public func exerciseAttempt(id: String) throws -> LibExerciseAttempt? {
        try db.query("SELECT * FROM exercise_attempt WHERE id=?", [.text(id)]).map(Self.exerciseAttempt).first
    }

    public func exerciseAttempts(ids: [String]) throws -> [LibExerciseAttempt] {
        guard !ids.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        return try db.query("SELECT * FROM exercise_attempt WHERE id IN (\(marks))", ids.map { .text($0) })
            .map(Self.exerciseAttempt)
    }

    /// 作答一览（MCP `list_exercise_attempts`）：新的在前。`exerciseIds` / `documentId` 只给一个（都不给 = 整个工作区）；
    /// `ungradedOnly` = 只要填空 / 主观题里还没判的（选择题没答案时也是 NULL，但那种 Agent 判不了，不列）。
    /// `prefix` 非空 = 只要 id 以它开头的（按 8 位前缀认一条）。返回这一页 + 一共几条。
    public func exerciseAttemptPage(exerciseIds: [String]? = nil, documentId: String? = nil, ungradedOnly: Bool = false,
                             prefix: String? = nil, offset: Int = 0, limit: Int = 50) throws -> (rows: [LibExerciseAttempt], total: Int) {
        var conds: [String] = []
        var args: [SQLiteDB.Value] = []
        if let ids = exerciseIds {
            guard !ids.isEmpty else { return ([], 0) }
            conds.append("a.exercise_id IN (\(Array(repeating: "?", count: ids.count).joined(separator: ",")))")
            args += ids.map { .text($0) }
        } else if let documentId {
            conds.append("e.document_id=?")
            args.append(.text(documentId))
        }
        if ungradedOnly { conds.append("a.correct IS NULL AND e.kind IN (3,4)") }
        if let prefix, !prefix.isEmpty {
            conds.append("UPPER(a.id) LIKE ?")
            args.append(.text(prefix.uppercased() + "%"))
        }
        let whereSQL = conds.isEmpty ? "" : " WHERE " + conds.joined(separator: " AND ")
        let from = " FROM exercise_attempt a JOIN exercise e ON e.id = a.exercise_id" + whereSQL
        let total = try db.query("SELECT COUNT(*)" + from, args) { r in Int(r.int64(0)) }.first ?? 0
        let rows = try db.query("SELECT a.*" + from + " ORDER BY a.created_at DESC LIMIT ? OFFSET ?",
                                args + [.int(Int64(limit)), .int(Int64(offset))]).map(Self.exerciseAttempt)
        return (rows, total)
    }

    /// 答案补上 / 改了之后把这道题的作答**全部重判**（`judge` 拿作答串给出对错，nil = 仍没法判）。
    /// 重判出错的那道题进错题本；重判成对的**不**移出（拍板 ③：只能手动出）。返回改了几条。
    /// 自己判 / Agent 判过的（`judged_by` 非空）**不重判**：那是人或 Agent 对着参考答案下的结论，程序算不出来。
    @discardableResult
    public func rejudgeExerciseAttempts(exerciseId: String, judge: (String) -> Bool?) throws -> Int {
        var changed = 0
        try db.transaction {
            var anyWrong = false
            for a in try exerciseAttempts(exerciseId: exerciseId) where a.judgedBy.isEmpty {
                let c = judge(a.answer)
                if c == false { anyWrong = true }
                guard c != a.correct else { continue }
                try db.run("UPDATE exercise_attempt SET correct=? WHERE id=?",
                           [c.map { .int($0 ? 1 : 0) } ?? .null, .text(a.id)])
                changed += 1
            }
            if anyWrong {
                try db.run("UPDATE exercise SET wrong=1, updated_at=? WHERE id=? AND wrong=0",
                           [.text(ISO.string(.now)), .text(exerciseId)])
            }
        }
        return changed
    }

    public func exerciseAttempts(exerciseId: String) throws -> [LibExerciseAttempt] {
        try db.query("SELECT * FROM exercise_attempt WHERE exercise_id=? ORDER BY created_at",
                     [.text(exerciseId)]).map(Self.exerciseAttempt)
    }
    /// 每道做过的题的作答统计（一条 GROUP BY + 一条取最近一次 + 一条取书上的作答）。没做过的题不在结果里。
    public func exerciseAttemptStats() throws -> [String: ExerciseAttemptStats] {
        var out: [String: ExerciseAttemptStats] = [:]
        for (id, n, ok, bad, open) in try db.query("""
        SELECT exercise_id, COUNT(*), SUM(correct=1), SUM(correct=0), SUM(correct IS NULL) FROM exercise_attempt GROUP BY exercise_id
        """, row: { r in (r.text(0), Int(r.int64(1)), Int(r.int64(2)), Int(r.int64(3)), Int(r.int64(4))) }) {
            out[id] = ExerciseAttemptStats(attempts: n, correct: ok, wrong: bad, ungraded: open)
        }
        for (id, ans, c, aid, by) in try db.query(
            "SELECT exercise_id, answer, correct, id, judged_by FROM exercise_attempt WHERE source=?",
            [.text(LibExerciseAttempt.markSource)],
            row: { r -> (String, String, Int64?, String, String) in
                (r.text(0), r.text(1), r.isNull(2) ? nil : r.int64(2), r.text(3), r.text(4))
            }) {
            out[id]?.markedAnswer = ans
            out[id]?.markedCorrect = c.map { $0 != 0 }
            out[id]?.markedId = aid
            out[id]?.markedJudgedBy = by
        }
        // 最近一次：同一道题按 created_at 取最大那行（ISO 毫秒串，字典序 = 时间序）
        for (id, last) in try db.query("""
        SELECT a.exercise_id, a.correct FROM exercise_attempt a
        JOIN (SELECT exercise_id, MAX(created_at) AS t FROM exercise_attempt GROUP BY exercise_id) m
          ON a.exercise_id = m.exercise_id AND a.created_at = m.t
        """, row: { r -> (String, Int64?) in (r.text(0), r.isNull(1) ? nil : r.int64(1)) }) {
            out[id]?.lastCorrect = last.map { $0 != 0 }
        }
        // App 里练的最近一次（书上那条除外）：练习页「上次作答」
        let mark = SQLiteDB.Value.text(LibExerciseAttempt.markSource)
        for (id, ans, at, aid, c, by) in try db.query("""
        SELECT a.exercise_id, a.answer, a.created_at, a.id, a.correct, a.judged_by FROM exercise_attempt a
        JOIN (SELECT exercise_id, MAX(created_at) AS t FROM exercise_attempt WHERE source<>? GROUP BY exercise_id) m
          ON a.exercise_id = m.exercise_id AND a.created_at = m.t AND a.source<>?
        """, [mark, mark], row: { r -> (String, String, String, String, Int64?, String) in
            (r.text(0), r.text(1), r.text(2), r.text(3), r.isNull(4) ? nil : r.int64(4), r.text(5))
        }) {
            out[id]?.lastAnswer = ans
            out[id]?.lastAt = ISO.date(at)
            out[id]?.lastId = aid
            out[id]?.lastPracticedCorrect = c.map { $0 != 0 }
            out[id]?.lastJudgedBy = by
        }
        return out
    }

    // MARK: - Agent 上下文（agent_context，v23；`ACP-AGENT-PLAN.md §12`）

    /// 全部上下文，最近改过的在前。
    public func agentContexts() throws -> [LibAgentContext] {
        try db.query("SELECT * FROM agent_context ORDER BY updated_at DESC, created_at DESC").map(Self.agentContext)
    }
    public func agentContext(id: String) throws -> LibAgentContext? {
        try db.query("SELECT * FROM agent_context WHERE id=?", [.text(id)]).map(Self.agentContext).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给（改标题 / 改摘要都要换，离线镜像按它取新）。
    public func upsertAgentContext(_ c: LibAgentContext) throws {
        try db.run("""
        INSERT INTO agent_context(id, title, summary, agent, session_id, created_at, updated_at)
        VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, summary=excluded.summary, agent=excluded.agent,
          session_id=excluded.session_id, updated_at=excluded.updated_at
        """, [.text(c.id), .text(c.title), .text(c.summary), .text(c.agent), .text(c.sessionId),
              .text(ISO.string(c.createdAt)), .text(ISO.string(c.updatedAt))])
    }
    /// 删几份。归档进回收站由上层先做（红线⑪）。
    public func deleteAgentContexts(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        try db.run("DELETE FROM agent_context WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    // MARK: - Agent 记忆（agent_memory，v25；`ACP-AGENT-PLAN.md §21`）

    /// 全部记忆，最近改过的在前。
    public func agentMemories() throws -> [LibAgentMemory] {
        try db.query("SELECT * FROM agent_memory ORDER BY updated_at DESC, created_at DESC").map(Self.agentMemory)
    }
    public func agentMemory(id: String) throws -> LibAgentMemory? {
        try db.query("SELECT * FROM agent_memory WHERE id=?", [.text(id)]).map(Self.agentMemory).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给（离线镜像按它取新）。
    public func upsertAgentMemory(_ m: LibAgentMemory) throws {
        try db.run("""
        INSERT INTO agent_memory(id, content, agent, created_at, updated_at) VALUES(?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET content=excluded.content, agent=excluded.agent, updated_at=excluded.updated_at
        """, [.text(m.id), .text(m.content), .text(m.agent),
              .text(ISO.string(m.createdAt)), .text(ISO.string(m.updatedAt))])
    }
    /// 删几条。归档进回收站由上层先做（红线⑪）。
    public func deleteAgentMemories(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        try db.run("DELETE FROM agent_memory WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    // MARK: - Agent 对话记录（agent_turn，v25；`ACP-AGENT-PLAN.md §22`）

    /// 记一轮（只追加）。
    public func insertAgentTurn(_ t: LibAgentTurn) throws {
        try db.run("""
        INSERT OR IGNORE INTO agent_turn(id, conversation_id, agent, session_id, user_text, reply_text, created_at, updated_at)
        VALUES(?,?,?,?,?,?,?,?)
        """, [.text(t.id), .text(t.conversationId), .text(t.agent), .text(t.sessionId), .text(t.userText),
              .text(t.replyText), .text(ISO.string(t.createdAt)), .text(ISO.string(t.updatedAt))])
    }
    /// 一段对话的各轮，按时间先后。
    public func agentTurns(conversationId: String) throws -> [LibAgentTurn] {
        try db.query("SELECT * FROM agent_turn WHERE conversation_id=? ORDER BY created_at, id",
                     [.text(conversationId)]).map(Self.agentTurn)
    }
    /// 全部对话记录（搜索索引对账用），按时间先后。
    public func allAgentTurns() throws -> [LibAgentTurn] {
        try db.query("SELECT * FROM agent_turn ORDER BY created_at, id").map(Self.agentTurn)
    }
    /// 最近的几段对话：每段的 id、第一句话、轮数、最后一轮的时间，最近的在前。
    public func recentAgentConversations(limit: Int) throws -> [LibAgentConversation] {
        try db.query("""
        SELECT conversation_id, MIN(created_at) AS started, MAX(created_at) AS last, COUNT(*) AS turns,
               (SELECT user_text FROM agent_turn t2 WHERE t2.conversation_id = t1.conversation_id
                ORDER BY created_at, id LIMIT 1) AS first_text,
               (SELECT agent FROM agent_turn t3 WHERE t3.conversation_id = t1.conversation_id
                ORDER BY created_at DESC, id DESC LIMIT 1) AS agent
        FROM agent_turn t1 GROUP BY conversation_id ORDER BY last DESC LIMIT ?
        """, [.int(Int64(limit))]).map { r in
            LibAgentConversation(id: r["conversation_id"] as? String ?? "",
                                 firstUserText: r["first_text"] as? String ?? "",
                                 agent: r["agent"] as? String ?? "",
                                 turns: Int(r["turns"] as? Int64 ?? 0),
                                 startedAt: ISO.date(r["started"] as? String) ?? .now,
                                 lastAt: ISO.date(r["last"] as? String) ?? .now)
        }
    }

    // MARK: - 日程（schedule_plan / schedule_item，v26；`SCHEDULE-PLAN.md`）

    /// 全部计划，最近建的在前。
    public func schedulePlans() throws -> [LibSchedulePlan] {
        try db.query("SELECT * FROM schedule_plan ORDER BY created_at DESC, id").map(Self.schedulePlan)
    }
    public func schedulePlan(id: String) throws -> LibSchedulePlan? {
        try db.query("SELECT * FROM schedule_plan WHERE id=?", [.text(id)]).map(Self.schedulePlan).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给。
    public func upsertSchedulePlan(_ p: LibSchedulePlan) throws {
        try db.run("""
        INSERT INTO schedule_plan(id, title, goal, agent, created_at, updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, goal=excluded.goal, agent=excluded.agent,
          updated_at=excluded.updated_at
        """, [.text(p.id), .text(p.title), .text(p.goal), .text(p.agent),
              .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }

    /// 每份计划的事项数与做完的数（计划 id → (共, 做完)；不属于哪份计划的记在空串下）。
    public func schedulePlanCounts() throws -> [String: (total: Int, done: Int)] {
        var out: [String: (total: Int, done: Int)] = [:]
        for r in try db.query("""
        SELECT plan_id, COUNT(*) AS n, SUM(CASE WHEN done_at <> '' THEN 1 ELSE 0 END) AS d
        FROM schedule_item GROUP BY plan_id
        """) {
            out[r["plan_id"] as? String ?? ""] = (Int(r["n"] as? Int64 ?? 0), Int(r["d"] as? Int64 ?? 0))
        }
        return out
    }

    public func scheduleItem(id: String) throws -> LibScheduleItem? {
        try db.query("SELECT * FROM schedule_item WHERE id=?", [.text(id)]).map(Self.scheduleItem).first
    }

    /// 事项排序：日子 → 不定时的在前、定了时间的按开始时间 → 同一天里的先后 → 建的先后。
    private static let scheduleOrder = "ORDER BY day, start_min, seq, created_at, id"

    /// 排在 `from`…`to`（含两头，`YYYY-MM-DD`）之间的事项；`planId` 非 nil = 只要这份计划的。
    public func scheduleItems(from: String, to: String, planId: String? = nil) throws -> [LibScheduleItem] {
        var sql = "SELECT * FROM schedule_item WHERE day <> '' AND day >= ? AND day <= ?"
        var params: [SQLiteDB.Value] = [.text(from), .text(to)]
        if let planId { sql += " AND plan_id=?"; params.append(.text(planId)) }
        return try db.query(sql + " " + Self.scheduleOrder, params).map(Self.scheduleItem)
    }
    /// 一份计划的全部事项（没排日期的排最后）。
    public func scheduleItems(planId: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE plan_id=? ORDER BY day = '', day, start_min, seq, created_at, id",
                     [.text(planId)]).map(Self.scheduleItem)
    }
    /// id 以 `prefix` 开头的事项（MCP 认 8 位前缀用；不分大小写）。
    public func scheduleItems(idPrefix prefix: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE upper(id) LIKE upper(?) || '%' ESCAPE '\\' LIMIT 5",
                     [.text(prefix.replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_"))])
            .map(Self.scheduleItem)
    }
    /// 还没排日期的事项。
    public func undatedScheduleItems() throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE day = '' ORDER BY seq, created_at, id").map(Self.scheduleItem)
    }
    /// 过期没做完的：排在 `day` 之前（不含）、还没打勾的。
    public func overdueScheduleItems(before day: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE day <> '' AND day < ? AND done_at = '' " + Self.scheduleOrder,
                     [.text(day)]).map(Self.scheduleItem)
    }
    /// 某一天里下一件不定时事项的 `seq`（排在最后）。
    public func nextScheduleSeq(day: String) throws -> Int {
        let r = try db.query("SELECT MAX(seq) AS m FROM schedule_item WHERE day=?", [.text(day)]).first
        return Int(r?["m"] as? Int64 ?? 0) + 1
    }

    /// 新建或整行覆盖（同 id），一批在一个事务里写。`updated_at` 由调用方给。
    public func upsertScheduleItems(_ items: [LibScheduleItem]) throws {
        guard !items.isEmpty else { return }
        try db.transaction {
            for m in items {
                try db.run("""
                INSERT INTO schedule_item(id, plan_id, title, detail, day, start_min, duration_min, done_at, result, seq,
                  agent, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET plan_id=excluded.plan_id, title=excluded.title, detail=excluded.detail,
                  day=excluded.day, start_min=excluded.start_min, duration_min=excluded.duration_min,
                  done_at=excluded.done_at, result=excluded.result, seq=excluded.seq, agent=excluded.agent,
                  updated_at=excluded.updated_at
                """, [.text(m.id), .text(m.planId), .text(m.title), .text(m.detail), .text(m.day),
                      .int(Int64(m.startMin)), .int(Int64(m.durationMin)), .text(m.doneAt.map(ISO.string) ?? ""),
                      .text(m.result), .int(Int64(m.seq)), .text(m.agent),
                      .text(ISO.string(m.createdAt)), .text(ISO.string(m.updatedAt))])
            }
        }
    }

    /// 删几份计划（连同名下的事项）和几件事项。归档进回收站由上层先做（红线⑪）。
    public func deleteSchedule(planIds: [String], itemIds: [String]) throws {
        try db.transaction {
            if !planIds.isEmpty {
                let marks = Array(repeating: "?", count: planIds.count).joined(separator: ",")
                let p = planIds.map { SQLiteDB.Value.text($0) }
                try db.run("DELETE FROM schedule_item WHERE plan_id IN (\(marks))", p)
                try db.run("DELETE FROM schedule_plan WHERE id IN (\(marks))", p)
            }
            if !itemIds.isEmpty {
                let marks = Array(repeating: "?", count: itemIds.count).joined(separator: ",")
                try db.run("DELETE FROM schedule_item WHERE id IN (\(marks))", itemIds.map { .text($0) })
            }
        }
    }

    // MARK: - 页面几何缓存（page_geom）

    /// 某内容的每页高度（文档单位）；没缓存或页数对不上 → nil（上层按 PDF 现算并回填）。
    public func pageHeights(contentHash: String, pageCount: Int) throws -> [Double]? {
        let rows = try db.query("SELECT page_count, heights FROM page_geom WHERE content_hash=?",
                                [.text(contentHash)]) { r in (Int(r.int64(0)), r.blob(1)) }
        guard let row = rows.first, row.0 == pageCount,
              let hs = try? JSONDecoder().decode([Double].self, from: row.1), hs.count == pageCount else { return nil }
        return hs
    }
    public func savePageHeights(contentHash: String, heights: [Double]) throws {
        let data = try JSONEncoder().encode(heights)
        try db.run("""
        INSERT INTO page_geom(content_hash,page_count,heights,created_at) VALUES(?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET page_count=excluded.page_count, heights=excluded.heights, created_at=excluded.created_at
        """, [.text(contentHash), .int(Int64(heights.count)), .blob(data), .text(ISO.string(.now))])
    }

    // MARK: - 扫描页对齐（page_align，v14，`SCAN-ALIGN-PLAN.md §3`）

    /// 某内容的对齐参数行（没测过 → nil）。开关开没开都返回，调用方看 `enabled`。
    public func pageAlign(contentHash: String) throws -> PageAlignRow? {
        try db.query("SELECT * FROM page_align WHERE content_hash=?", [.text(contentHash)]).first.map(Self.pageAlign)
    }
    /// 全部开着的对齐参数行（参考窗索引一次取齐，别逐篇查）。
    public func enabledPageAligns() throws -> [PageAlignRow] {
        try db.query("SELECT * FROM page_align WHERE enabled=1").map(Self.pageAlign)
    }
    /// 写一整行（测量完 / 离线镜像合并按 `updated_at` 取新时用）。
    public func upsertPageAlign(_ r: PageAlignRow) throws {
        try db.run("""
        INSERT INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET enabled=excluded.enabled, page_count=excluded.page_count,
          payload=excluded.payload, created_at=excluded.created_at, updated_at=excluded.updated_at
        """, [.text(r.contentHash), .int(r.enabled ? 1 : 0), .int(Int64(r.pageCount)), .blob(r.payload),
              .text(ISO.string(r.createdAt)), .text(ISO.string(r.updatedAt))])
    }
    /// 只切开关（参数不动、不重测）。
    public func setPageAlignEnabled(contentHash: String, on: Bool, at date: Date = .now) throws {
        try db.run("UPDATE page_align SET enabled=?, updated_at=? WHERE content_hash=?",
                   [.int(on ? 1 : 0), .text(ISO.string(date)), .text(contentHash)])
    }
    /// 离线镜像合并：把这一行**原样**（时间戳字符串逐字，不经 Date 往返）写到另一个库，覆盖对面同键那一行。
    /// 逐字搬是为了下一轮干跑两侧 `updated_at` 相等、不再判出差异。没有这一行 → false。
    @discardableResult
    public func copyPageAlign(contentHash: String, to other: LibraryStore) throws -> Bool {
        guard let r = try db.query("SELECT * FROM page_align WHERE content_hash=?", [.text(contentHash)]).first
        else { return false }
        try other.db.run("""
        INSERT INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET enabled=excluded.enabled, page_count=excluded.page_count,
          payload=excluded.payload, created_at=excluded.created_at, updated_at=excluded.updated_at
        """, [.text(contentHash), .int(r["enabled"] as? Int64 ?? 0), .int(r["page_count"] as? Int64 ?? 0),
              .blob(r["payload"] as? Data ?? Data()), .text(r["created_at"] as? String ?? ""),
              .text(r["updated_at"] as? String ?? "")])
        return true
    }

    // MARK: - OCR 缓存（ocr_page，v3）

    /// 取某内容(hash) 某页某引擎的 OCR 缓存（miss → nil，上层再真跑 OCR 并回填）。
    public func ocrPage(contentHash: String, page: Int, provider: String) throws -> OCRPage? {
        try db.query("SELECT * FROM ocr_page WHERE content_hash=? AND page=? AND provider=?",
                     [.text(contentHash), .int(Int64(page)), .text(provider)]).first.map(Self.ocr)
    }
    /// 回填/更新一页的 OCR 结果。
    public func upsertOCRPage(_ p: OCRPage) throws {
        try db.run("""
        INSERT INTO ocr_page(content_hash,page,provider,payload,lang,created_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash,page,provider) DO UPDATE SET
          payload=excluded.payload, lang=excluded.lang, created_at=excluded.created_at
        """, [.text(p.contentHash), .int(Int64(p.page)), .text(p.provider),
              .blob(p.payload), p.lang.map { .text($0) } ?? .null, .text(ISO.string(p.createdAt))])
    }
    /// **只补不覆盖**地写一页（`INSERT OR IGNORE`）：目标库已经有这个键就一个字都不动。
    ///
    /// 离线镜像合并专用（方案 §4）。与 `upsertOCRPage` 的差别正是那里要的语义：合并只负责把
    /// 对面缺的页补上，不替用户判断「同一页的两份识别结果哪份更好」——同内容同引擎，本就等价。
    public func insertOCRPageIfAbsent(_ p: OCRPage) throws {
        try db.run("""
        INSERT OR IGNORE INTO ocr_page(content_hash,page,provider,payload,lang,created_at)
        VALUES(?,?,?,?,?,?)
        """, [.text(p.contentHash), .int(Int64(p.page)), .text(p.provider),
              .blob(p.payload), p.lang.map { .text($0) } ?? .null, .text(ISO.string(p.createdAt))])
    }
    /// 清除某内容(hash)的全部 OCR 缓存（hash 变化/重关联时用）。
    public func deleteOCRPages(contentHash: String) throws {
        try db.run("DELETE FROM ocr_page WHERE content_hash=?", [.text(contentHash)])
    }
    /// 某内容(hash) 某引擎已缓存的**全部**页 payload（页 → JSON）。
    /// 用途：一次性建水印指纹（`OCRWatermark.Profile`）——它要的是**跨页**统计，
    /// 而阅读区是逐页懒加载的，攒不出样本；库里往往整本都跑完了，一次读出来即可。
    public func allOCRPayloads(contentHash: String, provider: String) throws -> [Int: Data] {
        let rows = try db.query("SELECT page,payload FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        var out: [Int: Data] = [:]
        for r in rows {
            guard let page = r["page"] as? Int64, let payload = r["payload"] as? Data else { continue }
            out[Int(page)] = payload
        }
        return out
    }

    /// 某内容(hash) 某引擎已缓存的 OCR 页数（>0 → 打开文档时自动启用 OCR 文本层，缓存直接复用）。
    public func ocrPageCount(contentHash: String, provider: String) throws -> Int {
        let rows = try db.query("SELECT COUNT(*) AS c FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        return Int((rows.first?["c"] as? Int64) ?? 0)
    }
    /// 某内容(hash) 某引擎 OCR 缓存的「版本戳」：页数 + 最近一次写入时间。新识别一页、重识别（`upsertOCRPage` 会刷新
    /// `created_at`）、删掉（扫描页对齐开关 / 重关联）都会让它变。给整本读进内存的那份缓存核对还新不新鲜（`MCPDocReader`）。
    public func ocrStamp(contentHash: String, provider: String) throws -> String {
        let rows = try db.query("SELECT COUNT(*) AS c, MAX(created_at) AS t FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        let c = (rows.first?["c"] as? Int64) ?? 0
        let t = (rows.first?["t"] as? String) ?? ""
        return "\(c)|\(t)"
    }

    // MARK: - 行 → 模型

    private static func schedulePlan(_ r: [String: Any]) -> LibSchedulePlan {
        LibSchedulePlan(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                        goal: r["goal"] as? String ?? "", agent: r["agent"] as? String ?? "",
                        createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                        updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }

    private static func scheduleItem(_ r: [String: Any]) -> LibScheduleItem {
        let done = r["done_at"] as? String ?? ""
        return LibScheduleItem(id: r["id"] as? String ?? "", planId: r["plan_id"] as? String ?? "",
                               title: r["title"] as? String ?? "", detail: r["detail"] as? String ?? "",
                               day: r["day"] as? String ?? "", startMin: Int(r["start_min"] as? Int64 ?? -1),
                               durationMin: Int(r["duration_min"] as? Int64 ?? 0),
                               doneAt: done.isEmpty ? nil : (ISO.date(done) ?? .now), result: r["result"] as? String ?? "",
                               seq: Int(r["seq"] as? Int64 ?? 0), agent: r["agent"] as? String ?? "",
                               createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                               updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }

    private static func agentMemory(_ r: [String: Any]) -> LibAgentMemory {
        LibAgentMemory(id: r["id"] as? String ?? "", content: r["content"] as? String ?? "",
                       agent: r["agent"] as? String ?? "",
                       createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                       updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }

    private static func agentTurn(_ r: [String: Any]) -> LibAgentTurn {
        LibAgentTurn(id: r["id"] as? String ?? "", conversationId: r["conversation_id"] as? String ?? "",
                     agent: r["agent"] as? String ?? "", sessionId: r["session_id"] as? String ?? "",
                     userText: r["user_text"] as? String ?? "", replyText: r["reply_text"] as? String ?? "",
                     createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                     updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }

    private static func agentContext(_ r: [String: Any]) -> LibAgentContext {
        LibAgentContext(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                        summary: r["summary"] as? String ?? "", agent: r["agent"] as? String ?? "",
                        sessionId: r["session_id"] as? String ?? "",
                        createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                        updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }

    private static func doc(_ r: [String: Any]) -> LibDocument {
        LibDocument(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                    pageCount: Int(r["page_count"] as? Int64 ?? 0),
                    addedAt: ISO.date(r["added_at"] as? String) ?? .now,
                    lastOpenedAt: ISO.date(r["last_opened_at"] as? String) ?? .now,
                    sortOrder: Int(r["sort_order"] as? Int64 ?? 0),
                    readPage: Int(r["read_page"] as? Int64 ?? 0),
                    readFrac: r["read_frac"] as? Double ?? 0,
                    readZoom: r["read_zoom"] as? Double ?? 1,
                    readHFrac: r["read_hfrac"] as? Double ?? 0,
                    group: r["group_name"] as? String ?? "",
                    canvasMode: (r["canvas_mode"] as? Int64 ?? 0) != 0)
    }
    private static func mdDoc(_ r: [String: Any]) -> LibMarkdownDoc {
        LibMarkdownDoc(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                       relPath: r["rel_path"] as? String ?? "",
                       group: r["group_name"] as? String ?? "",
                       sortOrder: Int(r["sort_order"] as? Int64 ?? 0),
                       createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                       updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                       lastOpenedAt: ISO.date(r["last_opened_at"] as? String) ?? .now)
    }
    private static func variant(_ r: [String: Any]) -> LibVariant {
        LibVariant(id: r["id"] as? String ?? "", documentId: r["document_id"] as? String ?? "",
                   contentHash: r["content_hash"] as? String ?? "",
                   pageCount: Int(r["page_count"] as? Int64 ?? 0),
                   addedAt: ISO.date(r["added_at"] as? String) ?? .now)
    }
    private static func location(_ r: [String: Any]) -> LibLocation {
        LibLocation(id: r["id"] as? String ?? "", variantId: r["variant_id"] as? String ?? "",
                    path: r["path"] as? String ?? "",
                    isValid: (r["is_valid"] as? Int64 ?? 0) != 0,
                    lastValidatedAt: ISO.date(r["last_validated_at"] as? String),
                    inWorkspace: (r["in_workspace"] as? Int64 ?? 0) != 0,
                    isRelative: (r["is_relative"] as? Int64 ?? 0) != 0)
    }
    private static func note(_ r: [String: Any]) -> LibNote {
        LibNote(id: r["id"] as? String ?? "", documentId: r["document_id"] as? String ?? "",
                kind: Int(r["kind"] as? Int64 ?? 0), page: Int(r["page"] as? Int64 ?? 0),
                anchor: CGRect(x: r["anchor_x"] as? Double ?? 0, y: r["anchor_y"] as? Double ?? 0,
                               width: r["anchor_w"] as? Double ?? 0, height: r["anchor_h"] as? Double ?? 0),
                payload: r["payload"] as? Data ?? Data(),
                createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                points: pointsBlob(r), pointsValid: pointsValid(r))
    }
    /// v18 二进制点集列（空 / NULL = 没有）
    private static func pointsBlob(_ r: [String: Any]) -> Data? {
        guard let d = r["points"] as? Data, !d.isEmpty else { return nil }
        return d
    }
    /// 二进制是否最新：`points_at` 与 `updated_at` 的**原始字符串**相等（两端时间戳写法不必一致）
    private static func pointsValid(_ r: [String: Any]) -> Bool {
        guard let at = r["points_at"] as? String, let up = r["updated_at"] as? String else { return false }
        return at == up
    }
    private static func inkLayer(_ r: [String: Any]) -> LibInkLayer {
        LibInkLayer(id: r["id"] as? String ?? "", documentId: r["document_id"] as? String ?? "",
                    name: r["name"] as? String ?? "", colorKey: r["color_key"] as? String ?? "",
                    sortOrder: Int(r["sort_order"] as? Int64 ?? 0),
                    visible: (r["visible"] as? Int64 ?? 1) != 0,
                    createdAt: ISO.date(r["created_at"] as? String) ?? .now)
    }
    private static func scratchPad(_ r: [String: Any]) -> LibScratchPad {
        LibScratchPad(id: r["id"] as? String ?? "", documentId: r["document_id"] as? String ?? "",
                      title: r["title"] as? String ?? "",
                      anchorPage: Int(r["anchor_page"] as? Int64 ?? 0),
                      anchorX: r["anchor_x"] as? Double ?? 0, anchorY: r["anchor_y"] as? Double ?? 0,
                      bg: r["bg"] as? String ?? "rgba(255,255,255,1.0)",
                      pattern: r["pattern"] as? String ?? "dots",
                      showPage: (r["show_page"] as? Int64 ?? 0) != 0,
                      createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                      updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }
    private static func board(_ r: [String: Any]) -> LibBoard {
        LibBoard(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                 bg: r["bg"] as? String ?? "rgba(255,255,255,1.0)",
                 pattern: r["pattern"] as? String ?? "dots",
                 groupName: r["group_name"] as? String ?? "",
                 createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                 updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                 viewportX: r["viewport_x"] as? Double ?? 0,
                 viewportY: r["viewport_y"] as? Double ?? 0,
                 viewportZoom: r["viewport_zoom"] as? Double ?? 1,
                 lastOpenedAt: ISO.date(r["last_opened_at"] as? String))
    }
    private static func boardItem(_ r: [String: Any]) -> LibBoardItem {
        LibBoardItem(id: r["id"] as? String ?? "", boardId: r["board_id"] as? String ?? "",
                     kind: Int(r["kind"] as? Int64 ?? 0),
                     rect: CGRect(x: r["x"] as? Double ?? 0, y: r["y"] as? Double ?? 0,
                                  width: r["w"] as? Double ?? 0, height: r["h"] as? Double ?? 0),
                     payload: r["payload"] as? Data ?? Data(),
                     createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                     updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                     points: pointsBlob(r), pointsValid: pointsValid(r))
    }
    private static func boardPage(_ r: [String: Any]) -> LibBoardPage {
        LibBoardPage(id: r["id"] as? String ?? "", boardId: r["board_id"] as? String ?? "",
                     sortKey: r["sort_key"] as? Double ?? 0,
                     width: r["width"] as? Double ?? 595, height: r["height"] as? Double ?? 842,
                     template: r["template"] as? String ?? "blank",
                     createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                     updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }
    private static func exercise(_ r: [String: Any]) -> LibExercise {
        LibExercise(id: r["id"] as? String ?? "", documentId: r["document_id"] as? String,
                    page: (r["page"] as? Int64).map(Int.init),
                    seq: Int(r["seq"] as? Int64 ?? 0), kind: Int(r["kind"] as? Int64 ?? 0),
                    number: r["number"] as? String ?? "", section: r["section"] as? String ?? "",
                    payload: r["payload"] as? Data ?? Data(),
                    starred: (r["starred"] as? Int64 ?? 0) != 0, wrong: (r["wrong"] as? Int64 ?? 0) != 0,
                    source: r["source"] as? String ?? "",
                    createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                    updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                    chapter: chapterPath(r["chapter"] as? String ?? ""),
                    note: r["note"] as? String ?? "",
                    tags: chapterPath(r["tags"] as? String ?? ""),
                    marks: r["marks"] as? String ?? "")
    }
    private static func exerciseAttempt(_ r: [String: Any]) -> LibExerciseAttempt {
        LibExerciseAttempt(id: r["id"] as? String ?? "", exerciseId: r["exercise_id"] as? String ?? "",
                           answer: r["answer"] as? String ?? "",
                           correct: (r["correct"] as? Int64).map { $0 != 0 },
                           elapsedMs: Int(r["elapsed_ms"] as? Int64 ?? 0),
                           createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                           source: r["source"] as? String ?? "",
                           ink: (r["ink"] as? Data).flatMap { $0.isEmpty ? nil : $0 },
                           judgedBy: r["judged_by"] as? String ?? "",
                           feedback: r["feedback"] as? String ?? "")
    }
    private static func webDoc(_ r: [String: Any]) -> LibWebDoc {
        LibWebDoc(id: r["id"] as? String ?? "", title: r["title"] as? String ?? "",
                  entry: r["entry"] as? String ?? "index.html", manifest: r["manifest"] as? String ?? "[]",
                  bytes: r["bytes"] as? Int64 ?? 0, groupName: r["group_name"] as? String ?? "",
                  createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                  updatedAt: ISO.date(r["updated_at"] as? String) ?? .now,
                  lastOpenedAt: ISO.date(r["last_opened_at"] as? String))
    }
    private static func image(_ r: [String: Any]) -> LibImage {
        LibImage(sha256: r["sha256"] as? String ?? "", ext: r["ext"] as? String ?? "png",
                 width: Int(r["width"] as? Int64 ?? 0), height: Int(r["height"] as? Int64 ?? 0),
                 bytes: Int(r["bytes"] as? Int64 ?? 0),
                 createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                 orphanedAt: ISO.date(r["orphaned_at"] as? String))
    }
    private static func pageAlign(_ r: [String: Any]) -> PageAlignRow {
        PageAlignRow(contentHash: r["content_hash"] as? String ?? "",
                     enabled: (r["enabled"] as? Int64 ?? 0) != 0,
                     pageCount: Int(r["page_count"] as? Int64 ?? 0),
                     payload: r["payload"] as? Data ?? Data(),
                     createdAt: ISO.date(r["created_at"] as? String) ?? .now,
                     updatedAt: ISO.date(r["updated_at"] as? String) ?? .now)
    }
    private static func ocr(_ r: [String: Any]) -> OCRPage {
        OCRPage(contentHash: r["content_hash"] as? String ?? "",
                page: Int(r["page"] as? Int64 ?? 0),
                provider: r["provider"] as? String ?? "",
                payload: r["payload"] as? Data ?? Data(),
                lang: r["lang"] as? String,
                createdAt: ISO.date(r["created_at"] as? String) ?? .now)
    }
}
