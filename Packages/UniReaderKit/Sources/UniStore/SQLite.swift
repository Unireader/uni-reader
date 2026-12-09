import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite   // Linux 上的服务器：静态编译没有系统 libsqlite3 可链，SQLite 随包编进去
#endif

// SQLite 要求 bind text/blob 时若不自带析构，需用 TRANSIENT 让其立即拷贝缓冲。
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteError: Error, CustomStringConvertible {
    case open(String), prepare(String), step(String), exec(String)
    /// 连接已经关了（关工作区之后还有人来读写）。单列出来，别和真的写失败混在一起（清理方案 P0-3）。
    case closed
    /// 按列名读一行时，查询结果里没有这一列（列名写错 / SELECT 漏了它）。是写代码的错，不是数据的错（清理方案 63.3）。
    case noSuchColumn(String)
    public var description: String {
        switch self {
        case .open(let m): return "SQLite open: \(m)"
        case .prepare(let m): return "SQLite prepare: \(m)"
        case .step(let m): return "SQLite step: \(m)"
        case .exec(let m): return "SQLite exec: \(m)"
        case .closed: return "SQLite: database is closed"
        case .noSuchColumn(let c): return "SQLite: no column named \(c) in the result"
        }
    }
}

/// 极简 SQLite 封装（系统 libsqlite3，无第三方依赖）。
///
/// **连接与事务的规矩**（清理方案 P0-1，2026-12-05；`docs/agents/PITFALLS.md`「工作区库」）：
/// - 一个实例 = 一条连接，自带一把锁。**每条语句、每个事务都在锁里整段跑完**：事务从 BEGIN 到 COMMIT
///   一直持锁，别的线程的语句和事务排在它后面，既插不进它的事务、也不会被它回滚带走。
/// - 写事务一律 `BEGIN IMMEDIATE`：一开始就拿库的写锁。两条连接同时要写时在 `busy_timeout` 里排队，
///   不会出现「事务里先读后写、读完对方提交了 → 这边再写时 SQLite 直接报忙」。
/// - **长时间的后台活不占界面那条连接**：整理笔迹、离线副本合并之类开自己的连接（`LibraryStore.openBackgroundConnection`），
///   每批一个短事务。否则界面那条连接被持锁几秒，主线程一读库就卡住。
///
/// 来历：2026-09-01 前这里写着「非线程安全，只在主线程用」，离线镜像却在后台线程上用主线程那条连接，
/// 连接自己的分配器被写坏，之后在毫不相干的 `prepare` 上崩（`EXC_BAD_ACCESS in sqlite3DbMallocRawNNTyped`），
/// 于是加了锁——但当时只按单条语句加：别的线程的写会落进正在进行的事务、随它回滚（P0-1 修掉的就是这个）。
public final class SQLiteDB: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var expectsMainThread = false
    private var offMainCount = 0

    /// 这条连接的事务只该在主线程开（App 里界面那条，见类型说明第三条）。打开后，在别的线程开的事务照常执行，
    /// 但记一笔、第一次打一行日志带调用栈；自测核对 `offMainTransactions == 0`（清理方案 P0-1 / P0-2）。
    public func expectMainThreadTransactions() {
        lock.lock(); defer { lock.unlock() }
        expectsMainThread = true
    }

    /// 在主线程以外开过几次事务（见 `expectMainThreadTransactions`）。
    public var offMainTransactions: Int {
        lock.lock(); defer { lock.unlock() }
        return offMainCount
    }

    /// 绑定值类型。
    public enum Value {
        case text(String), int(Int64), double(Double), blob(Data), null
    }

    public init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw SQLiteError.open(msg)
        }
        db = handle
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA foreign_keys=ON;")
    }

    /// 只读连接（备份快照用，见 `LibraryStore.snapshotInto`）：不建库、不动 `journal_mode`（WAL 写在库文件里，读连接照用）。
    /// 和写连接是两个句柄、两把锁：在它上面跑的长语句不挡写连接上的读写（WAL 下读不挡写）。
    public init(readOnlyPath path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw SQLiteError.open(msg)
        }
        db = handle
        sqlite3_busy_timeout(db, 3000)
    }

    deinit { close() }

    /// **显式**关闭连接（幂等）。关闭后所有读写抛 `.closed`（与真的读写失败分开，调用方据此决定要不要报给用户）。
    ///
    /// ⚠️ 光有 `deinit` 不够：这个连接的释放最终挂在 SwiftUI 的 `@State` 上，关窗后何时释放没有保证；
    /// 而只要 `library.sqlite` 的 fd 还开着，工作区所在的**可移动硬盘就弹不出去**（Finder 报
    /// 「磁盘正在使用中」），用户只能退出整个 app 才能弹。谁来调见 `WorkspaceRegistry.maybeTeardown`。
    public func close() {
        lock.lock(); defer { lock.unlock() }   // 别在另一个线程正跑语句时把句柄拆了
        guard let handle = db else { return }
        db = nil
        sqlite3_close_v2(handle)   // _v2：即便还有未 finalize 的语句也会在其释放后自动收尾
    }

    /// 取仍可用的连接句柄；已关闭则抛 `.closed`。
    private func handle() throws -> OpaquePointer {
        guard let db else { throw SQLiteError.closed }
        return db
    }

    /// 执行不带参数的语句（DDL / PRAGMA / 多条语句）。
    public func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        let db = try handle()
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw SQLiteError.exec(msg)
        }
    }

    /// 这条连接自打开以来改过（插入 / 更新 / 删除）的行数累计。数字变了 = 库被这条连接写过：
    /// 服务器同步用它发现「开着工作区时用户改了东西」，停手一会儿再推（不必每次全量比对）。
    public var totalChanges: Int {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return 0 }
        return Int(sqlite3_total_changes(db))
    }

    /// 写语句（INSERT/UPDATE/DELETE）。
    public func run(_ sql: String, _ params: [Value] = []) throws {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError.step(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// 查询：每行返回 列名→值（String / Int64 / Double / Data / NSNull）。
    public func query(_ sql: String, _ params: [Value] = []) throws -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var rows: [[String: Any]] = []
        let cols = sqlite3_column_count(stmt)
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            var row: [String: Any] = [:]
            for i in 0..<cols {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = sqlite3_column_int64(stmt, i)
                case SQLITE_FLOAT:   row[name] = sqlite3_column_double(stmt, i)
                case SQLITE_TEXT:    row[name] = String(cString: sqlite3_column_text(stmt, i))
                case SQLITE_BLOB:
                    if let p = sqlite3_column_blob(stmt, i) {
                        row[name] = Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
                    } else { row[name] = Data() }
                default: row[name] = NSNull()
                }
            }
            rows.append(row)
            rc = sqlite3_step(stmt)
        }
        try Self.checkDone(rc, stmt)
        return rows
    }

    /// 一条查询走完了没有：`SQLITE_DONE` = 读完；别的（`SQLITE_BUSY` / I/O 错误 / 库损坏…）= 中途出错，**必须抛出**。
    /// 原来循环 `while step == SQLITE_ROW` 结束后不看返回码，出错时把已读到的那几行当成全部结果——
    /// 同步算本机改动时读到半截指纹表，读不到的行会被当成「本机删了」推删除（清理方案 P0-4，`SQLiteQueryErrorTests`）。
    private static func checkDone(_ rc: Int32, _ stmt: OpaquePointer?) throws {
        guard rc == SQLITE_DONE else { throw SQLiteError.step(String(cString: sqlite3_errmsg(sqlite3_db_handle(stmt)))) }
    }

    /// 按列位置读的一行（只在 `query(_:_:row:)` 的闭包里有效，别把它存起来）。
    /// 列序 = SELECT 里写的顺序；NULL 读出来是 0 / "" / 空 Data。
    public struct Row {
        fileprivate let stmt: OpaquePointer?
        public func int64(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        public func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        /// 这一列是不是 NULL（上面几个读法把 NULL 读成 0 / ""，分不出「没有」和「是 0」时先问它）。
        public func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
        public func text(_ i: Int32) -> String {
            guard let p = sqlite3_column_text(stmt, i) else { return "" }
            return String(cString: p)
        }
        public func blob(_ i: Int32) -> Data {
            guard let p = sqlite3_column_blob(stmt, i) else { return Data() }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
        }
    }

    /// 查询（免字典版）：每行交给 `row` 闭包按列位置直接取值。**热路径用这个**——上面那个
    /// `[String: Any]` 版每行要为每一列造列名字符串、装箱、插字典，几千行乘十几列就是几万次
    /// 小分配（2026-09-10 开文档「笔迹读库」2616 行 158ms 的大头）。
    public func query<T>(_ sql: String, _ params: [Value] = [], row: (Row) throws -> T) throws -> [T] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            out.append(try row(Row(stmt: stmt)))
            rc = sqlite3_step(stmt)
        }
        try Self.checkDone(rc, stmt)
        return out
    }

    /// 按列名读的一行（只在 `query(_:_:named:)` 的闭包里有效，别把它存起来）。行 → 模型的映射用它（清理方案 63.3）：
    /// - 结果里**没有**这一列就抛 `.noSuchColumn`：原来按字典取 `r["x"] as? String ?? ""`，列名写错 / 类型变了都静默成默认值；
    /// - 声明了 NOT NULL 的列用 `text` / `int` / `double` / `bool` / `blob` / `date`（NULL 读成 "" / 0 / 空 Data）；
    ///   可空的列用 `optional…`（NULL = nil）；
    /// - 时间：认不出的写法记一行日志、当成 1970-01-01（原来当成「现在」：每次打开都变、排序跳到最前，还会被当成刚改过）。
    /// 列名 → 位置每条查询只算一次；比字典版每行每列造字符串、装箱省得多。
    struct NamedRow {
        fileprivate let row: Row
        fileprivate let index: [String: Int32]

        private func col(_ name: String) throws -> Int32 {
            guard let i = index[name] else { throw SQLiteError.noSuchColumn(name) }
            return i
        }
        func isNull(_ name: String) throws -> Bool { row.isNull(try col(name)) }
        func text(_ name: String) throws -> String { row.text(try col(name)) }
        func optionalText(_ name: String) throws -> String? {
            let i = try col(name)
            return row.isNull(i) ? nil : row.text(i)
        }
        func int64(_ name: String) throws -> Int64 { row.int64(try col(name)) }
        func int(_ name: String) throws -> Int { Int(row.int64(try col(name))) }
        func optionalInt(_ name: String) throws -> Int? {
            let i = try col(name)
            return row.isNull(i) ? nil : Int(row.int64(i))
        }
        func double(_ name: String) throws -> Double { row.double(try col(name)) }
        func bool(_ name: String) throws -> Bool { row.int64(try col(name)) != 0 }
        func optionalBool(_ name: String) throws -> Bool? {
            let i = try col(name)
            return row.isNull(i) ? nil : row.int64(i) != 0
        }
        func blob(_ name: String) throws -> Data { row.blob(try col(name)) }
        /// NULL 或空 = nil（二进制点集、手写这类「没有就不写」的列）。
        func nonEmptyBlob(_ name: String) throws -> Data? {
            let d = row.blob(try col(name))
            return d.isEmpty ? nil : d
        }
        /// NOT NULL 的时间列。
        func date(_ name: String) throws -> Date {
            let s = try text(name)
            if let d = ISO.date(s) { return d }
            NSLog("[SQLite] 列 %@ 的时间认不出：%@（当成 1970-01-01）", name, s)
            return Date(timeIntervalSince1970: 0)
        }
        /// 可空的时间列：NULL / 空串 = nil；认不出的写法同 `date`。
        func optionalDate(_ name: String) throws -> Date? {
            guard let s = try optionalText(name), !s.isEmpty else { return nil }
            return try date(name)
        }
    }

    /// 查询（按列名读）：每行交给 `named` 闭包，用列名取值（见 `NamedRow`）。
    func query<T>(_ sql: String, _ params: [Value] = [], named: (NamedRow) throws -> T) throws -> [T] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var index: [String: Int32] = [:]
        for i in 0..<sqlite3_column_count(stmt) where index[String(cString: sqlite3_column_name(stmt, i))] == nil {
            index[String(cString: sqlite3_column_name(stmt, i))] = i
        }
        var out: [T] = []
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            out.append(try named(NamedRow(row: Row(stmt: stmt), index: index)))
            rc = sqlite3_step(stmt)
        }
        try Self.checkDone(rc, stmt)
        return out
    }

    /// 写事务：`body` 抛错或提交失败就回滚并抛出。整段持着本连接的锁（见类型说明）：
    /// 别的线程在此期间的语句和事务都排在后面。`body` 里只用本连接，别在里面等别的线程碰这条连接（会互相等死）；
    /// 同一线程上嵌套调用由 SQLite 报「已在事务中」。
    public func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        if expectsMainThread && !Thread.isMainThread {
            offMainCount += 1
            if offMainCount == 1 {
                NSLog("[SQLite] 界面那条连接在后台线程开了事务（要跑一阵的活该用自己的连接）：\n%@",
                      Thread.callStackSymbols.prefix(12).joined(separator: "\n"))
            }
        }
        try exec("BEGIN IMMEDIATE;")
        do { try body(); try exec("COMMIT;") }
        catch { try? exec("ROLLBACK;"); throw error }
    }

    private func prepare(_ sql: String, _ params: [Value]) throws -> OpaquePointer? {
        let db = try handle()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(db)))
        }
        for (i, v) in params.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .text(let s):   sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .int(let n):    sqlite3_bind_int64(stmt, idx, n)
            case .double(let d): sqlite3_bind_double(stmt, idx, d)
            case .blob(let data):
                if data.isEmpty { sqlite3_bind_zeroblob(stmt, idx, 0) }
                else { data.withUnsafeBytes { _ = sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(data.count), SQLITE_TRANSIENT) } }
            case .null:          sqlite3_bind_null(stmt, idx)
            }
        }
        return stmt
    }
}
