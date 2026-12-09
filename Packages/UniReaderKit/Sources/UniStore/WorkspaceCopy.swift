import Foundation

/// 「复制出一份工作区」共用的几步（清理方案 63.6 / `data-sync-server.md` B.11）。三套流程各自只留不同的那步：
/// - 离线副本 `MirrorBuilder.create`：拷 PDF（外部文件内化）、换身份写血缘 meta、算基线、源库记借出；
/// - 下载为本地工作区 `ServerExport.prepare`：去掉服务器身份、拷 / 下每个版本的 PDF、拷笔记与回收站；
/// - 上传 `ServerSyncIO.prepareUpload`：每本书只留一条工作区内的 location，列出要传的文件（不拷）。
/// 共同的是：库的一致快照、按库里的行拷图片与网页文件、看目标卷还剩多少空间。
public enum WorkspaceCopy {
    /// 库的一致快照写到 [libraryFile]（先把 `-wal` 合并回主库，再 `VACUUM INTO`；见 `LibraryStore.vacuumInto`），
    /// 父目录不在就建。返回新库自己的连接（全 App 没有第二个人持有它），**调用方负责关**。
    public static func snapshotLibrary(_ store: LibraryStore, to libraryFile: URL) throws -> SQLiteDB {
        try FileManager.default.createDirectory(at: libraryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        store.checkpointTruncate()
        try store.vacuumInto(libraryFile.path)
        return try SQLiteDB(path: libraryFile.path)
    }

    /// 按库里的行把文件资产从 [source] 拷到 [destination]：图片（`imagesToCopy`）、网页文件（`webFilesToCopy`）。
    /// 返回拷了几张图、图片与网页文件一共多少字节。
    @discardableResult
    public static func copyAssets(of store: LibraryStore, from source: URL, to destination: URL) throws -> (images: Int, bytes: Int64) {
        var images = 0, bytes: Int64 = 0
        for im in imagesToCopy(store: store, folder: source) {
            try ImageAssets.copy(from: ImageAssets.url(in: source, sha256: im.sha256, ext: im.ext),
                                 to: destination, sha256: im.sha256, ext: im.ext)
            images += 1
            bytes += Int64(im.bytes)
        }
        for sha in webFilesToCopy(store: store, folder: source) {
            let src = WebAssets.url(in: source, sha256: sha)
            try WebAssets.copy(from: src, to: destination, sha256: sha)
            bytes += fileSize(src.path)
        }
        return (images, bytes)
    }

    /// 要带过去的图片：表里有行、文件在、且不是已到期的待删除（那几行留在新库里也无妨，新库打开时自己会清）。
    /// `Images/` 里没有行指着的孤儿文件不带。
    static func imagesToCopy(store: LibraryStore, folder: URL, now: Date = .now) -> [LibImage] {
        let cutoff = now.addingTimeInterval(-LibraryStore.imagePurgeAfter)
        return ((try? store.images()) ?? []).filter { im in
            (im.orphanedAt.map { $0 >= cutoff } ?? true)
                && ImageAssets.exists(in: folder, sha256: im.sha256, ext: im.ext)
        }
    }

    /// 要带过去的网页文件：各份网页清单里用到、本机又有的。
    static func webFilesToCopy(store: LibraryStore, folder: URL) -> [String] {
        ((try? store.webFileHashes()) ?? []).filter { WebAssets.exists(in: folder, sha256: $0) }.sorted()
    }

    /// [dir] 所在卷还能写多少字节（拿不到 = nil，调用方就不拦）。
    public static func availableCapacity(_ dir: URL) -> Int64? {
        #if os(macOS)
        (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        #else
        // Linux 上的服务器也编这个模块：没有上面那个键，用文件系统的剩余空间
        ((try? FileManager.default.attributesOfFileSystem(forPath: dir.path))?[.systemFreeSize] as? NSNumber)?.int64Value
        #endif
    }

    static func fileSize(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
