import Foundation
import Testing
@testable import UniStore
@testable import UniSync
@testable import UniSyncClient

/// 「变回本地工作区」在 App 里走 `ServerSyncIO.detach`：库里的私有记录和库外的笔记同步基线文件一起去掉（清理方案 P0-19）。
/// 原来 App 的两处各自「`SyncClient.detach` + 删 `note-sync.json`」，删文件失败也吞掉。
@Suite struct ServerDetachTests {
    @Test func detachAlsoRemovesTheNoteSyncBaseline() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("srv_detach_\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(workspaceFolder: root)
        defer { store.close() }
        try store.setMeta(SyncClient.metaServerURL, "http://127.0.0.1:8790")
        try Data("{}".utf8).write(to: ServerNoteSync.baseFile(root))

        try store.withMirrorDB { try ServerSyncIO.detach($0, folder: root) }

        #expect(ServerSyncIO.serverLink(of: root) == nil, "库里不再记服务器")
        #expect(!FileManager.default.fileExists(atPath: ServerNoteSync.baseFile(root).path), "笔记同步基线文件删了")
        #expect(throws: Never.self) { try store.withMirrorDB { try ServerSyncIO.detach($0, folder: root) } }
    }
}
