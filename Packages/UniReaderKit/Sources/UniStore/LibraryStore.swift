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
/// 单一真相源；所有读写走这里。连接自带锁（每条语句、每个事务都整段原子，见 `SQLiteDB`），界面那条连接由主线程用；
/// 读笔迹之类的短查询可以在后台线程跑。**长时间的后台活别占这条连接**：用 `openBackgroundConnection()` 开自己的。
public final class LibraryStore {
    /// 这个库的连接。本模块里各表的扩展文件（`LibraryStore+*.swift`）与 `TrashStore` / `MirrorStore` 等协作者用它；模块外经有名字的方法。
    let db: SQLiteDB
    public let fileURL: URL
    public static let schemaVersion = LibrarySchema.version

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
    func remember(_ id: String) {
        guard id.utf8.contains(where: { $0 >= 0x61 && $0 <= 0x7A }) else { return }
        idAliasLock.lock()
        storedIDs[id.uppercased()] = id
        idAliasLock.unlock()
    }

    /// 写 / 删时用的 id：读到过的非规范 id 换回库里原样，其余原样返回。
    func storedID(_ id: String) -> String {
        idAliasLock.lock()
        defer { idAliasLock.unlock() }
        if storedIDs.isEmpty { return id }
        return storedIDs[id.uppercased()] ?? id
    }

    /// **显式**关闭底层连接（幂等）；之后所有读写自动退化成 no-op。
    /// 为什么不能只靠 ARC/`deinit`：见 `SQLiteDB.close()`（可移动硬盘弹不出去）。
    public func close() { db.close() }

    /// 同一个库的另一条连接，给长时间的后台活用（整理笔迹 `InkCompaction`、离线副本合并）：
    /// 它们每批一个短事务，界面那条连接只在两批之间等一下写锁，不会被持锁几秒（`SQLiteDB` 的规矩）。
    /// 调用方负责 `close()`；关工作区时要先让后台活停下（可移动硬盘上只要还有连接开着就弹不出去）。
    public func openBackgroundConnection() throws -> SQLiteDB { try SQLiteDB(path: fileURL.path) }

    /// App 里界面那条连接：事务只该在主线程开，在别的线程开了就记一笔（`SQLiteDB.expectMainThreadTransactions`）。
    public func expectMainThreadTransactions() { db.expectMainThreadTransactions() }
    /// 在主线程以外开过几次事务。
    public var offMainTransactions: Int { db.offMainTransactions }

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
    func mirrorOCRKeys() throws -> Set<MirrorDiff.OCRKey> { try MirrorStore.ocrKeys(db) }

    /// 本工作区拿得出来的图片（有行且文件在，见 `MirrorStore.imageKeys`）。同 OCR 那条 additive 通道。
    func mirrorImageKeys() throws -> Set<String> { try MirrorStore.imageKeys(db, folder: workspaceFolder) }

    /// 本库 `page_align` 的「内容 hash → updated_at」（扫描页对齐那条通道，见 `MirrorStore.alignStamps`）。
    func mirrorAlignStamps() throws -> [String: String] { try MirrorStore.alignStamps(db) }

    /// 工作区包的根（`fileURL` 是 `<根>/UniReader/library.sqlite`）。
    public var workspaceFolder: URL { fileURL.deletingLastPathComponent().deletingLastPathComponent() }

    /// 镜像基线（`sync_base`）。不是镜像时返回空 —— 那张表只在镜像库里存在。
    public func syncBase() throws -> [String: [String: String]] { try MirrorStore.syncBase(db) }

    /// 重算基线（合并完成后要重置成「此刻两端一致」的样子）。
    @discardableResult
    public func rebuildSyncBase() throws -> Int { try MirrorStore.rebuildSyncBase(db) }

