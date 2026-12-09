import Foundation
import Testing
@testable import UniStore

/// 按列名读一行（`SQLiteDB.NamedRow`）与行 → 模型（`LibraryRows.swift`，清理方案第 63.3 项）。
/// 原来按字典取 `r["x"] as? String ?? ""`：列名写错静默成默认值；时间认不出就当成「现在」。
@Suite struct NamedRowTests {
    private func withDB(_ body: (SQLiteDB) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("named-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try SQLiteDB(path: dir.appendingPathComponent("t.sqlite").path)
        defer { db.close() }
        try db.exec("""
        CREATE TABLE t(s TEXT, i INTEGER, d REAL, b BLOB, at TEXT, n TEXT);
        INSERT INTO t VALUES('字', 7, 1.5, x'0102', '2026-12-09T08:00:00.000Z', NULL);
        """)
        try body(db)
    }

    @Test func readsByNameAndThrowsOnAMissingColumn() throws {
        try withDB { db in
            let r = try db.query("SELECT * FROM t", named: { r in
                (try r.text("s"), try r.int("i"), try r.double("d"), try r.blob("b"), try r.date("at"))
            }).first
            #expect(r?.0 == "字" && r?.1 == 7 && r?.2 == 1.5 && r?.3 == Data([1, 2]))
            #expect(r?.4 == ISO.date("2026-12-09T08:00:00.000Z"))

            #expect(throws: SQLiteError.self, "列名写错 / SELECT 漏了：抛错，不再静默成默认值") {
                _ = try db.query("SELECT s FROM t", named: { try $0.text("i") })
            }
            #expect(throws: SQLiteError.self) { _ = try db.query("SELECT * FROM t", named: { try $0.text("typo") }) }
        }
    }

    @Test func nullableColumns() throws {
        try withDB { db in
            let r = try #require(try db.query("SELECT * FROM t", named: { r in
                (try r.optionalText("n"), try r.optionalInt("n"), try r.optionalBool("n"), try r.optionalDate("n"),
                 try r.nonEmptyBlob("n"), try r.optionalText("s"), try r.optionalInt("i"), try r.isNull("n"))
            }).first)
            #expect(r.0 == nil && r.1 == nil && r.2 == nil && r.3 == nil && r.4 == nil && r.7, "NULL = nil")
            #expect(r.5 == "字" && r.6 == 7, "有值照读")
            try db.run("UPDATE t SET b = x''")
            #expect(try db.query("SELECT b FROM t", named: { try $0.nonEmptyBlob("b") }).first == .some(nil), "空 BLOB 也当没有")
        }
    }

    @Test func anUnreadableTimeIsStableNotNow() throws {
        try withDB { db in
            try db.run("UPDATE t SET at = '昨天下午'")
            let d = try db.query("SELECT at FROM t", named: { try $0.date("at") }).first
            #expect(d == Date(timeIntervalSince1970: 0), "认不出的时间当成 1970-01-01（原来是「现在」，每次读都变）")
            try db.run("UPDATE t SET n = ''")
            #expect(try db.query("SELECT n FROM t", named: { try $0.optionalDate("n") }).first == .some(nil), "可空时间列的空串 = nil")
        }
    }

    /// 真库里一行时间写坏了的文档：读出来是 1970，而且两次读一样（原来两次读出两个不同的「现在」）。
    @Test func documentWithABrokenTimestamp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("named-ws-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LibraryStore(workspaceFolder: dir)
        defer { store.close() }
        do {
            let db = store.connection
            try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at) VALUES('D1','书',3,'坏的','2026-12-09T08:00:00.000Z')")
        }
        let a = try #require(try store.document(id: "D1"))
        let b = try #require(try store.document(id: "D1"))
        #expect(a.addedAt == Date(timeIntervalSince1970: 0) && a.addedAt == b.addedAt)
        #expect(a.lastOpenedAt == ISO.date("2026-12-09T08:00:00.000Z"))
        #expect(a.title == "书" && a.pageCount == 3 && a.readZoom == 1 && !a.canvasMode, "列默认值来自建表语句，不来自映射代码")
    }

    /// 每个模型的 `init(row:)` 只读它那张表真有的列：每张表塞一行（按列的类型给值），再用对应的映射读一遍。
    /// 列名写错的映射在这里当场抛 `.noSuchColumn`。
    @Test func everyModelReadsOnlyColumnsItsTableHas() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("named-all-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LibraryStore(workspaceFolder: dir)
        defer { store.close() }
        do {
            let db = store.connection
            try db.exec("PRAGMA foreign_keys=OFF")
            defer { try? db.exec("PRAGMA foreign_keys=ON") }
            func fill(_ table: String) throws {
                let info = try db.query("PRAGMA table_info(\(table))")
                let cols = info.compactMap { $0["name"] as? String }
                let vals: [SQLiteDB.Value] = info.map { c in
                    let name = c["name"] as? String ?? "", type = (c["type"] as? String ?? "").uppercased()
                    if type.contains("INT") { return .int(1) }
                    if type.contains("REAL") { return .double(1) }
                    if type.contains("BLOB") { return .blob(Data([1])) }
                    return .text(name.hasSuffix("_at") ? "2026-12-09T08:00:00.000Z" : "x")
                }
                try db.run("INSERT INTO \(table)(\(cols.joined(separator: ","))) VALUES(\(SQLiteDB.placeholders(cols.count)))", vals)
            }
            func check<T>(_ table: String, _ map: (SQLiteDB.NamedRow) throws -> T) throws {
                try fill(table)
                #expect(try db.query("SELECT * FROM \(table)", named: map).count == 1, "\(table)")
            }
            try check("document", LibDocument.init(row:))
            try check("md_doc", LibMarkdownDoc.init(row:))
            try check("variant", LibVariant.init(row:))
            try check("location", LibLocation.init(row:))
            try check("note", LibNote.init(row:))
            try check("ink_layer", LibInkLayer.init(row:))
            try check("scratch_pad", LibScratchPad.init(row:))
            try check("board_note", LibBoard.init(row:))
            try check("board_item", LibBoardItem.init(row:))
            try check("board_page", LibBoardPage.init(row:))
            try check("exercise", LibExercise.init(row:))
            try check("exercise_attempt", LibExerciseAttempt.init(row:))
            try check("web_doc", LibWebDoc.init(row:))
            try check("image", LibImage.init(row:))
            try check("page_align", PageAlignRow.init(row:))
            try check("ocr_page", OCRPage.init(row:))
            try check("agent_context", LibAgentContext.init(row:))
            try check("agent_memory", LibAgentMemory.init(row:))
            try check("agent_turn", LibAgentTurn.init(row:))
            try check("schedule_plan", LibSchedulePlan.init(row:))
            try check("schedule_item", LibScheduleItem.init(row:))
        }
    }
}
