import Foundation
import UniStore

/// 客户端这一侧的同步算法（方案 `SERVER-MODE-PLAN.md §4.2`）：找本地改动、处理推送结果、应用拉下来的行。
///
/// 只碰一个工作区库（`SQLiteDB`）和它的文件夹。网络、文件上传下载、界面、打开着的文档（§6）都不在这里。
/// 基线沿用离线镜像那张 `sync_base`（客户端私有，不进跨端 schema），通道表也记在里面：
/// OCR / 图片的基线指纹恒为空串（= 服务器已经有了），扫描页对齐 = `updated_at`。
///
/// 冲突规则不另写：应用拉下来的行时同样交给 `MirrorDiff.compute`（`source` = 服务器，`mirror` = 本机）。
///
/// 🔴 基线**按行**更新：只有某一行本地与服务器一致了（或冲突规则判本机赢、等着推上去），才改这一行的基线。
/// 本机没写成的行（父行不在被跳过）基线不动——否则下一轮会把「本机没有」误判成「本机删了」，推一条删除上去。
public enum SyncClient {

    /// 上次拉到的修订号（客户端私有的 meta 键，不在同步白名单里）。
    static let metaPulledRev = "srv_pulled_rev"
    /// 这份工作区连的是哪台服务器（基础地址）。**有它 = 服务器工作区**（本机缓存或硬盘副本），没有 = 本地工作区。
    /// 客户端私有（不在同步白名单里），跟着库文件走——拷到别处照样认得出自己是哪台服务器上的哪个工作区。
    public static let metaServerURL = "srv_url"
    /// 服务器的稳定身份（`/v1/info` 的 `serverId`）。服务器换了 IP、本机改了它的地址之后，缓存靠它还认得出是哪台。客户端私有。
    public static let metaServerID = "srv_id"

    /// 同步里认一行：表名 + 行 id（服务器 `HostedWorkspace` 也用这一个）。
    public struct Key: Hashable {
        public var table: String
        public var rowId: String
        public init(table: String, rowId: String) {
            self.table = table
            self.rowId = rowId
        }
    }

    // MARK: - 基线

    /// 把基线设成「此刻与服务器一致」：建缓存之后、上传完成之后各调一次。
    public static func resetBase(_ db: SQLiteDB, folder: URL, pulledRev: UInt64) throws {
        try writeBase(db, computeBase(db, folder: folder), pulledRev: pulledRev)
    }

    /// 算基线（只读）：三方判定表 + 通道表，`表名 → (row_id → fp)`。
    /// 上传时对着**上传出去的那份快照**算（而不是此刻的活库）：上传期间本机又改的，基线里不该有，下一轮才会推上去。
    public static func computeBase(_ db: SQLiteDB, folder: URL) throws -> [String: [String: String]] {
        let spec = try SyncRows.specState(db)
        return spec.merging(try SyncRows.channelState(db, folder: folder), uniquingKeysWith: { a, _ in a })
    }

    /// 建缓存后补下来的图片记进基线：`resetBase` 那一刻图片文件还没下（`imageKeys` 只算文件在的），不补记的话
    /// 第一次同步会把每张图片当成「本机新加的」重新推一遍、文件也重传一遍（2026-11-10 安卓端到端测试里发现，两端同病）。
    /// 只补「现在文件在、基线里没有」的；一行一行写、不开事务。
    public static func recordDownloadedImages(_ db: SQLiteDB, folder: URL) throws {
        let files = Array(try MirrorStore.imageKeys(db, folder: folder))
        let have = Set((try MirrorStore.syncBase(db, keys: [SyncRows.imageTable: files])[SyncRows.imageTable] ?? [:]).keys)
        for sha in files where !have.contains(sha) {
            try setBase(db, Key(table: SyncRows.imageTable, rowId: sha), "")
        }
    }

    /// 写基线（整表替换 + 记下拉到的修订号），一个事务。
    public static func writeBase(_ db: SQLiteDB, _ base: [String: [String: String]], pulledRev: UInt64) throws {
        try db.transaction {
            try MirrorStore.replaceSyncBase(db, base)
            try setPulledRev(db, pulledRev)
        }
    }

    public static func pulledRev(_ db: SQLiteDB) -> UInt64 {
        (try? db.metaValue(metaPulledRev))
            .flatMap { UInt64($0) } ?? 0
    }

