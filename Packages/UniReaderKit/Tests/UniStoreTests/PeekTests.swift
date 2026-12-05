import Foundation
import Testing
@testable import UniStore

/// 「偷看」一个没打开的工作区（名字 / 身份 / 连的服务器）：只读打开、当场关（清理方案 P0-21）。
///
/// 原来三份实现都用读写连接打开、还顺手把库切成 WAL：备份 / 离线副本这类 `VACUUM INTO` 出来的库（不是 WAL）
/// 放在只读的盘或文件夹上就打不开、被当成「不是工作区」；放在可写的地方则被偷看这一下改了文件头。
@Suite struct PeekTests {
    private func workspace(name: String) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("peek_\(UInt64.random(in: 0..<1_000_000_000))")
        let ws = root.appendingPathComponent("\(name).unrd")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        let store = try LibraryStore(workspaceFolder: ws)
        try store.setWorkspaceName(name)
        _ = try store.ensureWorkspaceId()
        // 跟 `VACUUM INTO` 出来的库（备份、离线副本刚建好）一样：不是 WAL
        try store.withMirrorDB { _ = try $0.query("PRAGMA journal_mode=DELETE") }
        store.close()
        return ws
    }

    private func setReadOnly(_ ws: URL, _ on: Bool) throws {
        let dir = ws.appendingPathComponent("UniReader")
        let fm = FileManager.default
        for f in (try fm.contentsOfDirectory(atPath: dir.path)) {
            try fm.setAttributes([.posixPermissions: on ? 0o444 : 0o644], ofItemAtPath: dir.appendingPathComponent(f).path)
        }
        try fm.setAttributes([.posixPermissions: on ? 0o555 : 0o755], ofItemAtPath: dir.path)
    }

    @Test func peeksAWorkspaceOnAReadOnlyFolder() throws {
        let ws = try workspace(name: "只读盘上的")
        try setReadOnly(ws, true)
        defer { try? setReadOnly(ws, false); try? FileManager.default.removeItem(at: ws.deletingLastPathComponent()) }
        let who = LibraryStore.peekIdentity(folder: ws)
        #expect(who?.name == "只读盘上的", "只读的文件夹上也认得出是工作区、读得到名字")
        #expect(who?.id != nil)
    }

    @Test func peekReadsOnlyTheKeysAskedAndChangesNothing() throws {
        let ws = try workspace(name: "甲")
        defer { try? FileManager.default.removeItem(at: ws.deletingLastPathComponent()) }
        let db = ws.appendingPathComponent("UniReader/library.sqlite")
        let before = try Data(contentsOf: db)
        let meta = LibraryStore.peekMeta(folder: ws, keys: ["workspace_name", "没有这个键"])
        #expect(meta == ["workspace_name": "甲"], "只给问到的、有值的键")
        #expect(try Data(contentsOf: db) == before, "库文件一个字节都没动（没被切成 WAL）")
    }

    @Test func aMissingFolderIsNil() throws {
        let gone = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("peek_gone_\(UInt64.random(in: 0..<1_000_000_000)).unrd")
        #expect(LibraryStore.peekIdentity(folder: gone) == nil)
        #expect(!FileManager.default.fileExists(atPath: gone.path), "没有顺手建出东西")
    }
}
