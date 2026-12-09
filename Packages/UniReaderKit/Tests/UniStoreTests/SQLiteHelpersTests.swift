import Foundation
import Testing
@testable import UniStore

/// SQL 小工具（`SQLiteHelpers.swift`，清理方案第 63.1 项）：原来各处手写，现在一份，这里把口径钉住。
@Suite struct SQLiteHelpersTests {
    private func withDB(_ body: (SQLiteDB, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sqlite-h-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try SQLiteDB(path: dir.appendingPathComponent("t.sqlite").path)
        defer { db.close() }
        try body(db, dir)
    }

    @Test func placeholdersAndChunks() {
        #expect(SQLiteDB.placeholders(3) == "?,?,?")
        #expect(SQLiteDB.placeholders(1) == "?")
        #expect(SQLiteDB.placeholders(0) == "")
        #expect(SQLiteDB.chunked(Array(0..<1201)).map(\.count) == [500, 500, 201])
        #expect(SQLiteDB.chunked([Int]()).isEmpty)
        #expect(SQLiteDB.chunked([1, 2, 3], size: 2) == [[1, 2], [3]])
    }

    @Test func tablesAndColumns() throws {
        try withDB { db, dir in
            try db.exec("CREATE TABLE note(id TEXT PRIMARY KEY, body TEXT, kind INTEGER); CREATE TABLE \"odd name\"(a);")
            #expect(try db.columns(of: "note") == ["id", "body", "kind"], "按建表顺序")
            #expect(try db.columns(of: "missing").isEmpty, "表不在 = 空")
            #expect(try db.columns(of: "odd name") == ["a"], "表名带空格也认（加了引号）")
            #expect(try db.hasTable("note") && !(try db.hasTable("missing")))
            #expect(try db.tableNames() == ["note", "odd name"])

            // ATTACH 进来的库
            let other = dir.appendingPathComponent("o.sqlite").path
            try db.run("ATTACH DATABASE ? AS snap", [.text(other)])
            try db.exec("CREATE TABLE snap.item(x, y)")
            #expect(try db.hasTable("item", schema: "snap") && !(try db.hasTable("item")))
            #expect(try db.columns(of: "item", schema: "snap") == ["x", "y"])
            #expect(try db.tableNames(schema: "snap") == ["item"])
        }
    }

    @Test func metaReadAndWrite() throws {
        try withDB { db, _ in
            try db.exec("CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)")
            #expect(try db.metaValue("workspace_name") == nil, "没有这个键 = nil")
            try db.setMetaValue("workspace_name", "408")
            #expect(try db.metaValue("workspace_name") == "408")
            try db.setMetaValue("workspace_name", "408 复习")
            #expect(try db.metaValue("workspace_name") == "408 复习", "有就覆盖")
            #expect(try db.query("SELECT COUNT(*) FROM meta", row: { $0.int64(0) }).first == 1, "覆盖不多出一行")
        }
    }

    @Test func valueFromQueryResult() throws {
        try withDB { db, _ in
            try db.exec("CREATE TABLE t(s, i, d, b, n)")
            try db.run("INSERT INTO t VALUES(?,?,?,?,?)", [.text("字"), .int(7), .double(1.5), .blob(Data([1, 2])), .null])
            let row = try #require(try db.query("SELECT * FROM t").first)
            // 原样写进另一张表再读回来：按列通用复制（回收站 / 同步）靠的就是这一步不走样
            try db.exec("CREATE TABLE u(s, i, d, b, n)")
            let cols = ["s", "i", "d", "b", "n"]
            try db.run("INSERT INTO u VALUES(\(SQLiteDB.placeholders(cols.count)))", cols.map { SQLiteDB.Value(any: row[$0]) })
            let back = try #require(try db.query("SELECT typeof(s), typeof(i), typeof(d), typeof(b), typeof(n) FROM u",
                                                 row: { r in (0..<5).map { r.text(Int32($0)) } }).first)
            #expect(back == ["text", "integer", "real", "blob", "null"])
            if case .int(let n) = SQLiteDB.Value(any: 3) { #expect(n == 3) } else { Issue.record("Int → .int") }
        }
    }
}
