import Foundation
import AppKit
import UniCore
import UniStore
import UniSync
import UniSyncClient

/// 服务器工作区的同步调度（方案 `SERVER-MODE-PLAN.md §4.3` 的 S2 档）。IO 在 `ServerSyncIO`，这里管时机、状态与界面要的数据。
///
/// | 时机 | 做什么 | 用哪条连接 |
/// |---|---|---|
/// | 打开前（`readyToOpen`，2026-11-28 起） | **不同步**：只停掉启动页的 PDF 下载、取消上一轮，马上开窗；开起来后由开着时那套接手 | — |
/// | 开着时（S4，`+LiveSession`） | 推：改完停手 2 秒、至少隔 5 秒、每分钟兜底、切到后台 / 手点（`PushSchedule`）；拉：挂着等服务器通知，有动静就拉、写进开着的文档（`WorkspaceManager+ServerLive`）；顺带后台下载小 PDF | 窗口那条连接，主线程 |
/// | 关掉后（`workspaceClosed`） | 完整一轮 | 临时连接（窗口那条已经关了） |
///
/// 🔴 同一工作区一次只跑一轮（`busy`）。打开时**先取消**关闭后那一轮再开窗：那一轮用的是临时连接，与新开的窗口
/// 同时写库就违反「同一路径同一实例」红线（`WorkspaceRegistry`）。取消是安全的——推上去而基线没记的下一轮再推，
/// 拉下来还没应用的修订号没记、下一轮重拉（`SyncClient.roundAsync`）。
@MainActor
final class ServerSyncCoordinator: ObservableObject {
    static let shared = ServerSyncCoordinator()

    // 各部分（`ServerSyncCoordinator+*.swift`）用到的状态：扩展里不能放存储属性，统一放这里
    /// 正在跑的「打开前 / 关闭后」那一轮：工作区键 → 这一轮（同一工作区一次只跑一轮）。
    var busy: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    /// 开着的服务器工作区：工作区键 → 会话（推送时机、等通知的任务…，`+LiveSession`）。
    var sessions: [String: Session] = [:]
    /// 已经挂上「切到别的 App 就推」的通知了。
    var observing = false
    /// 正在下载的书：工作区键 → 文档 id → 进度（0~1）。侧栏那一行与阅读区占位页都看它（2026-10-29 用户要求「下载进度显示在条目上」）。
    @Published var downloads: [String: [String: Double]] = [:]
    /// 同一本只下一趟：侧栏右键、占位页按钮、后台预取可能撞上同一本，后来的等先来的那一趟。键 = 工作区键 + 文档 id。
    var downloadTasks: [String: (token: UUID, task: Task<Bool, Error>)] = [:]
    /// 工作区 id → 下载进度。启动页那一行看它。
    @Published var workspaceDownloads: [String: WorkspaceDownload] = [:]
    /// 建本机缓存（资料库 + 图片）：同一个工作区只跑一趟，启动页点开、右键下载、「从服务器打开」面板撞上了等同一趟。
    var cacheTasks: [String: Task<URL, Error>] = [:]
    /// 「下载到本机」的第二步（不大的 PDF）。打开这个工作区之前先停掉它（`readyToOpen`）。
    var pdfTasks: [String: (token: UUID, task: Task<Void, Error>)] = [:]

    enum Status: Equatable {
        case synced(Date)
        case syncing
        /// 连不上服务器：照常用本机缓存。
        case offline(String)
        case failed(String)
        /// 本机没有这台服务器的令牌（没连过、或在设置里断开了）。
        case noAccount
        /// 这次要从服务器删的行太多，先停下等用户确认（`SERVER-MODE-PLAN.md §4.6`；关联值 = 几行）。
        case needsConfirm(Int)
    }

    // MARK: - 删得太多先问 / 冲突报告（§4.6）

    /// 等确认的那批删除（按工作区）。确认 = `confirmDeletes`，之后这一批放行。
    var pendingDeletes: [String: SyncDeleteGuard.Excess] = [:]
    var allowedDeletes: [String: Set<String>] = [:]

    func pendingDeletes(of folder: URL?) -> SyncDeleteGuard.Excess? {
        folder.flatMap { pendingDeletes[WorkspaceRegistry.key($0)] }
    }

    /// 已经主动弹过确认框的那一批（按工作区，存删除行的键）：同一批只弹一次（同一工作区开着几扇窗也只弹一扇），
    /// 点了「以后再说」不追着弹；又多删了别的 = 新的一批，再弹。2026-11-24 用户嫌只在菜单里一行不明显。
    func claimDeletePrompt(of folder: URL?) -> SyncDeleteGuard.Excess? {
        guard let folder, let x = pendingDeletes(of: folder) else { return nil }
        let k = WorkspaceRegistry.key(folder)
        guard promptedDeletes[k] != x.keys else { return nil }
        promptedDeletes[k] = x.keys
        return x
    }
    var promptedDeletes: [String: Set<String>] = [:]

