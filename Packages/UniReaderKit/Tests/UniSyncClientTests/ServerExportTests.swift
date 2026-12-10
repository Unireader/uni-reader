import Foundation
import Testing
@testable import UniStore
@testable import UniSync
@testable import UniSyncClient

/// 「导出成本地工作区」的准备（`ServerExport.prepare`，清理方案 80.11 拆成几步）：不连服务器时，
/// 本机有文件的 PDF 拷进 `PDFs/`、补一行工作区内 location；本机没有的算缺书；笔记目录整个带过去；新库不再记服务器。
@Suite struct ServerExportTests {
    @Test func prepareWithoutServerCopiesLocalAndListsMissing() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("srv_export_\(UInt64.random(in: 0..<1_000_000_000))")
        let ws = root.appendingPathComponent("源.unrd", isDirectory: true)
        try fm.createDirectory(at: ws.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("# 笔记".utf8).write(to: ws.appendingPathComponent("Notes/甲.md"))
        let outside = root.appendingPathComponent("外面.pdf")
        try Data("%PDF-1.4 自测".utf8).write(to: outside)

        let store = try LibraryStore(workspaceFolder: ws)
        defer { store.close() }
        try store.setMeta(SyncClient.metaServerURL, "http://127.0.0.1:8790")
        try store.findOrCreate(hash: "h-local", title: "有文件的书", pageCount: 1, path: outside.path)
        try store.findOrCreate(hash: "h-gone", title: "没文件的书", pageCount: 1, path: root.appendingPathComponent("不在.pdf").path)

        let dest = root.appendingPathComponent("导出.unrd", isDirectory: true)
        let p = try await ServerExport.prepare(store: store, folder: ws, name: "导出", near: dest, client: nil, wid: "w",
                                               progress: { _, _ in })
        defer { try? fm.removeItem(at: p.tempRoot) }
        #expect(p.copiedPDFs == 1 && p.downloadedPDFs == 0)
        #expect(p.missingBooks == ["没文件的书"] && p.missingVersions.isEmpty)
        #expect(!p.serverUnreachable, "没给客户端不算「连不上」")
        #expect(fm.fileExists(atPath: p.staging.appendingPathComponent("Notes/甲.md").path), "笔记目录带过去了")

        let db = try SQLiteDB(path: p.staging.appendingPathComponent("UniReader/library.sqlite").path)
        defer { db.close() }
        let rel = try db.query("""
        SELECT l.path FROM location l JOIN variant v ON v.id=l.variant_id WHERE v.content_hash='h-local' AND l.in_workspace=1
        """).compactMap { $0["path"] as? String }
        #expect(rel.count == 1 && rel[0].hasPrefix("PDFs/") && fm.fileExists(atPath: p.staging.appendingPathComponent(rel[0]).path),
                "拷进 PDFs/ 并补了一行工作区内 location：\(rel)")
        #expect(try db.query("SELECT value FROM meta WHERE key=?", [.text(SyncClient.metaServerURL)]).isEmpty, "新库不再记服务器")
        #expect(p.workspaceId != store.meta("workspace_id"), "换了新的 workspace_id")
    }
}
