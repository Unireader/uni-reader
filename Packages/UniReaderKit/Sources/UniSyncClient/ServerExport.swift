import Foundation
import UniStore
import UniSync

/// 「下载为本地工作区…」的 IO 那一半（方案 `SERVER-MODE-PLAN.md §2`「下载为本地工作区」、§13.15）：
/// 把一个服务器工作区（本机缓存）另存成一份**普通的本地 `.unrd`**。
///
/// - 资料库：`VACUUM INTO`（同上传 / 离线副本 / 备份那套一致快照），然后**换一个新的 `workspace_id`**、
///   去掉服务器那几行 meta（`srv_*`）和基线表 `sync_base`（`SyncClient.detach`）——否则同一个身份会有两个正本。
/// - 文件：图片 / 网页文件按库里的行拷（`WorkspaceCopy.copyAssets`，本机缺的再从服务器补）；
///   `Notes/`、`NotesMirror/`、回收站 `UniReader/Trash/` 整个拷；PDF **每个版本都要**：本机有就拷，没有就从服务器下。
///   不拷：`UniReader/note-sync.json`（笔记同步基线）、`UniReader/Backups/`（缓存自己的备份，里面带着服务器身份）。
/// - 🔴 先在**目标所在卷的临时目录**里做完整，`commit` 时才挪到用户选的位置；中途失败 / 取消整个临时目录删掉，不留半成品。
/// - 原来的缓存一个字节都不改（只读它的库连接做一次快照），照常同步。
///
/// 只依赖 Foundation + Store + `Sources/Sync` + `ServerClient` / `ServerSyncIO`：`spike/server-client-test.swift` 直接编它。
public enum ServerExport {

    /// 做到哪一步了（界面换成人话）。
    public enum Step: Equatable {
        case library
        case files
        /// 问服务器哪些 PDF 有、多大。
        case checking
        /// 拷 / 下 PDF：第几份，共几份。
        case pdfs(Int, Int)
    }

    /// 准备好、还在临时目录里的一份导出。看过缺什么之后 `commit` 或 `discard`。
    public struct Prepared {
        /// 临时目录里做好的 `.unrd`。
        public let staging: URL
        /// 整个临时目录（`discard` / `commit` 后删掉）。
        public let tempRoot: URL
        /// 一个版本都没拿到的书（书名）：新的那份里打不开正文。
        public let missingBooks: [String]
        /// 拿到了一个以上版本、但还有版本没拿到的书（书名）。通常是早就没有文件的旧版本。
        public let missingVersions: [String]
        /// 从本机拷的 / 从服务器下的 PDF 份数。
        public let copiedPDFs: Int
        public let downloadedPDFs: Int
        /// 中途连不上服务器（之后的 PDF 不再去下，都算没拿到）。
        public let serverUnreachable: Bool
        /// 新工作区的 `workspace_id`。
        public let workspaceId: String
    }

    public enum Failure: LocalizedError, Equatable {
        case destinationIsWorkspace
        case notEnoughSpace(need: Int64, free: Int64)

        public var errorDescription: String? {
            switch self {
            case .destinationIsWorkspace:
                return NSLocalizedString("There’s already a workspace at that location. Choose another name.", comment: "")
            case .notEnoughSpace(let need, let free):
                func s(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
                return String(format: NSLocalizedString("Not enough disk space: needs %@, %@ available.", comment: ""), s(need), s(free))
            }
        }
    }

    // MARK: - 准备