    /// 用户确认了：放行这一批删除，马上推。
    func confirmDeletes(_ m: WorkspaceManager) {
        guard let folder = m.folder else { return }
        let k = WorkspaceRegistry.key(folder)
        guard let x = pendingDeletes.removeValue(forKey: k) else { return }
        allowedDeletes[k] = x.keys
        Task { await push(m) }
    }

    /// 一处冲突（同步时两边改了同一行，已按规则自动处理；这里只是让用户看得到）。App 开着期间攒着，最多留 200 条。
    struct ConflictEntry: Equatable, Identifiable {
        let id = UUID()
        var at: Date
        /// 一句话：哪种东西、怎么回事、留了哪一份。
        var text: String
    }

    @Published private(set) var conflicts: [String: [ConflictEntry]] = [:]

    func conflicts(of folder: URL?) -> [ConflictEntry] { folder.flatMap { conflicts[WorkspaceRegistry.key($0)] } ?? [] }
    func clearConflicts(of folder: URL?) { if let folder { conflicts[WorkspaceRegistry.key(folder)] = nil } }

    func record(_ k: String, _ texts: [String]) {
        guard !texts.isEmpty else { return }
        let now = Date()
        var list = conflicts[k] ?? []
        list.append(contentsOf: texts.map { ConflictEntry(at: now, text: $0) })
        conflicts[k] = Array(list.suffix(200))
        DiagLog.ws("[SYNC] 冲突 \(texts.count) 处：" + texts.prefix(5).joined(separator: "；"))
    }

    /// 推送时服务器报回来的冲突 → 一句话。
    nonisolated static func describe(_ c: SyncWire.Conflict) -> String {
        let what: String
        switch c.kind {
        case .bothModified: what = L("changed on both sides")
        case .deleteVsEdit: what = L("deleted on one side, edited on the other")
        case .bothAdded: what = L("added on both sides")
        }
        let kept = c.keptServer ? L("kept the server’s version") : L("kept this Mac’s version")
        return "\(tableName(c.table)) · \(what) · \(kept)"
    }

    /// 拉取时本机按冲突规则处理掉的一处 → 一句话（`.source` = 服务器那份；口径同上面推送那条）。
    nonisolated static func describe(_ c: MirrorDiff.Conflict) -> String {
        let what: String
        switch c.kind {
        case .bothModified: what = L("changed on both sides")
        case .deleteVsEdit: what = L("deleted on one side, edited on the other")
        case .bothAdded: what = L("added on both sides")
        }
        let kept = c.kept == .source ? L("kept the server’s version") : L("kept this Mac’s version")
        return "\(tableName(c.table)) · \(what) · \(kept)"
    }

    /// 表名的日常说法（冲突报告 / 删除确认里用；与离线副本报告共用一份，`MirrorReport.tableName`）。
    nonisolated static func tableName(_ table: String) -> String { MirrorReport.tableName(table) }

    func record(_ k: String, round: SyncClient.RoundReport) {
        record(k, round.push.conflicts.map(Self.describe) + round.pull.conflicts.map(Self.describe))
    }

    // MARK: - 退出前（`AppDelegate.applicationShouldTerminate`）

    /// 退出前有没有要等的：还开着的服务器工作区（要推一次）、关窗后正在跑的那一轮。
    var hasPendingWork: Bool { !busy.isEmpty || !sessions.isEmpty }

    /// 设置「退出前与服务器同步」（服务器设置页），**默认关**（用户 2026-11-28 定：退出要快）。
    /// 关着时：退出不等同步、也不起「关闭后那一轮」；没推出去的改动（开着时停手 2 秒就推，通常只差退出前几秒的）
    /// 下次打开这个工作区后照常推出去（`readyToOpen` / `workspaceOpened`：标脏，约 2 秒后推）。键与 `ServerSettingsView` 同一把。
    nonisolated static let syncBeforeQuitKey = "serverSyncBeforeQuit"
    nonisolated static var syncBeforeQuit: Bool { UserDefaults.standard.bool(forKey: syncBeforeQuitKey) }