    public static func setPulledRev(_ db: SQLiteDB, _ v: UInt64) throws {
        try db.setMetaValue(metaPulledRev, String(v))
    }

    // MARK: - 补拉新认识的表（`WEB-DOC-PLAN.md §4`「补拉旧版跳过的这两张表」）

    /// 客户端私有：已经补拉过的表（逗号分隔），不同步。
    public static let metaCatchUp = "srv_catchup"
    /// 这一版起才认识的表。🔴 旧版客户端拉取时**跳过**不认识的表、修订号却照样往前记——升级之后只拉新改动，
    /// 那些行永远拉不到（2026-11-19：Mac 推上去的网页，平板升级后看不到）。新加同步的表就往这里追加，安卓 `SyncClient.CATCH_UP_TABLES` 同步改。
    public static let catchUpTables = ["web_doc", "web_kv"]

    /// 还没补拉过的那几张。
    public static func pendingCatchUp(_ db: SQLiteDB) -> [String] {
        let done = Set(((try? db.metaValue(metaCatchUp)) ?? "")
            .split(separator: ",").map(String.init))
        return catchUpTables.filter { !done.contains($0) }
    }

    /// 记下这几张已经补过（建缓存时快照里本来就有，直接记上）。
    public static func markCaughtUp(_ db: SQLiteDB, _ tables: [String]) throws {
        let done = Set(catchUpTables).subtracting(pendingCatchUp(db)).union(tables)
        try db.setMetaValue(metaCatchUp, catchUpTables.filter(done.contains).joined(separator: ","))
    }

    /// 补拉，没有活连接时（打开前 / 关闭后那一轮）：两步连着做——拉（`fetchCatchUp`）、应用（`applyCatchUp`）。返回拉到的行。
    /// 要在**推之前**调（见 `applyCatchUp` 为什么清基线）。只做一次（记上之后 `pendingCatchUp` 就空了）。
    @discardableResult
    public static func catchUp(_ db: SQLiteDB, folder: URL,
                        pull: (UInt64) async throws -> SyncWire.PullResponse) async throws -> [SyncWire.PulledRow] {
        let want = Set(pendingCatchUp(db))
        guard !want.isEmpty else { return [] }
        let rows = try await fetchCatchUp(want: want, pull: pull)
        try applyCatchUp(db, folder: folder, want: want, rows: rows)
        return rows
    }

    /// 补拉第一步，只走网络、不碰库：从修订号 0 起拉全部页，**逐页**只留 [want] 那几张表的行（不攒整份历史）。
    /// 工作区开着时（`ServerSyncCoordinator.catchUpWhileOpen`）在后台拉，攒齐后再找空当在主线程做第二步。
    public static func fetchCatchUp(want: Set<String>,
                                    pull: (UInt64) async throws -> SyncWire.PullResponse) async throws -> [SyncWire.PulledRow] {
        try await fetchPulled(since: 0, keep: { want.contains($0.table) }, pull: pull).rows
    }

    /// 补拉第二步，只碰库：清掉这几张表的基线 → 应用拉到的行 → 记上已补过。
    /// 🔴 为什么清基线：旧版服务器不认识这几张表、推上去被忽略了，客户端却记成了「已推」（2026-11-19：Mac 上 10:34 导入的网页，
    /// 服务器 11:12 才升级，那份永远推不上去）。清了基线，本机有、服务器没有的行在下一次推送里重新推；
    /// 两边都有的按三方判定对上（一样 = 没变，不一样按 updated_at 取新）。
    @discardableResult
    public static func applyCatchUp(_ db: SQLiteDB, folder: URL, want: Set<String>,
                                    rows: [SyncWire.PulledRow]) throws -> PullReport {
        if MirrorStore.hasSyncBase(db), !want.isEmpty {
            try db.run("DELETE FROM sync_base WHERE tbl IN (\(SQLiteDB.placeholders(want.count)))", want.sorted().map { .text($0) })
        }
        let report = try applyPulled(db, folder: folder, rows: rows)
        try markCaughtUp(db, Array(want))
        return report
    }

