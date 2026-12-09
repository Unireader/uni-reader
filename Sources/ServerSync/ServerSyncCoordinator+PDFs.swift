import Foundation
import AppKit
import UniCore
import UniStore
import UniSync
import UniSyncClient

// PDF：后台预取小文件、按需下载、保持离线 / 移除本机文件。
// （清理方案 63.8 从 `ServerSyncCoordinator.swift` 按职责拆出；状态都在主文件里。）

extension ServerSyncCoordinator {
    // MARK: - PDF


    func downloadProgress(_ m: WorkspaceManager, documentId: String) -> Double? {
        m.folder.flatMap { downloads[WorkspaceRegistry.key($0)]?[documentId] }
    }

    /// 本机没文件的书：服务器上有、而且不大的，后台下载下来。本设备的偏好（`ServerOfflinePrefs`）：
    /// 「保持离线」的不管多大都下、排在前面；「移除本机文件」过的不下（用户明说过不要放在本机）。
    func prefetchSmallPDFs(_ m: WorkspaceManager) async {
        guard let folder = m.folder, let ep = endpoint(for: folder) else { return }
        let keep = ServerOfflinePrefs.keepOffline(m.workspaceId), skip = ServerOfflinePrefs.onlineOnly(m.workspaceId)
        let docs = m.documents.filter { keep.contains($0.id) } + m.documents.filter { !keep.contains($0.id) }
        for doc in docs where !skip.contains(doc.id) && !m.hasLocalFile(doc.id) {
            if Task.isCancelled || m.store == nil { return }
            let limit: Int64? = keep.contains(doc.id) ? nil : Self.largePDFBytes
            _ = try? await fetchDocument(m, documentId: doc.id, folder: folder, ep: ep, maxBytes: limit)
        }
    }

    /// 用户点「从服务器下载」（侧栏右键 / 占位页按钮）：不管多大都下（第一个服务器上有的版本）。
    /// 用户要了 = 不再是「只在服务器上」（之后后台补文件照常对待它）。
    func downloadPDF(_ m: WorkspaceManager, documentId: String) async throws {
        guard let folder = m.folder else { return }
        guard let ep = endpoint(for: folder) else { throw ServerSyncError.noAccount }
        ServerOfflinePrefs.setOnlineOnly([documentId], false, wid: m.workspaceId)
        guard try await fetchDocument(m, documentId: documentId, folder: folder, ep: ep, maxBytes: nil) else {
            throw ServerSyncError.notOnServer
        }
    }

    /// 下一本书：第一个服务器上有的版本；给了 [maxBytes] 就只下不超过它的（后台预取）。返回下了没有。
    /// 用户点的那条（`maxBytes == nil`）一开始就记进 `downloads`，行上当场有反应；预取等真开始下了才记，免得大书闪一下。
    func fetchDocument(_ m: WorkspaceManager, documentId: String, folder: URL,
                               ep: (client: ServerClient, wid: String), maxBytes: Int64?) async throws -> Bool {
        let k = WorkspaceRegistry.key(folder)
        let tk = k + "\n" + documentId
        if let running = downloadTasks[tk] {
            let done = try await running.task.value
            // 撞上的是后台预取、而它嫌太大没下：用户要的这趟自己再下
            if done || maxBytes != nil { return done }
        }
        let task = Task { @MainActor [weak self] () async throws -> Bool in
            for v in m.variants(documentId: documentId) {
                guard let size = try await ep.client.pdfSize(ep.wid, hash: v.contentHash) else { continue }
                if let maxBytes, size > maxBytes { return false }
                guard let self else { return false }
                self.setDownload(k, documentId, 0)
                try await self.fetchPDF(m, variant: v, folder: folder, ep: ep) { [weak self] got in
                    let f = size > 0 ? min(1, Double(got) / Double(size)) : 0
                    Task { @MainActor in self?.setDownload(k, documentId, f) }
                }
                return true
            }
            return false
        }
        let token = UUID()
        downloadTasks[tk] = (token, task)
        if maxBytes == nil { setDownload(k, documentId, 0) }
        defer {
            // 只收自己那一趟（等着它的人可能已经接着开了下一趟）
            if downloadTasks[tk]?.token == token {
                downloadTasks[tk] = nil
                setDownload(k, documentId, nil)
            }
        }
        return try await task.value
    }

    /// 进度只在整百分点变了才发（每次发都会让侧栏去找那一行）；完成 / 失败传 nil 清掉。
    func setDownload(_ k: String, _ documentId: String, _ fraction: Double?) {
        guard let fraction else {
            guard downloads[k]?[documentId] != nil else { return }
            downloads[k]?[documentId] = nil
            if downloads[k]?.isEmpty == true { downloads[k] = nil }
            return
        }
        // 下完之后迟到的进度回调别把这一行又点亮
        guard downloadTasks[k + "\n" + documentId] != nil else { return }
        if let old = downloads[k]?[documentId], Int(old * 100) == Int(fraction * 100) { return }
        downloads[k, default: [:]][documentId] = fraction
    }