    /// 这个库的连接，给**按连接工作的存储 / 同步层**用：离线副本合并（`MirrorApply`）、服务器同步（`SyncClient` /
    /// `ServerSyncIO` 与 App 的同步调度 `ServerSyncCoordinator`）、服务器核心（`HostedWorkspace`），以及测试。
    /// 它们要对任意表做按列通用的读写（列由 `PRAGMA table_info` 现取），给每样写一套方法等于把它们抄进这个类。
    /// 界面、窗口这些 App 层的代码别用它，调有名字的方法（清理方案 63.7：原来叫 `withMirrorDB`，注释写「唯一例外、只此一处」，
    /// 实际三十来处在用，名不副实）。连接自带锁，规矩见 `SQLiteDB`。
    public var connection: SQLiteDB { db }

    /// 「库从上次到现在写没写过」的戳：这条连接累计改过的行数 + `PRAGMA data_version`（别的连接提交过就变）。
    /// 有写入就变（不管写的是哪张表），宁可多算、不会算旧；读不到 data_version 时返回 nil（调用方就别缓存）。
    public func changeStamp() -> (changes: Int, dataVersion: Int64)? {
        guard let v = (try? db.query("PRAGMA data_version", row: { $0.int64(0) }))?.first else { return nil }
        return (db.totalChanges, v)
    }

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
        let marks = SQLiteDB.placeholders(ids.count)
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
        let marks = SQLiteDB.placeholders(ids.count)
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
    /// 表结构本身在 `LibrarySchema`（与安卓 `Schema.kt` 同形，自动比对）。
    private func applySchema(fresh: Bool) throws {
        try LibrarySchema.apply(db)
        if fresh { try setMeta("created_at", ISO.string(.now)) }
        try setMeta("schema_version", String(Self.schemaVersion))
    }

    /// **偷看**一个没打开的工作区的几个 meta 值（名字、身份、连的服务器…）：**只读**连接打开、读完当场关（清理方案 P0-21）。
    /// 只给问到的、有值的键；库不在（盘没插）/ 打不开 → nil，调用方不必先自己判断存在性。
    /// 只读是要紧的：读写连接会顺手把库切成 WAL——备份 / 离线副本这类 `VACUUM INTO` 出来的库放在只读的地方就打不开、
    /// 被当成「不是工作区」；放在可写的地方则被偷看这一下改了文件头。也别靠 deinit 关（可移动硬盘会弹不出去，见 `SQLiteDB.close()`）。
    public static func peekMeta(folder: URL, keys: [String]) -> [String: String]? {
        let file = folder.appendingPathComponent("UniReader/library.sqlite")
        guard FileManager.default.fileExists(atPath: file.path), let db = try? SQLiteDB(readOnlyPath: file.path) else { return nil }
        defer { db.close() }
        let marks = SQLiteDB.placeholders(keys.count)
        guard let rows = try? db.query("SELECT key, value FROM meta WHERE key IN (\(marks))", keys.map { .text($0) },
                                       row: { ($0.text(0), $0.text(1)) }) else { return nil }
        return Dictionary(rows.filter { !$0.1.isEmpty }, uniquingKeysWith: { a, _ in a })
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

    /// 瞄一眼这个工作区的身份（`peekMeta`：只读、当场关）。给「最近工作区」这类只想看一眼、不打算持有连接的地方用。
    public static func peekIdentity(folder: URL) -> Identity? {
        let keys = ["workspace_id", "workspace_name", MirrorStore.metaMirrorOf, MirrorStore.metaMirrorId, MirrorStore.metaMirrorSourceHint]
        guard let m = peekMeta(folder: folder, keys: keys) else { return nil }
        return Identity(id: m["workspace_id"], name: m["workspace_name"], mirrorOf: m[MirrorStore.metaMirrorOf],
                        mirrorId: m[MirrorStore.metaMirrorId], sourceHint: m[MirrorStore.metaMirrorSourceHint])
    }

    // MARK: - meta

    public func meta(_ key: String) -> String? {
        (try? db.metaValue(key))
    }
    func metaInt(_ key: String) -> Int? { meta(key).flatMap { Int($0) } }
    public func setMeta(_ key: String, _ value: String) throws {
        try db.setMetaValue(key, value)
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

}
