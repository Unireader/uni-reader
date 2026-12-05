import Foundation
import Testing
@testable import UniStore
@testable import UniSync

/// 「变回本地工作区」要把客户端私有的同步记录一条不剩地去掉（清理方案 P0-19）。
///
/// 原来 `detach` 手写了三个键，漏了补拉记号 `srv_catchup`；「下载为本地工作区」那边另用 `LIKE 'srv_%'` 扫一遍兜底。
/// 现在键只在 `SyncClient.clientPrivateMetaKeys` 列一份，`detach` 照它删，导出只调 `detach`。
@Suite struct SyncDetachTests {
    /// 一份连过服务器的工作区：地址、身份、拉到的修订号、补拉记号、基线表都在。
    private func serverWorkspace() throws -> (LibraryStore, URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("detach_\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try LibraryStore(workspaceFolder: root)
        _ = try store.findOrCreate(hash: "h", title: "书", pageCount: 3, path: "a.pdf")
        try store.setMeta(SyncClient.metaServerURL, "http://127.0.0.1:8790")
        try store.setMeta(SyncClient.metaServerID, "SERVER-ID")
        try store.withMirrorDB { db in
            try SyncClient.resetBase(db, folder: root, pulledRev: 7)
            try SyncClient.markCaughtUp(db, SyncClient.catchUpTables)
        }
        return (store, root)
    }

    private func srvKeys(_ store: LibraryStore) throws -> [String] {
        try store.withMirrorDB { db in try db.query("SELECT key FROM meta WHERE key LIKE 'srv\\_%' ESCAPE '\\'") { $0.text(0) } }
    }

    @Test func detachLeavesNoClientSyncState() throws {
        let (store, root) = try serverWorkspace()
        defer { store.close(); try? FileManager.default.removeItem(at: root) }
        #expect(try Set(srvKeys(store)) == Set(SyncClient.clientPrivateMetaKeys), "准备好的工作区带着全部私有键")
        let docsBefore = try store.allDocuments().map(\.id)

        try store.withMirrorDB { try SyncClient.detach($0) }

        #expect(try srvKeys(store).isEmpty, "一个 srv_ 键都不剩")
        let hasBase = try store.withMirrorDB { db in
            try db.query("SELECT COUNT(*) FROM sqlite_master WHERE name='sync_base'") { $0.int64(0) }[0] > 0
        }
        #expect(!hasBase, "基线表删了")
        #expect(try store.allDocuments().map(\.id) == docsBefore, "资料一行不少")
        #expect(throws: Never.self) { try store.withMirrorDB { try SyncClient.detach($0) } }
    }

    @Test func everyClientPrivateKeyFollowsTheNamingRule() {
        // 服务器那边的私有键（srv_head_rev、srv_note_head）在服务器自己的库里、导出快照时就去掉了；客户端的一律 srv_ 开头
        #expect(SyncClient.clientPrivateMetaKeys.allSatisfy { $0.hasPrefix("srv_") })
        #expect(Set(SyncClient.clientPrivateMetaKeys).isSuperset(of: [SyncClient.metaServerURL, SyncClient.metaServerID,
                                                                     SyncClient.metaPulledRev, SyncClient.metaCatchUp]))
    }
}