    /// 下载一份 PDF：有工作区内的 location 但文件不在 → 下到那个路径；否则下到 `PDFs/<hash>.pdf` 并补一条 location。
    /// 下完发 `.serverPDFDownloaded`，开着这本书（显示「还没有下载」）的标签据此重新载入。
    func fetchPDF(_ m: WorkspaceManager, variant v: LibVariant, folder: URL,
                          ep: (client: ServerClient, wid: String),
                          progress: @escaping @Sendable (Int64) -> Void) async throws {
        let existing = m.locations(documentId: v.documentId).first { $0.variantId == v.id && $0.inWorkspace }
        var rel = existing?.path ?? "PDFs/\(v.contentHash).pdf"
        // 按哈希起的名字被别的版本占着（那份文件原地改过内容、关联成了新版本）：另起一个名字，别把它盖掉
        if existing == nil, (try? m.store?.locationExists(path: rel)) == true { rel = "PDFs/\(UUID().uuidString).pdf" }
        try await ep.client.downloadPDF(ep.wid, hash: v.contentHash, to: folder.appendingPathComponent(rel),
                                        progress: progress)
        guard let store = m.store else { return }
        if existing == nil { _ = try store.addLocation(variantId: v.id, path: rel, inWorkspace: true) }
        m.refreshLocalFileFlags()
        NotificationCenter.default.post(name: .serverPDFDownloaded, object: m, userInfo: ["documentId": v.documentId])
    }

    // MARK: - 保持离线 / 移除本机文件（书库右键，§13.15）

    /// 勾上 / 取消「保持离线」（本设备的偏好，`ServerOfflinePrefs`）。返回勾上后本机还没有文件、要马上下的那几本
    /// （调用方照「从服务器下载」那样下，失败了告诉用户）。
    func setKeepOffline(_ m: WorkspaceManager, ids: Set<String>, on: Bool) -> [String] {
        ServerOfflinePrefs.setKeepOffline(ids, on, wid: m.workspaceId)
        m.objectWillChange.send()      // 侧栏那一行的标记跟着变
        guard on else { return [] }
        return m.documents.map(\.id).filter {
            ids.contains($0) && !m.hasLocalFileCached($0) && downloadProgress(m, documentId: $0) == nil
        }
    }

    func isKeptOffline(_ m: WorkspaceManager, documentId: String) -> Bool {
        ServerOfflinePrefs.keepOffline(m.workspaceId).contains(documentId)
    }

    /// 「移除本机文件」：删掉这本书在工作区里的 PDF 文件，库里的行（含那条工作区内 location）不动——之后再下载还落回原处，
    /// 笔记、笔迹都在库里不受影响。
    ///
    /// 🔴 顺序（红线⑪ 的精神：先确认另有一份，再删）：
    /// ① 正在下载、正开着（任何一扇阅读窗口或参考窗显示着它）的不许删；
    /// ② **逐个问服务器**这份内容（按哈希）在不在、大小对不对——不在就是删唯一的一份，拒绝；
    /// ③ 记成「只在服务器上」（同时取消「保持离线」），免得后台补文件马上又下回来；
    /// ④ 才删文件。工作区外的文件（用户自己的文件）一律不碰。
    func removeLocalFile(_ m: WorkspaceManager, documentId: String) async throws {
        guard let folder = m.folder, m.isServerWorkspace else { throw ServerSyncError.notOpen }
        guard let ep = endpoint(for: folder) else { throw ServerSyncError.noAccount }
        if downloadProgress(m, documentId: documentId) != nil { throw ServerSyncError.downloading }
        if Self.isShowing(m, documentId) { throw ServerSyncError.documentOpen }
        var files: [(hash: String, url: URL)] = []
        let locations = m.locations(documentId: documentId)
        for v in m.variants(documentId: documentId) {
            for l in locations where l.variantId == v.id && l.inWorkspace && ServerSyncIO.isSafeRelative(l.path) {
                let url = folder.appendingPathComponent(l.path)
                if FileManager.default.fileExists(atPath: url.path), !files.contains(where: { $0.url == url }) {
                    files.append((v.contentHash, url))
                }
            }
        }
        guard !files.isEmpty else { throw ServerSyncError.notInWorkspace }
        for f in files {
            let size = try await ep.client.pdfSize(ep.wid, hash: f.hash)
            guard let size, size == ServerSyncIO.size(f.url) else { throw ServerSyncError.onlyCopy }
        }
        // 问服务器的这段时间里用户可能点开了它
        if Self.isShowing(m, documentId) { throw ServerSyncError.documentOpen }
        ServerOfflinePrefs.setOnlineOnly([documentId], true, wid: m.workspaceId)
        defer { m.refreshLocalFileFlags() }
        for f in files { try FileManager.default.removeItem(at: f.url) }
        DiagLog.ws("[SYNC] 移除本机文件：\(m.document(id: documentId)?.title ?? documentId)（\(files.count) 份，服务器上都在）")
    }

    /// 这本书眼下有没有被显示着（阅读窗口的标签、参考窗）。
    static func isShowing(_ m: WorkspaceManager, _ documentId: String) -> Bool {
        m.readers.all.contains { $0.isShowing(documentId: documentId) }
    }
}
