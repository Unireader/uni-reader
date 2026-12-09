import Foundation
import Testing
@testable import UniStore

/// 工作区库的结构（`LibrarySchema`，清理方案第 63.2 项）：
/// 1. 与安卓 `Schema.kt` 逐字相同（建表语句、补列清单、版本号）——原来只靠人看（`data-sync-server.md` F.4）；
/// 2. 老库一路补列上来，和新建的库列一样；
/// 3. Mac 私有的那几条确实在、名字认得出。
@Suite struct LibrarySchemaTests {
    /// 安卓的 `Schema.kt`（安卓是独立 git 仓库，主仓库的 CI 上没有这个目录：那里这条跳过，本机 `check.sh` 照跑）。
    static let androidSchema = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("android/app/src/main/java/com/xvan/unireader/local/store/Schema.kt")

    private static func normalized(_ sql: String) -> String {
        sql.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: androidSchema.path), "没有安卓子仓库"))
    func matchesAndroidSchema() throws {
        let kt = try String(contentsOf: Self.androidSchema, encoding: .utf8)

        // 安卓里的建表 / 建索引语句：三引号块和普通字符串里以 CREATE 开头的
        var android: [String] = []
        let tripled = try NSRegularExpression(pattern: "\"\"\"(.*?)\"\"\"", options: [.dotMatchesLineSeparators])
        let single = try NSRegularExpression(pattern: "\"(CREATE [^\"\\n]*)\"")
        let ns = kt as NSString
        for m in tripled.matches(in: kt, range: NSRange(location: 0, length: ns.length)) {
            let s = Self.normalized(ns.substring(with: m.range(at: 1)))
            if s.hasPrefix("CREATE ") { android.append(s) }
        }
        let withoutTripled = tripled.stringByReplacingMatches(in: kt, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        let ns2 = withoutTripled as NSString
        for m in single.matches(in: withoutTripled, range: NSRange(location: 0, length: ns2.length)) {
            android.append(Self.normalized(ns2.substring(with: m.range(at: 1))))
        }
        #expect(android.count > 30, "从 Schema.kt 认出了 \(android.count) 条语句")
        #expect(Set(android).count == android.count, "安卓没有重复的语句")

        let mac = LibrarySchema.createStatements
            .filter { !LibrarySchema.macOnly.contains(LibrarySchema.objectName($0) ?? "") }
            .map(Self.normalized)
        let onlyMac = Set(mac).subtracting(android), onlyAndroid = Set(android).subtracting(mac)
        #expect(onlyMac.isEmpty, "Mac 有、安卓没有（或不一样）：\(onlyMac.sorted())")
        #expect(onlyAndroid.isEmpty, "安卓有、Mac 没有（或不一样）：\(onlyAndroid.sorted())")

        // 补列清单：逐条同序
        let triple = try NSRegularExpression(pattern: "Triple\\(\"(\\w+)\", \"(\\w+)\", \"([^\"]*)\"\\)")
        let androidCols = triple.matches(in: kt, range: NSRange(location: 0, length: ns.length)).map { m in
            [1, 2, 3].map { i in ns.substring(with: m.range(at: i)) }
        }
        #expect(androidCols == LibrarySchema.addedColumns.map { [$0.table, $0.column, $0.decl] }, "补列清单逐条同序")

        // 版本号
        let ver = try NSRegularExpression(pattern: "const val VERSION = (\\d+)")
        let v = ver.firstMatch(in: kt, range: NSRange(location: 0, length: ns.length)).map { Int(ns.substring(with: $0.range(at: 1))) }
        #expect(v == LibrarySchema.version, "版本号同步：安卓 \(String(describing: v))，Mac \(LibrarySchema.version)")
    }

    @Test func macOnlyStatementsExist() {
        let names = LibrarySchema.createStatements.compactMap(LibrarySchema.objectName)
        #expect(Set(names).count == names.count, "每条语句建的东西名字不重复")
        #expect(LibrarySchema.macOnly.isSubset(of: Set(names)), "Mac 私有的那几条都在")
        #expect(LibrarySchema.objectName("CREATE UNIQUE INDEX IF NOT EXISTS idx_md_doc_path ON md_doc(rel_path)") == "idx_md_doc_path")
        #expect(LibrarySchema.objectName("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)") == "meta")
    }

    /// 各版本的老表（只带当时的列），一路补列上来要和新建的库一模一样（列的集合；列序由 `MirrorFp.specs` 写死，不靠建表顺序）。
    @Test func oldLibraryUpgradesToTheSameColumnsAsANewOne() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("schema-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fresh = root.appendingPathComponent("fresh"), old = root.appendingPathComponent("old")
        for f in [fresh, old] { try FileManager.default.createDirectory(at: f.appendingPathComponent("UniReader"), withIntermediateDirectories: true) }

        let raw = try SQLiteDB(path: old.appendingPathComponent("UniReader/library.sqlite").path)
        try raw.exec("""
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
        INSERT INTO meta VALUES ('schema_version', '1');
        CREATE TABLE document (id TEXT PRIMARY KEY, title TEXT NOT NULL, page_count INTEGER NOT NULL,
          added_at TEXT NOT NULL, last_opened_at TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE variant (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          content_hash TEXT NOT NULL UNIQUE, page_count INTEGER NOT NULL, added_at TEXT NOT NULL);
        CREATE TABLE location (id TEXT PRIMARY KEY, variant_id TEXT NOT NULL REFERENCES variant(id) ON DELETE CASCADE,
          path TEXT NOT NULL, is_valid INTEGER NOT NULL DEFAULT 1, last_validated_at TEXT);
        CREATE TABLE note (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL, page INTEGER NOT NULL,
          anchor_x REAL NOT NULL, anchor_y REAL NOT NULL, anchor_w REAL NOT NULL, anchor_h REAL NOT NULL,
          payload BLOB NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
        CREATE TABLE scratch_pad (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          title TEXT NOT NULL DEFAULT '', anchor_page INTEGER NOT NULL DEFAULT 0,
          anchor_x REAL NOT NULL DEFAULT 0, anchor_y REAL NOT NULL DEFAULT 0,
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)', created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
        CREATE TABLE board_note (id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '',
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)', pattern TEXT NOT NULL DEFAULT 'dots',
          group_name TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL, last_opened_at TEXT);
        CREATE TABLE board_item (id TEXT PRIMARY KEY, board_id TEXT NOT NULL REFERENCES board_note(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL, x REAL NOT NULL, y REAL NOT NULL, w REAL NOT NULL, h REAL NOT NULL,
          payload BLOB NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
        CREATE TABLE exercise (id TEXT PRIMARY KEY, document_id TEXT REFERENCES document(id) ON DELETE CASCADE,
          page INTEGER, seq INTEGER NOT NULL DEFAULT 0, kind INTEGER NOT NULL DEFAULT 0, number TEXT NOT NULL DEFAULT '',
          section TEXT NOT NULL DEFAULT '', payload BLOB NOT NULL, starred INTEGER NOT NULL DEFAULT 0,
          wrong INTEGER NOT NULL DEFAULT 0, source TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
        CREATE TABLE exercise_attempt (id TEXT PRIMARY KEY, exercise_id TEXT NOT NULL REFERENCES exercise(id) ON DELETE CASCADE,
          answer TEXT NOT NULL, correct INTEGER, elapsed_ms INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
        """)
        raw.close()

        for f in [fresh, old] { try LibraryStore(workspaceFolder: f).close() }

        func columns(_ folder: URL) throws -> [String: Set<String>] {
            let db = try SQLiteDB(readOnlyPath: folder.appendingPathComponent("UniReader/library.sqlite").path)
            defer { db.close() }
            var out: [String: Set<String>] = [:]
            for t in try db.tableNames() { out[t] = Set(try db.columns(of: t)) }
            return out
        }
        let f = try columns(fresh), o = try columns(old)
        #expect(Set(f.keys) == Set(o.keys), "表一样多")
        for (t, cols) in f {
            #expect(o[t] == cols, "\(t)：补列上来的 \(o[t]?.sorted() ?? []) ≠ 新建的 \(cols.sorted())")
        }
        for c in LibrarySchema.addedColumns {
            #expect(f[c.table]?.contains(c.column) == true, "补的列新建的库里也有：\(c.table).\(c.column)")
        }
        let v = try SQLiteDB(readOnlyPath: old.appendingPathComponent("UniReader/library.sqlite").path)
        defer { v.close() }
        #expect(try v.metaValue("schema_version") == String(LibrarySchema.version), "老库升到本版本")
    }
}
