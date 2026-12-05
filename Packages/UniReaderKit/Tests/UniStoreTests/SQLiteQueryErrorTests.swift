import Foundation
import Testing
@testable import UniStore

/// P0-4（`docs/CLEANUP-PLAN.md`）：查询读到一半出错，必须抛出，不能把已读到的那几行当成全部结果。
/// 原来两个 `query` 的循环 `while sqlite3_step(stmt) == SQLITE_ROW` 结束后不看返回码：同步算本机改动时读到半截指纹表，
/// 读不到的行会被当成「本机删了」推删除。
@Suite struct SQLiteQueryErrorTests {

    /// 第 3 行算出 `abs(-9223372036854775808)`（整数溢出 → SQLite 运行时报错），前两行正常。
    private let failsOnThirdRow = "SELECT abs(x - 3 - 9223372036854775807 - 1) FROM t ORDER BY x"

    private func withTable(_ body: (SQLiteDB) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sqlite-q-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try SQLiteDB(path: dir.appendingPathComponent("t.sqlite").path)
        defer { db.close() }
        try db.exec("CREATE TABLE t(x INTEGER); INSERT INTO t VALUES (1), (2), (3), (4);")
        try body(db)
    }

    @Test func dictionaryQueryThrowsWhenAStepFails() throws {
        try withTable { db in
            #expect(throws: SQLiteError.self) { _ = try db.query(failsOnThirdRow) }
        }
    }

    @Test func rowClosureQueryThrowsWhenAStepFails() throws {
        try withTable { db in
            #expect(throws: SQLiteError.self) { _ = try db.query(failsOnThirdRow, row: { $0.int64(0) }) }
        }
    }

    @Test func completeQueryStillReturnsEveryRow() throws {
        try withTable { db in
            let typed = try db.query("SELECT x FROM t ORDER BY x", row: { $0.int64(0) })
            let dicts = try db.query("SELECT x FROM t ORDER BY x")
            #expect(typed == [1, 2, 3, 4])
            #expect(dicts.count == 4)
        }
    }
}