    /// 客户端私有的 meta 键（不在同步白名单里、只属于这台设备的这份库）。🔴 新加一个就往这里加：「变回本地工作区」
    /// 与「下载为本地工作区」都照这张表删（`SyncDetachTests` 核对删完一个 `srv_` 键都不剩）。
    public static let clientPrivateMetaKeys = [metaServerURL, metaServerID, metaPulledRev, metaCatchUp]

    /// 「变回本地工作区」：去掉客户端私有的 meta（`clientPrivateMetaKeys`），删掉基线表——之后它就是普通的本地工作区，
    /// 不再推也不再拉。服务器上那份不动。一个事务。库外的笔记同步基线文件由 `ServerSyncIO.detach` 一并去掉。
    public static func detach(_ db: SQLiteDB) throws {
        try db.transaction {
            let marks = SQLiteDB.placeholders(clientPrivateMetaKeys.count)
            try db.run("DELETE FROM meta WHERE key IN (\(marks))", clientPrivateMetaKeys.map { .text($0) })
            try db.run("DROP TABLE IF EXISTS sync_base")
        }
    }

    static func setBase(_ db: SQLiteDB, _ k: Key, _ fp: String?) throws {
        if let fp {
            try db.run("""
            INSERT INTO sync_base(tbl,row_id,fp) VALUES(?,?,?) ON CONFLICT(tbl,row_id) DO UPDATE SET fp=excluded.fp
            """, [.text(k.table), .text(k.rowId), .text(fp)])
        } else {
            try db.run("DELETE FROM sync_base WHERE tbl=? AND row_id=?", [.text(k.table), .text(k.rowId)])
        }
    }

    // MARK: - 本地改动

    /// 当前 vs 基线：三方判定表的增删改，加上通道表里服务器还没有的（或对齐参数变了的）。
    /// 通道表本地删掉的不推（删除不传播）。
    public static func localChanges(_ db: SQLiteDB, folder: URL) throws -> [SyncWire.RowChange] {
        let base = try MirrorStore.syncBase(db)
        var out: [SyncWire.RowChange] = []
        for spec in MirrorFp.specs {
            let cur = try MirrorStore.fingerprints(db, spec)
            let b = base[spec.table] ?? [:]
            let changed = Set(cur.keys).union(b.keys).filter { cur[$0] != b[$0] }.sorted()
            guard !changed.isEmpty else { continue }
            let rows = try SyncRows.fetch(db, spec: spec, ids: changed.filter { cur[$0] != nil })
            for id in changed {
                if let row = rows[id] {
                    out.append(SyncWire.RowChange(table: spec.table, rowId: id, op: .upsert, baseFp: b[id],
                                                  row: SyncWire.row(fromSQLite: row)))
                } else {
                    out.append(SyncWire.RowChange(table: spec.table, rowId: id, op: .delete, baseFp: b[id], row: nil))
                }
            }
        }
        let channels = try SyncRows.channelState(db, folder: folder)
        for table in [SyncRows.ocrTable, SyncRows.imageTable, SyncRows.alignTable] {
            for (id, fp) in (channels[table] ?? [:]).sorted(by: { $0.key < $1.key }) where base[table]?[id] != fp {
                guard let row = try SyncRows.fetch(db, table: table, rowId: id) else { continue }
                out.append(SyncWire.RowChange(table: table, rowId: id, op: .upsert, baseFp: base[table]?[id],
                                              row: SyncWire.row(fromSQLite: row)))
            }
        }
        return out
    }

    // MARK: - 推送结果

    /// 服务器收下的（或本来就一致的）行：基线改成**推上去的样子**（不是本地此刻的样子——推送期间本地可能又改了，
    /// 那样下一轮会照常再推）。服务器保留自己那份的，按拉下来的行处理（`response.serverRows`）。
    @discardableResult
    public static func applyPushResponse(_ db: SQLiteDB, folder: URL, pushed: [SyncWire.RowChange],
                                  response: SyncWire.PushResponse) throws -> PullReport {
        try db.transaction { try recordPushed(db, pushed: pushed, response: response) }
        return try applyPulled(db, folder: folder, rows: response.serverRows)
    }

