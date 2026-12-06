import Foundation
import UniStore
import UniSync

/// 服务器同步里**纯 IO 的那一半**：一轮同步、上传准备、文件上传下载、本机缓存放哪。
///
/// 与 `ServerSyncCoordinator`（调度、状态、界面那一半，`@MainActor`、碰 `WorkspaceManager`）分开放，
/// 只依赖 Foundation + Store 层 + `Sources/Sync` + `ServerClient`：spike 能直接编它对着真服务器跑
/// （`spike/server-client-test.swift`）。这里的函数都在后台线程调。
public enum ServerSyncIO {

    /// 本机缓存放这里（不让用户选，理由同离线副本 `WorkspaceManager.mirrorsRoot`）。
    public static var cachesRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniReader/Servers", isDirectory: true)
    }

    /// 一个服务器工作区连的是哪台服务器上的哪个工作区（都记在它自己的库里，客户端私有的 meta）。
    public struct ServerLink: Equatable, Sendable {
        /// 服务器地址（`meta.srv_url`）
        public var url: String
        /// 服务器的稳定身份（老缓存没有）
        public var serverId: String?
        /// 服务器上的工作区 id（= 本库的 `workspace_id`）
        public var workspaceId: String?

        static let keys = [SyncClient.metaServerURL, SyncClient.metaServerID, "workspace_id"]
        init?(_ meta: (String) -> String?) {
            guard let url = meta(SyncClient.metaServerURL) else { return nil }
            self.init(url: url, serverId: meta(SyncClient.metaServerID), workspaceId: meta("workspace_id"))
        }
        public init(url: String, serverId: String?, workspaceId: String?) {
            self.url = url
            self.serverId = serverId
            self.workspaceId = workspaceId
        }
    }

    /// 这个工作区连的哪台服务器（`meta.srv_url`）；不是服务器工作区 = nil。只读偷看一眼（`LibraryStore.peekMeta`）。
    public static func serverURL(of folder: URL) -> String? { serverLink(of: folder)?.url }

    /// 没打开的工作区连的服务器（只读偷看一眼、当场关）。不是服务器工作区 = nil。
    public static func serverLink(of folder: URL) -> ServerLink? {
        guard let m = LibraryStore.peekMeta(folder: folder, keys: ServerLink.keys) else { return nil }
        return ServerLink { m[$0] }
    }

    /// 开着的工作区连的服务器（读它自己那条连接，不另开）。
    public static func serverLink(_ store: LibraryStore) -> ServerLink? {
        ServerLink { k in store.meta(k).flatMap { $0.isEmpty ? nil : $0 } }
    }

    /// 「变回本地工作区」：库里客户端私有的同步记录（`SyncClient.detach`）+ 库外的笔记同步基线文件（`note-sync.json`）一起去掉
    /// （清理方案 P0-19）。之后它就是普通的本地工作区；以后再上传成服务器工作区也不会拿着旧基线把笔记当成「删了」。服务器上那份不动。
    public static func detach(_ db: SQLiteDB, folder: URL) throws {
        try SyncClient.detach(db)
        let base = ServerNoteSync.baseFile(folder)
        if FileManager.default.fileExists(atPath: base.path) { try FileManager.default.removeItem(at: base) }
    }

    // MARK: - 一轮（临时连接）

    /// 完整一轮：推（先传新文件）→ 拉 → 应用 → 补缺的图片 → 笔记文件（`Notes/` 与引用目录镜像）。
    /// 🔴 只在**没有活连接**时调（打开前 / 关闭后）。返回笔记文件这一步做了什么（日志用）。
    /// `guardDeletes`：删得太多就抛 `SyncDeleteGuard.Blocked`、这一轮什么都不推不拉（§4.6；这一轮没有界面可问，
    /// 等工作区开着时在菜单里确认）。`onRound` = 行同步那一步的结果（冲突报告要它）。
    @discardableResult
    public static func closedRound(folder: URL, client: ServerClient, wid: String, guardDeletes: Bool = false,
                            onRound: (SyncClient.RoundReport) -> Void = { _ in }) async throws -> ServerNoteSync.Report {
        let store = try LibraryStore(workspaceFolder: folder)
        defer { store.close() }
        let db = store.withMirrorDB { $0 }
        // 旧版时跳过的新表（网页）补一次：清基线 + 补拉，**在推之前**（本机有、旧服务器忽略了的行这一轮重新推上去，`SyncClient.catchUp`）
        try await SyncClient.catchUp(db, folder: folder) { since in try SyncWire.decodePullResponse(try await client.pull(wid, since: since)) }
        let round = try await SyncClient.roundAsync(
            db, folder: folder,
            beforePush: { changes in
                if guardDeletes, let x = SyncDeleteGuard.excess(in: changes, baseCounts: baseCounts(db)) {
                    throw SyncDeleteGuard.Blocked(excess: x)
                }
                try await uploadFiles(for: changes, db: db, folder: folder, client: client, wid: wid)
            },
            push: { req in try SyncWire.decodePushResponse(try await client.push(wid, body: SyncWire.encode(req))) },
            pull: { since in try SyncWire.decodePullResponse(try await client.pull(wid, since: since)) })
        onRound(round)
        try await downloadMissingImages(db: db, folder: folder, client: client, wid: wid)
        try await downloadMissingWebFiles(db: db, folder: folder, client: client, wid: wid)
        return try await syncNotes(db: db, folder: folder, client: client, wid: wid, mode: .full)
    }

    /// 每张表已同步的行数（`sync_base` 的条数），「删得太多」按占比判时用。
    public static func baseCounts(_ db: SQLiteDB) -> [String: Int] {
        (try? MirrorStore.syncBaseCounts(db)) ?? [:]
    }

    /// 笔记文件那一步。服务器程序太旧、没有这些接口时当作没有（行与 PDF 照常同步，用户升级服务器后就好了）。
    public static func syncNotes(db: SQLiteDB?, folder: URL, client: ServerClient, wid: String,
                          mode: ServerNoteSync.Mode, skip: Set<String> = []) async throws -> ServerNoteSync.Report {
        do {
            // 开着时只推内建 `Notes/`，引用目录镜像留给完整一轮（要问服务器现状、要改本机文件）
            let sources = (mode == .full ? db.map { ServerNoteSync.referenceSources(db: $0) } : nil) ?? []
            return try await ServerNoteSync.sync(folder: folder, client: client, wid: wid, sources: sources, mode: mode, skip: skip)
        } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
            return ServerNoteSync.Report()
        }
    }

    // MARK: - 开着时补拉旧版跳过的新表（`ServerSyncCoordinator.catchUpWhileOpen`）

    /// 第一步：从修订号 0 起拉全部页，**逐页**只留 [want] 那几张表的行（不攒整份历史）。只走网络、不碰库；
    /// 这个类型不属于主线程，主线程上 `await` 它时解码也在后台做（大工作区一页几 MB）。
    public static func fetchCatchUp(client: ServerClient, wid: String, want: Set<String>) async throws -> [SyncWire.PulledRow] {
        var since: UInt64 = 0
        var rows: [SyncWire.PulledRow] = []
        while true {
            let page = try SyncWire.decodePullResponse(try await client.pull(wid, since: since))
            rows += page.rows.filter { want.contains($0.table) }
            if page.more, let last = page.rows.last { since = last.rev } else { break }
        }
        return rows
    }

    /// 第二步：清掉这几张表的基线（旧服务器忽略过的本机行，下一次推送重新推上去）→ 应用拉到的行 → 记上已补过。
    /// 与 `SyncClient.catchUp` 的后半段同一套规则（那份在 `Sources/Sync/`、服务器也编，这里不去改它）。
    @discardableResult
    public static func applyCatchUp(_ db: SQLiteDB, folder: URL, want: Set<String>,
                             rows: [SyncWire.PulledRow]) throws -> SyncClient.PullReport {
        if MirrorStore.hasSyncBase(db), !want.isEmpty {
            let marks = want.map { _ in "?" }.joined(separator: ",")
            try db.run("DELETE FROM sync_base WHERE tbl IN (\(marks))", want.sorted().map { .text($0) })
        }
        let report = try SyncClient.applyPulled(db, folder: folder, rows: rows)
        try SyncClient.markCaughtUp(db, Array(want))
        return report
    }

    // MARK: - 文件

    /// 推送前先把新加的 PDF / 图片传上去：服务器收图片行要求文件已在（`missingFile`）；
    /// PDF 的 variant 行没有文件也收，但那样别的设备就下不到了。传失败就整轮放弃（行没推，下一轮再来）。
    public static func uploadFiles(for changes: [SyncWire.RowChange], db: SQLiteDB, folder: URL,
                            client: ServerClient, wid: String) async throws {
        for c in changes where c.op == .upsert {
            switch c.table {
            case "variant":
                guard let hash = c.row?["content_hash"].flatMap(text),
                      let file = localPDF(db: db, folder: folder, variantId: c.rowId) else { continue }
                try await client.uploadPDF(wid, hash: hash, file: file)
            case SyncRows.imageTable:
                guard let ext = c.row?["ext"].flatMap(text), ImageAssets.exists(in: folder, sha256: c.rowId, ext: ext) else { continue }
                try await client.uploadImage(wid, sha: c.rowId, ext: ext, file: ImageAssets.url(in: folder, sha256: c.rowId, ext: ext))
            case "web_doc":
                // 网页清单里的文件先传（服务器已有的只问一下就跳过）；服务器太旧没有这个接口就不传，行照常推
                guard let manifest = c.row?["manifest"].flatMap(text) else { continue }
                do {
                    for sha in WebAssets.hashes(manifest).sorted() where WebAssets.exists(in: folder, sha256: sha) {
                        try await client.uploadWebFile(wid, sha: sha, file: WebAssets.url(in: folder, sha256: sha))
                    }
                } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
                    continue
                }
            default:
                continue
            }
        }
    }

    private static func text(_ v: MirrorFp.Value) -> String? { if case .text(let s) = v { return s } else { return nil } }

    /// 这个 variant 在本机能打开的文件（工作区内的优先）。路径口径同 `WorkspaceManager.resolvedPath`。
    public static func localPDF(db: SQLiteDB, folder: URL, variantId: String) -> URL? {
        let rows = (try? db.query("SELECT path, in_workspace, is_relative FROM location WHERE variant_id=? ORDER BY in_workspace DESC",
                                  [.text(variantId)])) ?? []
        for r in rows {
            guard let p = r["path"] as? String else { continue }
            let inside = (r["in_workspace"] as? Int64 ?? 0) != 0 || (r["is_relative"] as? Int64 ?? 0) != 0
            let url = inside ? folder.appendingPathComponent(p) : URL(fileURLWithPath: p)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// 库里有行、本机没文件的图片：从服务器补下来（某一张取不到就跳过它）。[progress] 收到（第几张，共几张）。
    /// 返回这次下载到的图（sha256）：工作区开着时据此让界面重新取这几张（`WorkspaceManager.imageFilesArrived`，清理方案 P0-34）。
    @discardableResult
    public static func downloadMissingImages(db: SQLiteDB, folder: URL, client: ServerClient, wid: String,
                                      progress: ((Int, Int) -> Void)? = nil) async throws -> [String] {
        let missing = ((try? db.query("SELECT sha256, ext FROM image")) ?? []).compactMap { r -> (String, String)? in
            guard let sha = r["sha256"] as? String, let ext = r["ext"] as? String,
                  !ImageAssets.exists(in: folder, sha256: sha, ext: ext) else { return nil }
            return (sha, ext)
        }
        var got: [String] = []
        for (i, (sha, ext)) in missing.enumerated() {
            try Task.checkCancellation()
            progress?(i, missing.count)
            do {
                try await client.downloadImage(wid, sha: sha, ext: ext, to: ImageAssets.url(in: folder, sha256: sha, ext: ext))
                got.append(sha)
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch {
                continue
            }
        }
        return got
    }

    /// 网页清单里要、本机没有的文件：从服务器补下来（取不到的跳过；服务器太旧没有接口就整个跳过）。
    public static func downloadMissingWebFiles(db: SQLiteDB, folder: URL, client: ServerClient, wid: String) async throws {
        var want = Set<String>()
        for m in (try? db.query("SELECT manifest FROM web_doc", row: { $0.text(0) })) ?? [] { want.formUnion(WebAssets.hashes(m)) }
        for sha in want.sorted() where !WebAssets.exists(in: folder, sha256: sha) {
            try Task.checkCancellation()
            do {
                try FileManager.default.createDirectory(at: WebAssets.folder(in: folder), withIntermediateDirectories: true)
                let tmp = WebAssets.folder(in: folder).appendingPathComponent(".\(sha).dl.part")
                try? FileManager.default.removeItem(at: tmp)
                try await client.downloadWebFile(wid, sha: sha, to: tmp)
                // 下完核一下哈希再改名（文件名就是哈希，错的不能顶着这个名字）
                if (try? ContentHash.sha256Hex(fileAt: tmp)) == sha {
                    try? FileManager.default.moveItem(at: tmp, to: WebAssets.url(in: folder, sha256: sha))
                } else {
                    try? FileManager.default.removeItem(at: tmp)
                }
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
                return
            } catch {
                continue
            }
        }
    }

    // MARK: - 建本机缓存

    /// 下载快照建一份本机缓存，放在 [dir] 下（名字不撞）。返回缓存文件夹。
    /// [fraction] 收到当前这一步的进度（资料库按字节、图片按张数；不知道总量时为 nil）。
    public static func createCache(in dir: URL, name: String, serverURL: String, serverId: String? = nil, client: ServerClient,
                            wid: String, progress: (Step) -> Void,
                            fraction: (@Sendable (Double?) -> Void)? = nil) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(UUID().uuidString).download", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        progress(.library)
        let rev = try await client.downloadSnapshot(wid, to: tmp.appendingPathComponent("UniReader/library.sqlite")) { got, total in
            fraction?(total > 0 ? min(1, Double(got) / Double(total)) : nil)
        }
        progress(.preparing)
        fraction?(nil)
        do {
            let store = try LibraryStore(workspaceFolder: tmp)
            defer { store.close() }
            try store.setMeta(SyncClient.metaServerURL, serverURL)
            if let serverId { try store.setMeta(SyncClient.metaServerID, serverId) }
            try store.withMirrorDB { db in
                try SyncClient.resetBase(db, folder: tmp, pulledRev: rev)
                // 快照里本来就有的新表不用再补拉（服务器太旧、快照里没这张表的，留给之后补）
                try SyncClient.markCaughtUp(db, SyncClient.catchUpTables.filter { (try? SyncRows.hasTable(db, $0)) == true })
            }
            store.checkpointTruncate()
        }
        try Task.checkCancellation()   // 停了（启动页「停止下载」/ 删除）就别把它挪成缓存，临时文件夹随 defer 删掉
        let dst = uniqueFolder(in: dir, name: safeName(name))
        try fm.moveItem(at: tmp, to: dst)
        progress(.images)
        if let db = try? SQLiteDB(path: dst.appendingPathComponent("UniReader/library.sqlite").path) {
            try? await downloadMissingImages(db: db, folder: dst, client: client, wid: wid) { i, n in
                fraction?(n > 0 ? Double(i) / Double(n) : nil)
            }
            try? SyncClient.recordDownloadedImages(db, folder: dst)   // 补下来的图片进基线，免得第一次同步又推一遍
            try? await downloadMissingWebFiles(db: db, folder: dst, client: client, wid: wid)
            // 笔记文件也一起拉下来（本机缓存默认缓存全部，方案 §0）；失败不影响建缓存，打开前那一轮会补
            _ = try? await syncNotes(db: db, folder: dst, client: client, wid: wid, mode: .full)
            db.close()
        }
        return dst
    }

    public enum Step { case library, preparing, images }

    // MARK: - 下载整个工作区的 PDF（启动页右键「下载到本机」）

    public struct PendingPDF: Equatable {
        public let documentId: String
        public let contentHash: String
        public let rel: String
        public let size: Int64
    }

    /// 本机副本里没文件的书，每本挑**第一个服务器上有的版本**（口径同 `ServerSyncCoordinator.fetchDocument`），
    /// 不超过 [maxBytes] 的才要（同本机缓存的规矩：大 PDF 用到再下，方案 §0）。
    /// 本设备的偏好（`ServerOfflinePrefs`）：[always]（保持离线）里的不管多大都要，[never]（移除过本机文件）里的不要。
    /// 🔴 只认库里已经记着**工作区内路径**的版本：这一步只写文件、不写库（工作区可能随时被打开，那时库归窗口那条连接）。
    /// 没有这种路径的书留给打开后的预取，它会顺带补一条 location。
    public static func pendingPDFs(folder: URL, client: ServerClient, wid: String, maxBytes: Int64,
                            always: Set<String> = [], never: Set<String> = []) async throws -> [PendingPDF] {
        struct Candidate { let variantId: String; let hash: String; let rel: String? }
        var byDoc: [(String, [Candidate])] = []
        do {
            let db = try SQLiteDB(path: folder.appendingPathComponent("UniReader/library.sqlite").path)
            defer { db.close() }
            let rows = try db.query("""
            SELECT v.id, v.document_id, v.content_hash,
                   (SELECT l.path FROM location l WHERE l.variant_id=v.id AND l.in_workspace=1 LIMIT 1) AS rel
            FROM variant v JOIN document d ON d.id=v.document_id
            ORDER BY d.sort_order, d.added_at, v.added_at
            """)
            var index: [String: Int] = [:]
            for r in rows {
                guard let vid = r["id"] as? String, let doc = r["document_id"] as? String,
                      let hash = r["content_hash"] as? String else { continue }
                if index[doc] == nil { index[doc] = byDoc.count; byDoc.append((doc, [])) }
                byDoc[index[doc]!].1.append(Candidate(variantId: vid, hash: hash, rel: r["rel"] as? String))
            }
            byDoc = byDoc.filter { doc, vs in
                !never.contains(doc) && !vs.contains { localPDF(db: db, folder: folder, variantId: $0.variantId) != nil }
            }
        }
        var out: [PendingPDF] = []
        for (doc, variants) in byDoc {
            for v in variants {
                try Task.checkCancellation()
                guard let size = try await client.pdfSize(wid, hash: v.hash) else { continue }
                if size <= maxBytes || always.contains(doc), let rel = v.rel, isSafeRelative(rel) {
                    out.append(PendingPDF(documentId: doc, contentHash: v.hash, rel: rel, size: size))
                }
                break
            }
        }
        return out
    }

    /// 按清单下 PDF 到工作区里（只写文件）。[progress] 收到（第几本，共几本，已下字节，总字节）。
    /// 某一本没下成就跳过它（打开后的预取还会再试）；取消照常往外抛。
    /// [keepGoing] 每本开始前问一次，答「否」就停（工作区被打开了：之后归会话自己的预取）。
    public static func downloadPDFs(_ list: [PendingPDF], folder: URL, client: ServerClient, wid: String,
                             keepGoing: (@Sendable () async -> Bool)? = nil,
                             progress: @escaping @Sendable (Int, Int, Int64, Int64) -> Void) async throws {
        let total = list.reduce(Int64(0)) { $0 + $1.size }
        var done: Int64 = 0
        for (i, p) in list.enumerated() {
            try Task.checkCancellation()
            if let keepGoing, await !keepGoing() { throw CancellationError() }
            let base = done, index = i + 1
            progress(index, list.count, base, total)
            do {
                try await client.downloadPDF(wid, hash: p.contentHash, to: folder.appendingPathComponent(p.rel)) { got in
                    progress(index, list.count, base + got, total)
                }
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 这一本没下成：跳过
            }
            done += p.size
        }
        progress(list.count, list.count, total, total)
    }

    /// 服务器给的工作区内路径：不许绝对路径与 `..`（别让它把文件写到工作区外面去）。
    public static func isSafeRelative(_ rel: String) -> Bool {
        !rel.isEmpty && !rel.hasPrefix("/") && !rel.split(separator: "/").contains("..")
    }

    /// 在缓存目录里找某个工作区的本机缓存（按 `workspace_id`）。
    public static func findCache(workspaceId: String, root: URL = cachesRoot) -> URL? {
        let fm = FileManager.default
        for host in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for ws in (try? fm.contentsOfDirectory(at: host, includingPropertiesForKeys: nil)) ?? []
            where ws.pathExtension == "unrd" {
                if LibraryStore.peekIdentity(folder: ws)?.id == workspaceId { return ws }
            }
        }
        return nil
    }

    /// 服务器地址 → 缓存目录下的子目录名（`主机-端口`）。
    public static func hostFolderName(_ serverURL: String) -> String {
        guard let u = URL(string: serverURL), let host = u.host else { return "server" }
        return safeName(host + (u.port.map { "-\($0)" } ?? ""))
    }

    public static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
        let cleaned = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let noDot = cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : Substring(cleaned)
        return noDot.isEmpty ? "Workspace" : String(noDot)
    }

    public static func uniqueFolder(in dir: URL, name: String) -> URL {
        var url = dir.appendingPathComponent("\(name).unrd", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(name) \(n).unrd", isDirectory: true)
            n += 1
        }
        return url
    }

    // MARK: - 上传本地工作区

    public struct UploadFile {
        public let rel: String
        public let src: URL
        public let size: Int64
    }

    public struct UploadPlan {
        public let library: URL
        public let files: [UploadFile]
        /// 对着上传出去的那份快照算的基线（方案 §5：上传期间本机又改的不在里面，下一轮才推）。
        public let base: [String: [String: String]]
        /// 本机找不到文件的书（行照常上传，PDF 没有）。
        public let missingPDFs: Int
    }

    /// 准备上传：`VACUUM INTO` 出快照；快照里每本书只留一条工作区内的 location（外部文件改成 `PDFs/<uuid>.pdf`，
    /// 上传时传原文件）；列出要传的 PDF、图片、`Notes/` 下的笔记；对着快照算基线。
    public static func prepareUpload(store: LibraryStore, folder: URL, staging: URL) throws -> UploadPlan {
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let lib = staging.appendingPathComponent("library.sqlite")
        store.checkpointTruncate()
        try store.vacuumInto(lib.path)
        let db = try SQLiteDB(path: lib.path)
        defer { db.close() }

        var files: [UploadFile] = []
        var used = Set<String>()
        var missing = 0
        for v in try db.query("SELECT id FROM variant") {
            guard let vid = v["id"] as? String else { continue }
            var chosen: (rel: String, src: URL)?
            for l in try db.query("SELECT path, in_workspace, is_relative FROM location WHERE variant_id=? ORDER BY in_workspace DESC",
                                  [.text(vid)]) {
                guard let p = l["path"] as? String else { continue }
                let inWs = (l["in_workspace"] as? Int64 ?? 0) != 0
                let rel = (l["is_relative"] as? Int64 ?? 0) != 0
                let abs = (inWs || rel) ? folder.appendingPathComponent(p) : URL(fileURLWithPath: p)
                guard fm.fileExists(atPath: abs.path) else { continue }
                chosen = (inWs && !used.contains(p) ? p : "PDFs/\(UUID().uuidString).pdf", abs)
                break
            }
            try db.run("DELETE FROM location WHERE variant_id=?", [.text(vid)])
            guard let c = chosen else { missing += 1; continue }
            try db.run("INSERT INTO location(id,variant_id,path,is_valid,in_workspace,is_relative) VALUES(?,?,?,1,1,0)",
                       [.text(UUID().uuidString), .text(vid), .text(c.rel)])
            used.insert(c.rel)
            files.append(UploadFile(rel: c.rel, src: c.src, size: size(c.src)))
        }
        for r in try db.query("SELECT sha256, ext FROM image") {
            guard let sha = r["sha256"] as? String, let ext = r["ext"] as? String,
                  ImageAssets.exists(in: folder, sha256: sha, ext: ext) else { continue }
            let src = ImageAssets.url(in: folder, sha256: sha, ext: ext)
            files.append(UploadFile(rel: "\(ImageAssets.folderName)/\(sha).\(ext)", src: src, size: size(src)))
        }
        var webFiles = Set<String>()
        for m in try db.query("SELECT manifest FROM web_doc", row: { $0.text(0) }) { webFiles.formUnion(WebAssets.hashes(m)) }
        for sha in webFiles.sorted() where WebAssets.exists(in: folder, sha256: sha) {
            let src = WebAssets.url(in: folder, sha256: sha)
            files.append(UploadFile(rel: "\(WebAssets.folderName)/\(sha)", src: src, size: size(src)))
        }
        let notes = folder.appendingPathComponent("Notes", isDirectory: true).standardizedFileURL
        if let walker = fm.enumerator(at: notes, includingPropertiesForKeys: [.isRegularFileKey],
                                      options: [.skipsHiddenFiles]) {
            for case let url as URL in walker {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let rel = "Notes/" + url.standardizedFileURL.path.dropFirst(notes.path.count + 1)
                files.append(UploadFile(rel: rel, src: url, size: size(url)))
            }
        }
        let base = try SyncClient.computeBase(db, folder: folder)
        try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
        try db.exec("PRAGMA journal_mode=DELETE")   // 传出去的是单个文件
        return UploadPlan(library: lib, files: files, base: base, missingPDFs: missing)
    }

    /// 按准备好的清单上传，全部到齐后登记。失败时放弃这次上传会话（服务器那边 7 天后也会自己清）。
    public static func upload(_ plan: UploadPlan, client: ServerClient,
                       progress: @escaping @Sendable (Int, Int, Double) -> Void) async throws -> ServerClient.WorkspaceInfo {
        let session = try await client.newUpload()
        do {
            let libSize = size(plan.library)
            let total = Double(max(1, libSize + plan.files.reduce(0) { $0 + $1.size }))
            let count = plan.files.count
            try await client.uploadFile(upload: session, path: "UniReader/library.sqlite", file: plan.library) { done, _ in
                progress(0, count, Double(done) / total)
            }
            var sent = libSize
            for (i, f) in plan.files.enumerated() {
                let base = sent
                try await client.uploadFile(upload: session, path: f.rel, file: f.src) { done, _ in
                    progress(i + 1, count, Double(base + done) / total)
                }
                sent += f.size
            }
            return try await client.finishUpload(session)
        } catch {
            await client.cancelUpload(session)
            throw error
        }
    }

    public static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