    /// 退出前把改动送出去，最多等 `timeout` 秒：还开着的服务器工作区各推一次（只推不拉），关窗后正在跑的那一轮等它收尾。
    /// 连不上 / 太慢就不等了——改动没丢，下次打开前照常同步。
    func waitForQuit(timeout: TimeInterval) async {
        var done = false
        let closing = busy.values.map(\.task)
        let managers = sessions.values.compactMap(\.manager)
        Task { @MainActor in
            for m in managers { await self.push(m) }
            for t in closing { await t.value }
            done = true
        }
        let deadline = Date().addingTimeInterval(timeout)
        while !done, Date() < deadline { await Self.pause(0.05) }
        if !done {
            for t in closing { t.cancel() }
            DiagLog.ws("[SYNC] 退出前同步没在 \(Int(timeout)) 秒内做完，不等了（下次打开前会再同步）")
        }
    }

    @Published var status: [String: Status] = [:]

    func status(of folder: URL?) -> Status? { folder.flatMap { status[WorkspaceRegistry.key($0)] } }

    /// 「大 PDF」的界限：小于它的打开工作区后在后台自动下载，大的等点开再下（方案 §4.1，默认 50MB）。
    /// 键与设置页 `ServerSettingsView.largePDFMB` 同一把，默认值也一致。
    nonisolated static var largePDFBytes: Int64 {
        Int64(max(1, UserDefaults.standard.object(forKey: "serverLargePDFMB") as? Int ?? 50)) * 1_048_576
    }

    /// 是不是服务器工作区（见 `ServerSyncIO.serverURL`）。
    nonisolated static func serverURL(of folder: URL) -> String? { ServerSyncIO.serverURL(of: folder) }

    /// 连这个工作区要用的客户端 + 工作区 id。没有令牌 = nil。
    /// 开着的工作区用会话开始时从它自己那条连接读好的服务器记录（推送每秒判断一次、长轮询一轮一次，原来每次都另开两条短连接偷看库）；
    /// 没开着的偷看一眼。账号 / 令牌每次现查（内存里），用户中途登录了下一次就用得上。
    func endpoint(for folder: URL) -> (client: ServerClient, wid: String)? {
        guard let link = sessions[WorkspaceRegistry.key(folder)]?.link ?? ServerSyncIO.serverLink(of: folder),
              let wid = link.workspaceId,
              let account = ServerAccounts.shared.account(serverId: link.serverId, url: link.url),
              let client = ServerAccounts.shared.client(account) else { return nil }
        return (client, wid)
    }

    // MARK: - 错误

    nonisolated static func classify(_ error: Error) -> Status {
        if error is CancellationError { return .offline(L("Timed out; using the local copy")) }
        if let e = error as? URLError {
            return e.code == .cancelled ? .offline(L("Timed out; using the local copy")) : .offline(e.localizedDescription)
        }
        if let e = error as? ServerSyncError, e == .noAccount { return .noAccount }
        return .failed(error.localizedDescription)
    }
}

extension Notification.Name {
    /// 服务器工作区里一本书下载完了（object = `WorkspaceManager`，userInfo `documentId`）。
    static let serverPDFDownloaded = Notification.Name("com.xvan.UniReader.serverPDFDownloaded")
}

enum ServerSyncError: LocalizedError, Equatable {
    case noAccount, notOnServer, notOpen, alreadyOnServer, hasOfflineCopy, serverTooOld, workspaceOpen
    case downloading, documentOpen, notInWorkspace, onlyCopy

    var errorDescription: String? {
        switch self {
        case .noAccount: return L("This Mac isn’t connected to that server. Connect it in Settings › Servers.")
        case .notOnServer: return L("The server doesn’t have this PDF either.")
        case .notOpen: return L("The workspace isn’t open.")
        case .alreadyOnServer: return L("This workspace is already on a server.")
        case .hasOfflineCopy: return L("This workspace has an offline copy. Sync it back and delete it before uploading.")
        case .serverTooOld: return L("The server program is too old for this. Update the server first.")
        case .workspaceOpen: return L("Close this workspace’s windows first.")
        case .downloading: return L("It’s still downloading.")
        case .documentOpen: return L("It’s open. Close its tab (and the reference window, if it shows it) first.")
        case .notInWorkspace: return L("Its file isn’t inside the workspace, so there’s nothing to remove here.")
        case .onlyCopy: return L("The server doesn’t have this PDF (it may not have been uploaded yet). The file on this Mac is the only copy, so it wasn’t removed.")
        }
    }
}

// MARK: - WorkspaceManager

extension WorkspaceManager {
    /// 连的哪台服务器（`meta.srv_url`）；本地工作区 = nil。
    var serverURL: String? {
        let v = store?.meta(SyncClient.metaServerURL)
        return (v?.isEmpty ?? true) ? nil : v
    }

    var isServerWorkspace: Bool { serverURL != nil }
}
