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
    public var description: String {
        switch self {
        case .open(let m): return "SQLite open: \(m)"
        case .prepare(let m): return "SQLite prepare: \(m)"
        case .step(let m): return "SQLite step: \(m)"
        case .exec(let m): return "SQLite exec: \(m)"
        }
    }
}

/// 极简 SQLite 封装（系统 libsqlite3，无第三方依赖）。
///
/// 🔴 **每条语句在实例自己的锁里跑**（2026-09-01 加）。原先这里写着「非线程安全，只在主线程用」，
/// 而离线镜像功能从一开始就在后台线程上用主线程那条连接（建镜像、干跑、合并写入都是）。
/// 后果不是"偶尔读到旧数据"，是**连接自己的 lookaside 分配器被写坏**，然后在之后某一次
/// 毫不相干的 `prepare` 上崩掉——用户实测拿到的就是这个：主线程渲染侧栏右键菜单时
/// `EXC_BAD_ACCESS in sqlite3DbMallocRawNNTyped`，堆栈里连第二个碰 SQLite 的线程都没有
/// （因为写坏它的那次早就跑完了）。
///
/// 锁**按语句粒度**，不覆盖整个事务：覆盖事务的话，合并期间主线程一渲染就得等到 COMMIT，
/// 几秒的界面冻结换掉一个崩溃不划算。代价是别的线程能读到事务里未提交的中间态——
/// 这里的并发读者只有界面显示，认。
///
/// 这不是"可以随便跨线程用"的许可：想同时**写**同一个库仍然违反
/// `WorkspaceRegistry` 那条「同一路径同一实例」红线，锁只保证不炸，保证不了语义。
public final class SQLiteDB {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()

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

    /// **显式**关闭连接（幂等）。关闭后所有读写抛 `.exec("database is closed")`
    /// ——上层一律 `try?`，于是自动退化成 no-op。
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

    /// 取仍可用的连接句柄；已关闭则抛错（调用方的 `try?` 会把它变成 no-op）。
    private func handle() throws -> OpaquePointer {
        guard let db else { throw SQLiteError.exec("database is closed") }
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

    /// 事务包裹；body 抛错则回滚。
    /// 整段持着本连接的锁跑一个短事务：期间别的线程的语句都等着，插不进这个事务。
    /// 返回 false = 没开成（这条连接上已经有别人开着的事务——锁只按语句粒度，事务可能横跨别的线程），
    /// 调用方退回逐条写，别丢数据。body 里的单条失败由调用方自己 `try?` 吞掉；COMMIT 失败则回滚并抛出。
    /// 用在主线程上的小批量写（落库对账一次几十上百行，`LibraryStore.writeNotesBatch`）：一次提交代替上百次。
    public func exclusiveTransaction(_ body: () throws -> Void) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        let db = try handle()
        guard sqlite3_get_autocommit(db) != 0 else { return false }
        try exec("BEGIN;")
        do { try body(); try exec("COMMIT;") }
        catch { try? exec("ROLLBACK;"); throw error }
        return true
    }

    public func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN;")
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