    /// 在 [destination] 所在卷的临时目录里做出完整的一份。[store] 必须是这个工作区**正在用的那个实例**
    /// （同一路径同一实例红线）；[client] 为 nil = 连不上服务器的账号，本机没有的 PDF 都算没拿到。
    /// 取消（任务被取消）→ 抛 `CancellationError`，临时目录已删。
    public static func prepare(store: LibraryStore, folder: URL, name: String, near destination: URL,
                        client: ServerClient?, wid: String,
                        progress: @escaping @Sendable (Step, Double?) -> Void) async throws -> Prepared {
        let fm = FileManager.default
        let tempRoot = makeTempRoot(near: destination)
        let staging = tempRoot.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        do {
            // ① 资料库：一致快照 → 变成独立的本地工作区
            progress(.library, nil)
            let libPath = staging.appendingPathComponent("UniReader/library.sqlite").path
            let db = try WorkspaceCopy.snapshotLibrary(store, to: URL(fileURLWithPath: libPath))
            defer { db.close() }
            let newId = try makeStandalone(db, name: name)
            try Task.checkCancellation()

            // ② 图片 / 网页 / 笔记 / 回收站
            progress(.files, nil)
            try await copyFiles(store: store, db: db, from: folder, to: staging, client: client, wid: wid)
            try Task.checkCancellation()

            // ③ PDF：先排好每个版本从哪来、多大，看空间够不够，再动手
            progress(.checking, nil)
            var plan = try await planPDFs(db: db, folder: folder, client: client, wid: wid)
            let total = plan.items.reduce(Int64(0)) { $0 + $1.size }
            let need = Int64(Double(total + ServerSyncIO.size(URL(fileURLWithPath: libPath))) * 1.05)
            if let free = WorkspaceCopy.availableCapacity(destination.deletingLastPathComponent()), free < need {
                throw Failure.notEnoughSpace(need: need, free: free)
            }

            // ④ 拷 / 下
            let placed = try await placePDFs(&plan, db: db, staging: staging, client: client, wid: wid, total: total, progress: progress)
            try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")

            var missingBooks: [String] = [], missingVersions: [String] = []
            for doc in plan.docOrder {
                let got = placed.perDocument[doc] ?? 0, all = plan.versions[doc] ?? 0
                if got == 0 { missingBooks.append(plan.titles[doc] ?? doc) } else if got < all { missingVersions.append(plan.titles[doc] ?? doc) }
            }
            return Prepared(staging: staging, tempRoot: tempRoot, missingBooks: missingBooks, missingVersions: missingVersions,
                            copiedPDFs: placed.copied, downloadedPDFs: placed.downloaded,
                            serverUnreachable: plan.serverDown && client != nil, workspaceId: newId)
        } catch {
            try? fm.removeItem(at: tempRoot)
            throw error
        }
    }

    /// 笔记、服务器镜像、回收站整目录拷；图片 / 网页按库里的行拷，本机缓存里缺的从服务器补（补不下来不拦，同建缓存的口径）。
    private static func copyFiles(store: LibraryStore, db: SQLiteDB, from folder: URL, to staging: URL,
                                  client: ServerClient?, wid: String) async throws {
        let fm = FileManager.default
        for sub in ["Notes", SyncNotes.mirrorFolderName, "UniReader/Trash"] {
            let src = folder.appendingPathComponent(sub, isDirectory: true)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = staging.appendingPathComponent(sub, isDirectory: true)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }
        try WorkspaceCopy.copyAssets(of: store, from: folder, to: staging)
        guard let client else { return }
        do {
            try await ServerSyncIO.downloadMissingImages(db: db, folder: staging, client: client, wid: wid)
            try await ServerSyncIO.downloadMissingWebFiles(db: db, folder: staging, client: client, wid: wid)
        } catch is CancellationError {
            throw CancellationError()
        } catch {}
    }

    /// 一个 PDF 版本放到新工作区的哪、从哪来（`local` nil = 从服务器下）、多大。
    private struct PDFItem {
        let variantId: String, documentId: String, hash: String, rel: String
        /// 新库里没有这一行 location，放好后要补一行。
        let newLocation: Bool
        let local: URL?
        let size: Int64
    }

    /// 排好的 PDF 清单，与算缺了哪些书要用的书名 / 顺序 / 每本几个版本。
    private struct PDFPlan {
        var items: [PDFItem] = []
        var titles: [String: String] = [:]
        var docOrder: [String] = []
        var versions: [String: Int] = [:]
        /// 连不上 / 服务器出错过：后面的不再一个个等超时，都算没拿到。
        var serverDown: Bool
    }

    /// 每个版本：本机有就拷，没有就问服务器多大（服务器上也没有 → 不进清单）。
    private static func planPDFs(db: SQLiteDB, folder: URL, client: ServerClient?, wid: String) async throws -> PDFPlan {
        let rows = try db.query("""
        SELECT v.id, v.document_id, v.content_hash, d.title FROM variant v JOIN document d ON d.id=v.document_id
        ORDER BY d.sort_order, d.added_at, v.added_at
        """)
        var plan = PDFPlan(serverDown: client == nil)
        var used = Set<String>()
        for r in rows {
            guard let vid = r["id"] as? String, let doc = r["document_id"] as? String,
                  let hash = r["content_hash"] as? String else { continue }
            if plan.titles[doc] == nil { plan.docOrder.append(doc) }
            plan.titles[doc] = (r["title"] as? String) ?? ""
            plan.versions[doc, default: 0] += 1
            // 放在哪：这个版本已有的工作区内路径（新库里那行 location 原样有效）；没有 / 撞了 → `PDFs/<uuid>.pdf` 并补一行
            let existing = (try db.query("SELECT path FROM location WHERE variant_id=? AND in_workspace=1",
                                         [.text(vid)])).compactMap { $0["path"] as? String }
                .first { ServerSyncIO.isSafeRelative($0) && !used.contains($0) }
            let rel = existing ?? "PDFs/\(UUID().uuidString).pdf"
            if let src = ServerSyncIO.localPDF(db: db, folder: folder, variantId: vid) {
                used.insert(rel)
                plan.items.append(PDFItem(variantId: vid, documentId: doc, hash: hash, rel: rel, newLocation: existing == nil,
                                          local: src, size: ServerSyncIO.size(src)))
                continue
            }
            guard let client, !plan.serverDown else { continue }
            do {
                try Task.checkCancellation()
                guard let size = try await client.pdfSize(wid, hash: hash) else { continue }   // 服务器上也没有
                used.insert(rel)
                plan.items.append(PDFItem(variantId: vid, documentId: doc, hash: hash, rel: rel, newLocation: existing == nil,
                                          local: nil, size: size))
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                plan.serverDown = true
            }
        }
        return plan
    }