    /// 只记基线：服务器收下的（或本来就一致的）行，基线改成推上去的样子。**不开事务、不写用户数据**。
    ///
    /// 工作区开着时推送（`ServerSyncCoordinator+LiveSession`）单独用它：基线一行一行写，写到一半断了也没事
    /// （没写上的行下一轮再推一次，服务器答「一致」再补上），不必为它开事务。服务器保留自己那份的行（`serverRows`）这时不碰，
    /// 等服务器通知来了那次拉取（开着时也拉）或关掉后那一轮。连接自带锁、事务整段持锁（`SQLiteDB`），别的线程插不进来。
    public static func recordPushed(_ db: SQLiteDB, pushed: [SyncWire.RowChange], response: SyncWire.PushResponse) throws {
        var byKey: [Key: SyncWire.RowChange] = [:]
        for c in pushed { byKey[Key(table: c.table, rowId: c.rowId)] = c }
        for r in response.results {
            let k = Key(table: r.table, rowId: r.rowId)
            guard let c = byKey[k], SyncRows.isSynced(table: c.table) else { continue }
            switch r.outcome {
            case .applied, .unchanged:
                let fp = c.op == .delete ? nil
                    : SyncRows.fingerprint(table: c.table, row: c.row.map(SyncWire.sqliteRow))
                try setBase(db, k, fp)
            case .keptServer, .skippedOrphan, .skippedClash, .missingFile:
                break
            }
        }
    }

    // MARK: - 拉下来的行

    public struct PullReport: Equatable {
        /// 本机有没推上去的改动、服务器又改了同一行：按冲突规则处理掉的那几处（`.source` = 服务器那份）。
        /// 只给结构化结果，给人看的话由 App 拼（`ServerSyncCoordinator.describe`；本模块服务器也编，用不了 `L()`）。
        public var conflicts: [MirrorDiff.Conflict] = []
        /// 父行不在、没写成的行（基线没动，下一轮再说）。
        public var skipped = 0

        public init(conflicts: [MirrorDiff.Conflict] = [], skipped: Int = 0) {
            self.conflicts = conflicts
            self.skipped = skipped
        }
    }

    /// 应用拉下来的行。🔴 一次拉取的**全部页攒齐了再调**：父行和子行可能分在不同页（父行后来又改过，
    /// 修订号比子行大），分批写会把子行当孤儿丢掉。
    @discardableResult
    public static func applyPulled(_ db: SQLiteDB, folder: URL, rows: [SyncWire.PulledRow]) throws -> PullReport {
        guard !rows.isEmpty else { return PullReport() }
        var latest: [Key: SyncWire.PulledRow] = [:]
        for r in rows {
            let k = Key(table: r.table, rowId: r.rowId)
            if latest[k].map({ $0.rev <= r.rev }) ?? true { latest[k] = r }
        }
        // 三方判定表：base = 本机基线（只查拉下来的这几行），mine = 本机现状，theirs = 服务器
        var mine: MirrorDiff.Snapshot = [:], theirs: MirrorDiff.Snapshot = [:]
        var idsByTable: [String: [String]] = [:]
        for (k, r) in latest where MirrorFp.spec(k.table) != nil {
            if k.table == "meta", !MirrorFp.syncedMetaKeys.contains(k.rowId) { continue }
            idsByTable[k.table, default: []].append(k.rowId)
            if !r.deleted, let row = r.row { theirs[k.table, default: [:]][k.rowId] = SyncWire.sqliteRow(row) }
        }
        let b: MirrorDiff.Base = try MirrorStore.syncBase(db, keys: idsByTable)
        for (table, ids) in idsByTable { mine[table] = try SyncRows.fetch(db, spec: MirrorFp.spec(table)!, ids: ids) }
        let plan = MirrorDiff.compute(base: b, mine: mine, theirs: theirs)
        let localWins = Set(plan.changes(to: .source).map { Key(table: $0.table, rowId: $0.rowId) })

        var report = PullReport(conflicts: plan.conflicts)
        try db.transaction {
            var applied = MirrorApply.Result()
            try MirrorApply.write(db, plan.changes(to: .mirror), result: &applied, side: .mirror)
            _ = try MirrorApply.writeLastOpened(db, plan.lastOpenedMerges)
            for (table, ids) in idsByTable {
                for id in ids {
                    let k = Key(table: table, rowId: id)
                    let r = latest[k]!
                    let serverFp = r.deleted ? nil : SyncRows.fingerprint(table: table, row: r.row.map(SyncWire.sqliteRow))
                    let localFp = SyncRows.fingerprint(table: table, row: try SyncRows.fetch(db, table: table, rowId: id))
                    if localFp == serverFp || localWins.contains(k) {
                        try setBase(db, k, serverFp)
                    } else {
                        report.skipped += 1
                    }
                }
            }
            // 通道表
            for (k, r) in latest where SyncRows.channelTables.contains(k.table) {
                guard !r.deleted, let wire = r.row else { continue }   // 通道表的删除不传播
                let row = SyncWire.sqliteRow(wire)
                switch k.table {
                case SyncRows.alignTable:
                    let server = row["updated_at"] as? String ?? ""
                    let local = try SyncRows.fetch(db, table: k.table, rowId: k.rowId)?["updated_at"] as? String
                    if local == nil || server > local! {
                        try SyncRows.writeChannelRow(db, table: k.table, row: row, mode: .replace)
                    }
                    try setBase(db, k, server)   // 本机更新的话基线 ≠ 本机，下一轮推上去
                default:
                    try SyncRows.writeChannelRow(db, table: k.table, row: row, mode: .ignoreIfPresent)
                    try setBase(db, k, "")
                }
            }
        }
        return report
    }

