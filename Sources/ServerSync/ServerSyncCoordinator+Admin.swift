import Foundation
import AppKit
import UniCore
import UniStore
import UniSync
import UniSyncClient

// 启动页右键与工作区菜单：改名、从服务器删除、文件夹改名、上传本地工作区、变回本地工作区。
// （清理方案 63.8 从 `ServerSyncCoordinator.swift` 按职责拆出；状态都在主文件里。）

extension ServerSyncCoordinator {
    // MARK: - 改名 / 从服务器删除（启动页右键）

    /// 改服务器工作区的名字。本机有副本时调用方走本机改名（`WorkspaceRenamer`），改完由同步带上去；
    /// 这里只给**本机没有副本**的用：让服务器直接改（别的设备下次同步拿到新名字）。
    func renameOnServer(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo, to name: String) async throws {
        guard let client = ServerAccounts.shared.client(a) else { throw ServerSyncError.noAccount }
        do {
            _ = try await client.renameWorkspace(ws.id, name: name)
        } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
            throw ServerSyncError.serverTooOld
        }
    }

    /// 本机副本已经改了名的服务器工作区：顺手让服务器也改（启动页的服务器那一段马上就是新名字，不用等同步）。
    func renameOnServer(folder: URL, to name: String) async throws {
        guard let ep = endpoint(for: folder) else { throw ServerSyncError.noAccount }
        do {
            _ = try await ep.client.renameWorkspace(ep.wid, name: name)
        } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
            throw ServerSyncError.serverTooOld
        }
    }

    /// 这台 Mac 上的副本在「从服务器删除」之后怎么处理的。
    enum LocalCopyFate: Equatable {
        case none
        /// App 缓存目录里的副本：移到了废纸篓（还能从废纸篓拿回来）。
        case trashed
        /// 就地变成缓存的原件（如移动硬盘上的）：变回了本地工作区，原地不动。
        case detached(URL)
    }

    /// 从服务器删除整个工作区（启动页右键、确认两次之后）。服务器那边先把它整个挪进回收站（90 天内能在服务器上找回）。
    /// 本机副本（[localCopy]）：App 缓存目录里的移到废纸篓；不在缓存目录里的（就地变成缓存的原件）变回本地工作区。
    /// 🔴 本机副本开着窗口时不许删（调用方先拦；这里再兜一道）。别的设备上的副本不动，它们之后同步会报「服务器上没有这个工作区」。
    func deleteFromServer(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo,
                          localCopy: URL?) async throws -> LocalCopyFate {
        if let localCopy, WorkspaceRegistry.shared.openManager(at: localCopy) != nil
            || WorkspaceRegistry.shared.hasWindow(forWorkspace: localCopy) {
            throw ServerSyncError.workspaceOpen
        }
        guard let client = ServerAccounts.shared.client(a) else { throw ServerSyncError.noAccount }
        // 还在建本机缓存的：停掉并等它收尾，免得删完之后才冒出一份缓存
        if let building = cacheTasks[ws.id] {
            building.cancel()
            _ = try? await building.value
        }
        await stopWorkspacePDFs(ws.id)
        do {
            try await client.deleteWorkspace(ws.id)
        } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
            throw ServerSyncError.serverTooOld
        } catch let e as ServerClient.Failure where e.status == 404 {
            // 别的设备已经删掉了：照常处理本机副本
        }
        guard let folder = localCopy else { return .none }
        let k = WorkspaceRegistry.key(folder)
        if let running = busy[k] {   // 关掉后那一轮还在跑：停掉再动文件夹
            running.task.cancel()
            await running.task.value
        }
        status[k] = nil
        if Self.isInCachesFolder(folder) {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
            WorkspaceRegistry.shared.removeRecent(folder)
            return .trashed
        }
        let store = try LibraryStore(workspaceFolder: folder)
        defer { store.close() }
        try ServerSyncIO.detach(store.connection, folder: folder)
        return .detached(folder)
    }

    // MARK: - 文件夹改名

    /// 工作区包改了名（`WorkspaceManager.rename` 联动包名）：按新路径重记各张表，否则开着时的推送找不到自己的会话。
    func folderMoved(from old: URL, to new: URL) {
        let ok = WorkspaceRegistry.key(old), nk = WorkspaceRegistry.key(new)
        guard ok != nk else { return }
        if let v = status.removeValue(forKey: ok) { status[nk] = v }
        if let v = busy.removeValue(forKey: ok) { busy[nk] = v }
        if let v = sessions.removeValue(forKey: ok) { sessions[nk] = v }
        if let v = downloads.removeValue(forKey: ok) { downloads[nk] = v }
        for (key, v) in downloadTasks where key.hasPrefix(ok + "\n") {
            downloadTasks[key] = nil
            downloadTasks[nk + key.dropFirst(ok.count)] = v
        }
    }

    /// 等这个工作区还在跑的那一轮（关掉后那一轮）跑完。没开着的工作区要用临时连接写库之前调。
    func waitForIdle(_ folder: URL) async {
        if let running = busy[WorkspaceRegistry.key(folder)] { await running.task.value }
    }

    /// 没开着的服务器工作区：用临时连接完整同步一轮（本机改了名字之后推上去）。
    func syncClosed(_ folder: URL) {
        guard let ep = endpoint(for: folder) else { return }
        _ = startClosedRound(folder, ep, after: busy[WorkspaceRegistry.key(folder)]?.task)
    }

    // MARK: - 上传本地工作区

    /// 把当前这个本地工作区传到服务器，成功后它就地变成这台服务器上那个工作区的本机缓存（方案 §5 第 4 步，内置盘的情形）。
    func upload(_ m: WorkspaceManager, to a: ServerAccount,
                progress: @escaping (String, Double) -> Void) async throws -> (ServerClient.WorkspaceInfo, missingPDFs: Int) {
        guard let store = m.store, let folder = m.folder else { throw ServerSyncError.notOpen }
        guard !m.isServerWorkspace else { throw ServerSyncError.alreadyOnServer }
        guard !m.isMirror, WorkspaceRegistry.shared.mirrorPath(forSource: folder, id: m.workspaceId) == nil else {
            throw ServerSyncError.hasOfflineCopy
        }
        guard let client = ServerAccounts.shared.client(a) else { throw ServerSyncError.noAccount }
        _ = try store.ensureWorkspaceId()
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("unireader-upload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        progress(L("Preparing…"), 0)
        let plan = try await Task.detached(priority: .userInitiated) {
            try ServerSyncIO.prepareUpload(store: store, folder: folder, staging: staging)
        }.value
        let libraryLabel = L("Uploading the library…")
        let filesFormat = L("Uploading files (%d of %d)…")
        let ws = try await ServerSyncIO.upload(plan, client: client) { index, count, fraction in
            let text = index == 0 ? libraryLabel : String(format: filesFormat, index, count)
            Task { @MainActor in progress(text, fraction) }
        }
        // 记成服务器工作区：主线程写（这条连接窗口也在用）
        try store.setMeta(SyncClient.metaServerURL, a.url)
        if let sid = a.serverId { try store.setMeta(SyncClient.metaServerID, sid) }
        try SyncClient.writeBase(store.connection, plan.base, pulledRev: ws.head)
        m.documentMarksChanged()   // 书行的提示 / 图标按服务器工作区与否画
        status[WorkspaceRegistry.key(folder)] = .synced(Date())
        workspaceOpened(m)
        return (ws, plan.missingPDFs)
    }

    // MARK: - 变回本地工作区

    /// 停掉同步、去掉库里记的服务器（`SyncClient.detach`），它就是普通的本地工作区了。服务器上那份不动，不连服务器也能做。
    /// 只给不在缓存目录里的（就地变成缓存的原件，如移动硬盘上的）用：缓存目录里的变回本地也还藏在 App 的数据目录里。
    func detach(_ m: WorkspaceManager) async throws {
        guard let store = m.store, let folder = m.folder, m.isServerWorkspace else { throw ServerSyncError.notOpen }
        let k = WorkspaceRegistry.key(folder)
        stopSession(folder)
        if let running = busy[k] {
            running.task.cancel()
            await running.task.value
        }
        try ServerSyncIO.detach(store.connection, folder: folder)
        status[k] = nil
        m.documentMarksChanged()   // 书行的提示 / 图标按服务器工作区与否画
    }

    /// 这个文件夹是不是 App 自己建的缓存（`cachesRoot` 下面）。
    nonisolated static func isInCachesFolder(_ folder: URL) -> Bool {
        folder.standardizedFileURL.path.hasPrefix(ServerSyncIO.cachesRoot.standardizedFileURL.path + "/")
    }
}
