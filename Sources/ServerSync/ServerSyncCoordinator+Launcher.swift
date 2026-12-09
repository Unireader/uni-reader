import Foundation
import AppKit
import UniCore
import UniStore
import UniSync
import UniSyncClient

// 启动页：从服务器打开 / 下载到本机，工作区菜单的「下载为本地工作区」。
// （清理方案 63.8 从 `ServerSyncCoordinator.swift` 按职责拆出；状态都在主文件里。）

extension ServerSyncCoordinator {
    // MARK: - 下载为本地工作区（工作区菜单，§13.15）

    /// 在 [destination] 所在卷的临时目录里做出一份独立的本地工作区（`ServerExport.prepare`），还没挪过去。
    /// 名字取 [destination] 的文件名。连不上服务器的账号也能做：本机没有的 PDF 都算没拿到，由调用方告诉用户。
    func prepareLocalExport(_ m: WorkspaceManager, to destination: URL,
                            progress: @escaping (ServerExport.Step, Double?) -> Void) async throws -> ServerExport.Prepared {
        guard let store = m.store, let folder = m.folder, m.isServerWorkspace else { throw ServerSyncError.notOpen }
        let ep = endpoint(for: folder)
        let wid = ep?.wid ?? m.workspaceId ?? ""
        let name = destination.deletingPathExtension().lastPathComponent
        return try await ServerExport.prepare(store: store, folder: folder, name: name, near: destination,
                                              client: ep?.client, wid: wid) { step, f in
            Task { @MainActor in progress(step, f) }
        }
    }

    // MARK: - 从服务器打开 / 下载到本机（启动页）

    /// 启动页上一行服务器工作区的下载进度（2026-10-30 用户要求「启动页右键下载，下载进度显示在条目上」）。
    struct WorkspaceDownload: Equatable {
        /// 这一步在干什么（给人看）。
        var step: String
        /// 这一步的进度 0~1；nil = 还不知道总量。
        var fraction: Double?
    }


    /// 本机已有这个服务器工作区的缓存就直接用它；没有就下载快照建一份。返回缓存文件夹（调用方再 `route` 过去）。
    /// [progress] 只有发起这一趟的调用方收得到（撞上别人那一趟的只等结果）；进度同时记进 `workspaceDownloads`。
    func openFromServer(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo,
                        progress: ((String) -> Void)? = nil) async throws -> URL {
        try await ensureCache(a, ws, keepProgress: false, progress: progress)
    }

    func ensureCache(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo, keepProgress: Bool,
                             progress: ((String) -> Void)? = nil) async throws -> URL {
        if let running = cacheTasks[ws.id] { return try await running.value }
        if let existing = await Task.detached(operation: { ServerSyncIO.findCache(workspaceId: ws.id) }).value {
            return existing
        }
        if let running = cacheTasks[ws.id] { return try await running.value }   // 上面等的时候别人先开了一趟
        guard let client = ServerAccounts.shared.client(a) else { throw ServerSyncError.noAccount }
        let dir = ServerSyncIO.cachesRoot.appendingPathComponent(ServerSyncIO.hostFolderName(a.url), isDirectory: true)
        let name = ws.name.isEmpty ? L("Workspace") : ws.name
        let labels: [ServerSyncIO.Step: String] = [.library: L("Downloading the library…"),
                                                   .preparing: L("Preparing the local copy…"),
                                                   .images: L("Downloading images…")]
        let url = a.url, sid = a.serverId, wid = ws.id
        setWorkspaceDownload(wid, labels[.library] ?? "", nil)
        let task = Task.detached(priority: .userInitiated) { [weak self] () async throws -> URL in
            try await ServerSyncIO.createCache(in: dir, name: name, serverURL: url, serverId: sid,
                                               client: client, wid: wid, progress: { step in
                let text = labels[step] ?? ""
                Task { @MainActor in
                    progress?(text)
                    self?.setWorkspaceDownload(wid, text, nil)
                }
            }, fraction: { f in
                Task { @MainActor in self?.updateWorkspaceFraction(wid, f) }
            })
        }
        cacheTasks[wid] = task
        defer { cacheTasks[wid] = nil }
        do {
            let folder = try await task.value
            if !keepProgress { clearWorkspaceDownload(wid) }   // 要接着下 PDF 的，这一行的进度别断
            return folder
        } catch {
            clearWorkspaceDownload(wid)
            throw error
        }
    }

