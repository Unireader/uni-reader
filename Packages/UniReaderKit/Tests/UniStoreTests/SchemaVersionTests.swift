import Foundation
import Testing
@testable import UniStore

/// P0-5（`docs/CLEANUP-PLAN.md`）：库的结构版本只升不降；比本版本新的库不碰；升级要么整体成功、要么整体不做。
/// 原来 `migrate()` 末尾无条件写 `schema_version = 本版本`（旧版 App 打开新库会把版本号改小），整段升级也不在事务里。
/// 与安卓（`Schema.kt` 只在更低时写）、服务器（`HostedWorkspace.install` 拒收更新的库）同一条规则。
@Suite struct SchemaVersionTests {

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("schema-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("UniReader"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func rawVersion(_ folder: URL) throws -> String? {
        let db = try SQLiteDB(path: folder.appendingPathComponent("UniReader/library.sqlite").path)
        defer { db.close() }
        return try db.query("SELECT value FROM meta WHERE key='schema_version'").first?["value"] as? String
    }

    private func tableExists(_ folder: URL, _ name: String) throws -> Bool {
        let db = try SQLiteDB(path: folder.appendingPathComponent("UniReader/library.sqlite").path)
        defer { db.close() }
        return try !db.query("SELECT name FROM sqlite_master WHERE type='table' AND name=?", [.text(name)]).isEmpty
    }

    @Test func newerLibraryIsRejectedAndLeftUntouched() throws {
        try withFolder { dir in
            do {
                let store = try LibraryStore(workspaceFolder: dir)
                try store.setMeta("schema_version", "99")
                store.close()
            }
            #expect(throws: LibraryStoreError.newerSchema(found: 99, supported: LibraryStore.schemaVersion)) {
                _ = try LibraryStore(workspaceFolder: dir)
            }
            #expect(try rawVersion(dir) == "99")
        }
    }

    @Test func failedUpgradeLeavesTheLibraryAsItWas() throws {
        try withFolder { dir in
            // 一个 v1 的「旧库」，里面有个和后来的表同名的视图：升级到给 web_kv 建索引那一步会失败（视图不能建索引）
            do {
                let db = try SQLiteDB(path: dir.appendingPathComponent("UniReader/library.sqlite").path)
                try db.exec("""
                CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
                INSERT INTO meta VALUES ('schema_version', '1');
                CREATE VIEW web_kv AS SELECT 1 AS id, 1 AS web_id;
                """)
                db.close()
            }
            #expect(throws: (any Error).self) { _ = try LibraryStore(workspaceFolder: dir) }
            #expect(try rawVersion(dir) == "1")
            #expect(try !tableExists(dir, "document"), "半路失败：前面建的表也要退回去")
        }
    }
}
