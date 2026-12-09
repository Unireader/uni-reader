import Foundation
import Testing
@testable import UniStore

/// 对快照库（不经 `LibraryStore` 打开的裸连接）写的那几样共用一份（清理方案 63.4）：
/// `location` 行（离线副本 / 导出 / 上传原来各写一遍 SQL）、网页清单里的文件哈希（上传 / 下载原来各算一遍）。
@Suite struct SnapshotWritersTests {
    @Test func locationAndWebHashesOnASnapshotDB() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LibraryStore(workspaceFolder: dir)
        let (_, v) = try store.findOrCreate(hash: String(repeating: "a", count: 64), title: "书", pageCount: 3, path: "/外面/书.pdf")
        let snap = dir.appendingPathComponent("snap.sqlite")
        try store.vacuumInto(snap.path)
        store.close()

        let db = try SQLiteDB(path: snap.path)
        defer { db.close() }
        let up = try LibraryStore.insertLocation(db, variantId: v.id, path: "PDFs/x.pdf", inWorkspace: true, isRelative: false,
                                                 validatedAt: nil)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try LibraryStore.insertLocation(db, variantId: v.id, path: "PDFs/y.pdf", inWorkspace: true, isRelative: false, validatedAt: now)
        let rows = try db.query("SELECT path, is_valid, in_workspace, is_relative, last_validated_at FROM location WHERE variant_id=? ORDER BY path",
                                [.text(v.id)], row: { r in (r.text(0), r.int64(1), r.int64(2), r.int64(3), r.isNull(4) ? nil : r.text(4)) })
        #expect(rows.count == 3)
        #expect(rows[0].0 == "/外面/书.pdf")
        #expect(rows[1].0 == "PDFs/x.pdf" && rows[1].1 == 1 && rows[1].2 == 1 && rows[1].3 == 0 && rows[1].4 == nil,
                "没核对过 = last_validated_at 为 NULL")
        #expect(rows[2].0 == "PDFs/y.pdf" && rows[2].4 == ISO.string(now))
        #expect(up.isValid && up.inWorkspace && up.lastValidatedAt == nil)

        #expect(try LibraryStore.webFileHashes(db).isEmpty)
        let h1 = String(repeating: "1", count: 64), h2 = String(repeating: "2", count: 64)
        let manifest = "[{\"p\":\"index.html\",\"h\":\"\(h1)\",\"n\":1},{\"p\":\"a.png\",\"h\":\"\(h2)\",\"n\":2}]"
        try db.run("INSERT INTO web_doc(id,title,manifest,created_at,updated_at) VALUES('W','课',?,'t','t')", [.text(manifest)])
        #expect(try LibraryStore.webFileHashes(db) == [h1, h2])
    }
}