    /// 启动页右键「下载到本机」：建本机缓存，再把不大的 PDF 也下下来（本机缓存的口径：大 PDF 用到再下，方案 §0）。
    /// 已经开着它就只建缓存——开着时会话自己会预取。返回缓存文件夹。
    @discardableResult
    func downloadWorkspace(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo) async throws -> URL {
        let wid = ws.id
        let folder = try await ensureCache(a, ws, keepProgress: true)
        if let running = pdfTasks[wid] {   // 已经在下了：等那一趟
            _ = try? await running.task.value
            return folder
        }
        guard WorkspaceRegistry.shared.openManager(at: folder) == nil,
              let client = ServerAccounts.shared.client(a) else {
            clearWorkspaceDownload(wid)
            return folder
        }
        let checking = L("Checking which PDFs to download…")
        let format = L("Downloading PDFs (%d of %d)…")
        setWorkspaceDownload(wid, checking, nil)
        let token = UUID()
        let task = Task.detached(priority: .utility) { [weak self] in
            let list = try await ServerSyncIO.pendingPDFs(folder: folder, client: client, wid: wid,
                                                          maxBytes: Self.largePDFBytes,
                                                          always: ServerOfflinePrefs.keepOffline(wid),
                                                          never: ServerOfflinePrefs.onlineOnly(wid))
            // 打开前那一步会停掉这一趟；万一打开刚好落在建好缓存与开始下 PDF 之间，每本开始前再看一眼
            let notOpen: @Sendable () async -> Bool = {
                await MainActor.run { WorkspaceRegistry.shared.openManager(at: folder) == nil }
            }
            try await ServerSyncIO.downloadPDFs(list, folder: folder, client: client, wid: wid,
                                                keepGoing: notOpen) { i, n, got, total in
                let f = total > 0 ? min(1, Double(got) / Double(total)) : nil
                Task { @MainActor in self?.setWorkspaceDownload(wid, String(format: format, i, n), f) }
            }
        }
        pdfTasks[wid] = (token, task)
        defer {
            if pdfTasks[wid]?.token == token {
                pdfTasks[wid] = nil
                clearWorkspaceDownload(wid)
            }
        }
        do {
            try await task.value
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        }
        return folder
    }

    /// 右键「停止下载」：资料库那一步与 PDF 那一步都停。资料库没下完的不留半截（`createCache` 下在临时文件夹里）。
    func cancelWorkspaceDownload(_ wid: String) {
        cacheTasks[wid]?.cancel()
        pdfTasks[wid]?.task.cancel()
    }

    /// 「从服务器打开」的面板关了：停掉那份资料库下载（只停这一步；没下完的不留半截，`createCache` 下在临时文件夹里。决策 20，清理方案 P0-40）。
    func cancelOpenFromServer(_ wid: String) {
        cacheTasks[wid]?.cancel()
    }

    /// 停掉「下载到本机」还在下的 PDF（等它真停下来）。打开它之前、从服务器删除之前调。
    func stopWorkspacePDFs(_ wid: String) async {
        guard let running = pdfTasks[wid] else { return }
        running.task.cancel()
        _ = try? await running.task.value
    }

    func setWorkspaceDownload(_ wid: String, _ step: String, _ fraction: Double?) {
        let new = WorkspaceDownload(step: step, fraction: fraction)
        // 整百分点或这一步变了才发（每次发启动页都要找那一行）
        if let old = workspaceDownloads[wid], old.step == step,
           old.fraction.map({ Int($0 * 100) }) == fraction.map({ Int($0 * 100) }) { return }
        workspaceDownloads[wid] = new
    }

    func updateWorkspaceFraction(_ wid: String, _ fraction: Double?) {
        guard let cur = workspaceDownloads[wid] else { return }   // 下完之后迟到的进度别把这一行又点亮
        setWorkspaceDownload(wid, cur.step, fraction)
    }

    func clearWorkspaceDownload(_ wid: String) {
        if workspaceDownloads[wid] != nil { workspaceDownloads[wid] = nil }
    }
}