    /// 从 [since] 起把服务器上的改动**全部页攒齐**（父行和子行可能分在不同页，必须攒齐了再 `applyPulled`）。
    /// 返回行 + 服务器现在的修订号（没有新行也会返回，`pulledRev` 要跟着走）。`keep` = 逐页筛掉不要的行（补拉只留那几张表）。
    /// 按修订号分页拉取只有这一份循环（清理方案 63.5，原来五处各写一遍）。
    public static func fetchPulled(since start: UInt64, keep: (SyncWire.PulledRow) -> Bool = { _ in true },
                            pull: (UInt64) async throws -> SyncWire.PullResponse) async throws -> (rows: [SyncWire.PulledRow], head: UInt64) {
        var since = start
        var acc: [SyncWire.PulledRow] = []
        while true {
            let page = try await pull(since)
            acc += page.rows.filter(keep)
            if page.more, let last = page.rows.last { since = last.rev } else { since = max(since, page.head); break }
        }
        return (acc, since)
    }

    // MARK: - 一轮

    public struct RoundReport: Equatable {
        public var pushed = 0
        public var pulled = 0
        public var push: SyncWire.PushResponse = SyncWire.PushResponse(head: 0, results: [], conflicts: [])
        public var pull: PullReport = PullReport()

        public init(
            pushed: Int = 0,
            pulled: Int = 0,
            push: SyncWire.PushResponse = SyncWire.PushResponse(head: 0, results: [], conflicts: []),
            pull: PullReport = PullReport()
        ) {
            self.pushed = pushed
            self.pulled = pulled
            self.push = push
            self.pull = pull
        }
    }

    /// 一轮同步：推本地改动 → 拉服务器的改动（全部页攒齐）→ 应用 → 记下拉到的修订号。
    /// 传输由调用方给（App 走 HTTP；服务器测试直接调服务器）。被取消时停在下一次网络等待上：推送成功而基线没记上的，
    /// 下一轮再推一次、服务器答「一致」即补上；拉下来还没应用的，修订号没记，下一轮重拉。
    public static func roundAsync(_ db: SQLiteDB, folder: URL, schemaVersion: Int = LibraryStore.schemaVersion,
                           beforePush: ([SyncWire.RowChange]) async throws -> Void = { _ in },
                           push: (SyncWire.PushRequest) async throws -> SyncWire.PushResponse,
                           pull: (UInt64) async throws -> SyncWire.PullResponse) async throws -> RoundReport {
        var rep = RoundReport()
        let changes = try localChanges(db, folder: folder)
        if !changes.isEmpty {
            try await beforePush(changes)
            let resp = try await push(SyncWire.PushRequest(schemaVersion: schemaVersion, changes: changes))
            try applyPushResponse(db, folder: folder, pushed: changes, response: resp)
            rep.pushed = changes.count
            rep.push = resp
        }
        let (rows, head) = try await fetchPulled(since: pulledRev(db), pull: pull)
        try Task.checkCancellation()
        rep.pull = try applyPulled(db, folder: folder, rows: rows)
        rep.pulled = rows.count
        try setPulledRev(db, head)
        return rep
    }
}
