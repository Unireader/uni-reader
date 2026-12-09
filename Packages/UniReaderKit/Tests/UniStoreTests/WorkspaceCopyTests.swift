import Foundation
import Testing
@testable import UniStore

/// 「复制出一份工作区」共用的几步（`WorkspaceCopy`，清理方案 63.6）：离线副本、下载为本地工作区、上传都用它。
/// 盯的事：快照库是一致的、能直接用；图片只带「有行 + 文件在 + 没到期」的；网页文件只带清单里用到、本机有的；字节数对得上。
@Suite struct WorkspaceCopyTests {
    @Test func snapshotAndAssets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wcopy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("src.unrd"), dst = root.appendingPathComponent("dst.unrd")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let store = try LibraryStore(workspaceFolder: src)
        defer { store.close() }
        try store.setWorkspaceName("源")

        // 图片：a 正常、b 文件丢了、c 早已没人引用（到期待删）
        func image(_ sha: String, file: Bool, orphanedAt: Date? = nil) throws {
            if file {
                let u = ImageAssets.url(in: src, sha256: sha, ext: "png")
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(repeating: 7, count: 10).write(to: u)
            }
            try store.insertImageIfAbsent(LibImage(sha256: sha, ext: "png", width: 1, height: 1, bytes: 10,
                                                   createdAt: .now, orphanedAt: orphanedAt))
        }
        let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64), c = String(repeating: "c", count: 64)
        try image(a, file: true)
        try image(b, file: false)
        try image(c, file: true, orphanedAt: Date(timeIntervalSinceNow: -LibraryStore.imagePurgeAfter - 86_400))

        // 网页：清单里两个文件，本机只有一个
        let w1 = try WebAssets.write(Data("<html>".utf8), to: src)
        let w2 = String(repeating: "e", count: 64)
        let manifest = "[{\"p\":\"index.html\",\"h\":\"\(w1)\",\"n\":6},{\"p\":\"x.png\",\"h\":\"\(w2)\",\"n\":1}]"
        try store.upsertWebDoc(LibWebDoc(id: "W", title: "课", entry: "index.html", manifest: manifest, bytes: 7,
                                         groupName: "", createdAt: .now, updatedAt: .now, lastOpenedAt: nil))

        let db = try WorkspaceCopy.snapshotLibrary(store, to: dst.appendingPathComponent("UniReader/library.sqlite"))
        defer { db.close() }
        #expect(try db.metaValue("workspace_name") == "源", "快照库能直接读、内容是源库的")

        let r = try WorkspaceCopy.copyAssets(of: store, from: src, to: dst)
        #expect(r.images == 1 && r.bytes == 10 + 6, "拷了 1 张图（10 字节）+ 1 个网页文件（6 字节）")
        #expect(ImageAssets.exists(in: dst, sha256: a, ext: "png"))
        #expect(!ImageAssets.exists(in: dst, sha256: b, ext: "png"), "文件丢了的不拷")
        #expect(!ImageAssets.exists(in: dst, sha256: c, ext: "png"), "到期待删的不带")
        #expect(WebAssets.exists(in: dst, sha256: w1) && !WebAssets.exists(in: dst, sha256: w2))
        #expect(WorkspaceCopy.availableCapacity(root) != nil)
    }
}
