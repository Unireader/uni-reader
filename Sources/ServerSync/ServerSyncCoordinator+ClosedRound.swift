import Foundation
import AppKit
import UniCore
import UniStore
import UniSync
import UniSyncClient

// 打开前 / 关闭后（没有活连接的时候）的那一轮。
// （清理方案 63.8 从 `ServerSyncCoordinator.swift` 按职责拆出；状态都在主文件里。）

extension ServerSyncCoordinator {
    // MARK: - 打开前 / 关闭后（没有活连接的时候）


    /// 打开服务器工作区之前（2026-11-28 用户定「先打开再异步同步」：原来先同步一轮最多等 3 秒，窗口要等它才出来）：
    /// 只做开窗前必须做的——停掉启动页「下载到本机」的 PDF 下载、取消还在跑的上一轮（临时连接，与窗口同时写库违反
    /// 「同一路径同一实例」红线）；同步交给开起来之后的会话：`watchLoop` 的长轮询在修订号不一致时立刻返回 → 马上拉，
    /// `workspaceOpened` 把会话标脏 → 约 2 秒后推（上次退出没推出去的改动）。
    func readyToOpen(_ folder: URL) async {
        let k = WorkspaceRegistry.key(folder)
        if let wid = LibraryStore.peekIdentity(folder: folder)?.id { await stopWorkspacePDFs(wid) }
        if let running = busy[k] {
            running.task.cancel()
            await running.task.value
        }
        if endpoint(for: folder) == nil, ServerSyncIO.serverURL(of: folder) != nil { status[k] = .noAccount }
    }

    /// 工作区最后一扇窗关掉、连接关闭之后：停掉会话，完整同步一轮（不等它）。
    func workspaceClosed(_ folder: URL) {
        stopSession(folder)
        // 退出过程中关掉的、且设置里没开「退出前与服务器同步」：不起这一轮（进程马上就退，起了也只会半途被杀）
        if AppDelegate.isTerminating, !Self.syncBeforeQuit { return }
        guard let ep = endpoint(for: folder) else { return }
        _ = startClosedRound(folder, ep, after: busy[WorkspaceRegistry.key(folder)]?.task)
    }

    func startClosedRound(_ folder: URL, _ ep: (client: ServerClient, wid: String),
                                  after previous: Task<Void, Never>? = nil) -> Task<Void, Never> {
        let k = WorkspaceRegistry.key(folder)
        let token = UUID()
        status[k] = .syncing
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            await previous?.value
            let result: Status
            do {
                var round = SyncClient.RoundReport()
                let notes = try await ServerSyncIO.closedRound(folder: folder, client: ep.client, wid: ep.wid,
                                                               guardDeletes: true, onRound: { round = $0 })
                Self.logNotes(notes, folder: folder, round: "closed")
                let report = round
                await MainActor.run { [weak self] in self?.record(k, round: report) }
                result = .synced(Date())
            } catch let blocked as SyncDeleteGuard.Blocked {
                // 没有界面可问：先不同步，等工作区开着时在菜单里确认
                DiagLog.ws("[SYNC] 关着时这一轮要删 \(blocked.excess.total) 行，超过阈值，先不同步（等用户确认）")
                result = .needsConfirm(blocked.excess.total)
            } catch {
                result = Self.classify(error)
            }
            await MainActor.run {
                guard let self else { return }
                self.status[k] = result
                if self.busy[k]?.token == token { self.busy[k] = nil }
            }
        }
        busy[k] = (token, task)
        return task
    }
}