    /// 按清单拷 / 下；下载失败的跳过（连接类错误记成服务器连不上）。返回每本放好了几个版本与拷 / 下的个数。
    private static func placePDFs(_ plan: inout PDFPlan, db: SQLiteDB, staging: URL, client: ServerClient?, wid: String,
                                  total: Int64, progress: @escaping @Sendable (Step, Double?) -> Void) async throws
        -> (perDocument: [String: Int], copied: Int, downloaded: Int) {
        let fm = FileManager.default
        var placed: [String: Int] = [:]
        var copied = 0, downloaded = 0
        var done: Int64 = 0
        let count = plan.items.count
        for (i, it) in plan.items.enumerated() {
            try Task.checkCancellation()
            let base = done
            progress(.pdfs(i + 1, count), total > 0 ? Double(base) / Double(total) : nil)
            let dst = staging.appendingPathComponent(it.rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let src = it.local {
                try fm.copyItem(at: src, to: dst)
                copied += 1
            } else {
                guard let client, !plan.serverDown else { done += it.size; continue }
                do {
                    try await client.downloadPDF(wid, hash: it.hash, to: dst) { got in
                        progress(.pdfs(i + 1, count), total > 0 ? min(1, Double(base + got) / Double(total)) : nil)
                    }
                    downloaded += 1
                } catch let e as URLError where e.code == .cancelled {
                    throw CancellationError()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if error is URLError { plan.serverDown = true }
                    done += it.size
                    continue
                }
            }
            done += it.size
            if it.newLocation {
                try LibraryStore.insertLocation(db, variantId: it.variantId, path: it.rel, inWorkspace: true, isRelative: false,
                                                validatedAt: .now)
            }
            placed[it.documentId, default: 0] += 1
        }
        return (placed, copied, downloaded)
    }

    /// 快照库 → 独立的本地工作区：去掉服务器 meta 与基线表（`SyncClient.detach`），
    /// 换新的 `workspace_id`，名字 = 用户起的名字；借出记录（离线副本的血缘信息）不带。返回新 id。
    @discardableResult
    static func makeStandalone(_ db: SQLiteDB, name: String) throws -> String {
        try SyncClient.detach(db)
        let id = UUID().uuidString
        try db.transaction {
            try db.run("DELETE FROM meta WHERE key=?", [.text(MirrorStore.metaCheckouts)])
            for (k, v) in [("workspace_id", id), ("workspace_name", name)] {
                try db.setMetaValue(k, v)
            }
        }
        return id
    }

    // MARK: - 落地 / 放弃

    /// 挪到 [destination]。那里已经是一个工作区 → 拒绝（不能因为保存面板问过「替换」就删掉一整库笔记）；
    /// 是别的东西（用户在保存面板里确认了替换）→ 先移到废纸篓再挪过去（红线⑪：先留一份再删）。
    public static func commit(_ p: Prepared, to destination: URL) throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: p.tempRoot) }
        if fm.fileExists(atPath: destination.path) {
            if fm.fileExists(atPath: destination.appendingPathComponent("UniReader/library.sqlite").path) {
                throw Failure.destinationIsWorkspace
            }
            #if os(macOS)
            try fm.trashItem(at: destination, resultingItemURL: nil)
            #else
            try fm.removeItem(at: destination)
            #endif
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: p.staging, to: destination)
    }

    public static func discard(_ p: Prepared) {
        try? FileManager.default.removeItem(at: p.tempRoot)
    }

    // MARK: - 内部

    /// 目标所在卷上的临时目录（`commit` 时是同卷改名，瞬间完成）；那个卷不给建（网络盘等）就退回系统临时目录。
    private static func makeTempRoot(near destination: URL) -> URL {
        let fm = FileManager.default
        if let u = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                               appropriateFor: destination.deletingLastPathComponent(), create: true) {
            return u
        }
        let u = fm.temporaryDirectory.appendingPathComponent("unireader-export-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
