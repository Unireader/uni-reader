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
/// | 打开前（`readyToOpen`，2026-11-28 起） | **不同步**：只停掉启动页的 PDF 下载、取消上一轮，马上开窗；开起来后由开着时那套接手（立刻拉、约 2 秒后推） | — |
/// | 打开前（`prepareToOpen`，旧，已无调用方） | 完整一轮：推 + 拉 + 补图片，限时，超时就取消、照常开本机缓存 | 临时连接（此刻还没有 `WorkspaceManager`） |
/// | 开着时（每 60 秒 / App 切到后台 / 手动） | **只推不拉**：不往开着的文档里写（那是 S4 的事）；顺带后台下载小 PDF | 窗口那条连接，基线写在主线程、不开事务 |
/// | 关掉后（`workspaceClosed`） | 完整一轮 | 临时连接（窗口那条已经关了） |
///
/// 🔴 同一工作区一次只跑一轮（`busy`）。打开时**先取消**关闭后那一轮再开窗：那一轮用的是临时连接，与新开的窗口
/// 同时写库就违反「同一路径同一实例」红线（`WorkspaceRegistry`）。取消是安全的——推上去而基线没记的下一轮再推，
/// 拉下来还没应用的修订号没记、下一轮重拉（`SyncClient.roundAsync`）。
@MainActor
final class ServerSyncCoordinator: ObservableObject {
    static let shared = ServerSyncCoordinator()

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
    private(set) var pendingDeletes: [String: SyncDeleteGuard.Excess] = [:]
    private var allowedDeletes: [String: Set<String>] = [:]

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
    private var promptedDeletes: [String: Set<String>] = [:]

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

    private func record(_ k: String, _ texts: [String]) {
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

    /// 表名的日常说法（冲突报告 / 删除确认里用）。
    nonisolated static func tableName(_ table: String) -> String {
        switch table {
        case "document", "variant", "location": return L("Book")
        case "note": return L("Annotation or ink stroke")
        case "ink_layer": return L("Ink layer")
        case "scratch_pad": return L("Scratchpad")
        case "board_note", "board_page": return L("Board")
        case "board_item": return L("Board stroke or image")
        case "exercise": return L("Exercise")
        case "exercise_attempt": return L("Exercise answer")
        case "md_doc": return L("Markdown note")
        case "agent_context": return L("Agent context")
        case "meta": return L("Workspace setting")
        default: return table
        }
    }

    private func record(_ k: String, round: SyncClient.RoundReport) {
        record(k, round.push.conflicts.map(Self.describe) + round.pull.conflicts.map(Self.describe))
    }

    // MARK: - 退出前（`AppDelegate.applicationShouldTerminate`）

    /// 退出前有没有要等的：还开着的服务器工作区（要推一次）、关窗后正在跑的那一轮。
    var hasPendingWork: Bool { !busy.isEmpty || !sessions.isEmpty }

    /// 设置「退出前与服务器同步」（服务器设置页），**默认关**（用户 2026-11-28 定：退出要快）。
    /// 关着时：退出不等同步、也不起「关闭后那一轮」；没推出去的改动（开着时停手 2 秒就推，通常只差退出前几秒的）
    /// 下次打开这个工作区前照常同步（`prepareToOpen`）。键与 `ServerSettingsView` 同一把。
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

    @Published private(set) var status: [String: Status] = [:]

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
    private func endpoint(for folder: URL) -> (client: ServerClient, wid: String)? {
        guard let link = sessions[WorkspaceRegistry.key(folder)]?.link ?? ServerSyncIO.serverLink(of: folder),
              let wid = link.workspaceId,
              let account = ServerAccounts.shared.account(serverId: link.serverId, url: link.url),
              let client = ServerAccounts.shared.client(account) else { return nil }
        return (client, wid)
    }

    // MARK: - 打开前 / 关闭后（没有活连接的时候）

    private var busy: [String: (token: UUID, task: Task<Void, Never>)] = [:]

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

    /// 打开服务器工作区之前：取消还在跑的上一轮，再同步一轮，最多等 [timeout] 秒。（旧做法，现由 `readyToOpen` 代替）
    func prepareToOpen(_ folder: URL, timeout: TimeInterval) async {
        let k = WorkspaceRegistry.key(folder)
        // 启动页「下载到本机」还在下 PDF：停掉（开着时由会话自己预取，两边别同时写同一份文件）
        if let wid = LibraryStore.peekIdentity(folder: folder)?.id { await stopWorkspacePDFs(wid) }
        if let running = busy[k] {
            running.task.cancel()
            await running.task.value
        }
        guard let ep = endpoint(for: folder) else {
            if ServerSyncIO.serverURL(of: folder) != nil { status[k] = .noAccount }
            return
        }
        let task = startClosedRound(folder, ep)
        let timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            task.cancel()
        }
        await task.value
        timer.cancel()
    }

    /// 工作区最后一扇窗关掉、连接关闭之后：停掉会话，完整同步一轮（不等它）。
    func workspaceClosed(_ folder: URL) {
        stopSession(folder)
        // 退出过程中关掉的、且设置里没开「退出前与服务器同步」：不起这一轮（进程马上就退，起了也只会半途被杀）
        if AppDelegate.isTerminating, !Self.syncBeforeQuit { return }
        guard let ep = endpoint(for: folder) else { return }
        _ = startClosedRound(folder, ep, after: busy[WorkspaceRegistry.key(folder)]?.task)
    }

    private func startClosedRound(_ folder: URL, _ ep: (client: ServerClient, wid: String),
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

    // MARK: - 开着时（S4：几秒内推出去、服务器一有动静就拉）

    private final class Session {
        weak var manager: WorkspaceManager?
        /// 连的哪台服务器上的哪个工作区（开工作区时从它自己那条连接读一次，`endpoint(for:)` 用）
        var link: ServerSyncIO.ServerLink?
        /// 每秒一次：发现本机改了东西 → 停手 2 秒后推；兜底每分钟推一次（笔记文件的改动不经过库）。
        var timer: Timer?
        var pushing = false
        var pulling = false
        var prefetch: Task<Void, Never>?
        /// 挂着等服务器通知的那个任务（`watchLoop`）。
        var watch: Task<Void, Never>?
        /// 开着时补拉旧版跳过的新表（`catchUpWhileOpen`），开工作区时跑一次。
        var catchUp: Task<Void, Never>?
        /// 上次处理完时服务器的笔记文件修订号（0 = 还没处理过，开头会过一遍）。
        var noteHead: UInt64 = 0
        /// 这条库连接累计改过的行数（`SQLiteDB.totalChanges`）：变了 = 本机改了东西。
        var seenChanges = 0
        /// 本机最后一次改动的时刻；nil = 没有待推的。
        var dirtyAt: Date?
        /// 库里可能有还没推上去的改动（库连接改过行、或上次比对 / 推送没走完）。为假时定时推送只推笔记文件，
        /// 不做库比对——那一步要整表读出全部同步表再逐行算 SHA-256，且整条语句占着库锁（主线程的读写都得等）。
        /// 开工作区时为真：先比对一次，把上次没推出去的送上去。
        var dbPending = true
        var lastPush = Date.distantPast
        var noteSaved: NSObjectProtocol?
        /// 块向量上传（`ServerVectorSync`）：上次检查的时刻、上次传成功时索引的向量指纹、正在传的任务。
        var vectorCheckedAt = Date.distantPast
        var vectorSig: String?
        var vectors: Task<Void, Never>?
        /// 服务器程序太旧、没有向量接口：到这个时刻之前不再试（服务器可能中途升级，不能整个会话都不试）。
        var vectorsRetryAt = Date.distantPast
    }

    /// 停手多久再推（用户定：「在线时改完停 2 秒推送」，方案 §4.3）与两次推送之间至少隔多久（全量比对要读全库，别太勤）。
    private static let quietBeforePush: TimeInterval = 2
    private static let minPushInterval: TimeInterval = 5
    private static let heartbeat: TimeInterval = 60

    private var sessions: [String: Session] = [:]
    private var observing = false

    /// 服务器工作区开起来了（`WorkspaceRegistry.acquire` 新建实例时调）：起推送计时，挂上服务器通知，后台下载小 PDF。
    func workspaceOpened(_ m: WorkspaceManager) {
        guard let folder = m.folder, m.isServerWorkspace else { return }
        let k = WorkspaceRegistry.key(folder)
        guard sessions[k] == nil else { return }
        let s = Session()
        s.manager = m
        s.link = m.store.flatMap(ServerSyncIO.serverLink)
        s.seenChanges = m.store?.withMirrorDB { $0.totalChanges } ?? 0
        // 打开前不再先同步（`readyToOpen`）：标脏，停手 2 秒后就推一次，把上次没推出去的改动送上去（不用等每分钟的兜底）
        s.dirtyAt = Date()
        s.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak m, weak s] _ in
            Task { @MainActor in if let self, let m, let s { await self.tick(m, s) } }
        }
        // 笔记正文存盘（自动保存）：文件改动不经过库，单独记一笔
        s.noteSaved = NotificationCenter.default.addObserver(forName: .markdownNoteSavedInApp, object: m, queue: .main) { [weak s] _ in
            s?.dirtyAt = Date()
        }
        sessions[k] = s
        s.prefetch = Task { [weak self, weak m] in if let m { await self?.prefetchSmallPDFs(m) } }
        s.watch = Task { [weak self, weak m, weak s] in
            if let self, let m, let s { await self.watchLoop(m, s) }
        }
        s.catchUp = Task { [weak self, weak m, weak s] in
            if let self, let m, let s { await self.catchUpWhileOpen(m, s) }
        }
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.pushAll() }
            }
        }
    }

    private func stopSession(_ folder: URL) {
        guard let s = sessions.removeValue(forKey: WorkspaceRegistry.key(folder)) else { return }
        s.timer?.invalidate()
        s.prefetch?.cancel()
        s.watch?.cancel()
        s.catchUp?.cancel()
        s.vectors?.cancel()
        if let o = s.noteSaved { NotificationCenter.default.removeObserver(o) }
    }

    /// 每秒一次：本机有改动且停手满 2 秒 → 推；距上次推送满一分钟 → 兜底推一次。
    private func tick(_ m: WorkspaceManager, _ s: Session) async {
        guard let store = m.store, !s.pushing, !s.pulling else { return }
        let now = Date()
        if now.timeIntervalSince(s.vectorCheckedAt) >= Self.vectorCheckInterval, s.vectors == nil, now >= s.vectorsRetryAt {
            s.vectorCheckedAt = now
            s.vectors = Task { [weak self, weak m, weak s] in
                if let self, let m, let s { await self.uploadVectors(m, s) }
                s?.vectors = nil
            }
        }
        let changes = store.withMirrorDB { $0.totalChanges }
        if changes != s.seenChanges { s.seenChanges = changes; s.dirtyAt = now; s.dbPending = true }
        let quiet = s.dirtyAt.map { now.timeIntervalSince($0) >= Self.quietBeforePush } ?? false
        let sinceLast = now.timeIntervalSince(s.lastPush)
        if (quiet && sinceLast >= Self.minPushInterval) || sinceLast >= Self.heartbeat {
            // 每分钟的兜底主要为了笔记文件（外部编辑器改的不经过库）：库没改过就不比对（2026-12-05，原来每分钟整库比一遍）
            await push(m, onlyIfPending: true)
        }
    }

    // MARK: 块向量 → 服务器（`SEMANTIC-SYNC-PLAN.md §3`）

    /// 多久看一次索引的向量变没变（只查一条 COUNT，便宜）；变了才对账上传。
    private static let vectorCheckInterval: TimeInterval = 60
    /// 服务器太旧时隔多久再试（2026-11-16：App 先开、服务器后升级，原先整个会话都不再试，得重开工作区）。
    private static let vectorRetryUnsupported: TimeInterval = 600

    /// 索引里本机模型的向量和上次传成功时不一样 → 问服务器缺哪些、只传缺的。安卓搜索时用（它只算查询向量）。
    private func uploadVectors(_ m: WorkspaceManager, _ s: Session) async {
        guard let folder = m.folder, let index = SearchService.index(for: m),
              let sig = await index.vectorSignature(), sig != s.vectorSig,
              let ep = endpoint(for: folder), let export = await index.vectorExport() else { return }
        do {
            let r = try await ServerVectorSync.upload(ep.client, workspace: ep.wid, export: .init(
                model: export.model, dim: export.dim, entries: export.entries, complete: export.complete))
            s.vectorSig = sig
            if r.uploaded > 0 || r.pruned {
                DiagLog.ws("[SYNC-VEC] \(folder.lastPathComponent): 本机 \(r.local) 条，上传 \(r.uploaded)，服务器 \(r.serverTotal)\(r.pruned ? "，已清理孤儿" : "")")
            }
        } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
            s.vectorsRetryAt = Date().addingTimeInterval(Self.vectorRetryUnsupported)
            DiagLog.ws("[SYNC-VEC] \(folder.lastPathComponent): 服务器没有向量接口（程序太旧），\(Int(Self.vectorRetryUnsupported / 60)) 分钟后再试")
        } catch is CancellationError {
        } catch {
            DiagLog.ws("[SYNC-VEC] \(folder.lastPathComponent): 上传失败 \(error.localizedDescription)")
        }
    }

    // MARK: 服务器通知 → 拉

    /// 挂着等服务器通知（`GET wait`，长轮询，最多 25 秒一轮）；有动静就拉。出错退避重试；服务器程序太旧没有这个接口就不挂了。
    private func watchLoop(_ m: WorkspaceManager, _ s: Session) async {
        var failures = 0
        while !Task.isCancelled {
            guard let folder = m.folder, let store = m.store, sessions[WorkspaceRegistry.key(folder)] === s else { return }
            guard let ep = endpoint(for: folder) else { await Self.pause(10); continue }
            let db = store.withMirrorDB { $0 }
            let rows = SyncClient.pulledRev(db), notes = s.noteHead
            do {
                let ch = try await ep.client.waitForChange(ep.wid, rows: rows, notes: notes)
                failures = 0
                guard ch.changed, !Task.isCancelled else { continue }
                try await pullWhileOpen(m, s, ep, noteHead: ch.notes)
                // 修订号没往前走（服务器数据被还原过之类）：别空转
                if SyncClient.pulledRev(db) == rows, s.noteHead == notes { await Self.pause(10) }
            } catch is CancellationError {
                return
            } catch let e as ServerClient.Failure where e.isUnsupportedRoute {
                DiagLog.ws("[SYNC-LIVE] 服务器程序太旧，没有 wait 接口：开着时不收通知（升级服务器后重新打开工作区）")
                return
            } catch {
                failures += 1
                if sessions[WorkspaceRegistry.key(folder)] === s { status[WorkspaceRegistry.key(folder)] = Self.classify(error) }
                await Self.pause(min(60, Double(5 * failures)))
            }
        }
    }

    private nonisolated static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// 开着时补拉一次旧版跳过的新表（网页，`SyncClient.catchUp`；同安卓 `ServerSync.catchUpWhileOpen`）。
    /// 🔴 补拉要从修订号 0 把整个工作区拉一遍：打开前那一轮最多等 2.5～3 秒，大工作区每次都超时被取消；关掉后那一轮又常被
    /// 再次打开取消——于是永远补不上（2026-11-20：mac-mini 上 301 工作区 3.2 万个修订号，升级后网页一直是空的）。
    /// 拉取在后台、不占推送 / 拉取的互斥；攒齐后等推送空下来，在主线程用窗口那条连接清基线 + 应用 + 记上（中间没有 await，
    /// 推送插不进来），再让界面跟上、补网页文件。失败不要紧，下次打开再来。
    private func catchUpWhileOpen(_ m: WorkspaceManager, _ s: Session) async {
        guard let folder = m.folder, let store = m.store else { return }
        let k = WorkspaceRegistry.key(folder)
        let db = store.withMirrorDB { $0 }
        let want = Set(SyncClient.pendingCatchUp(db))
        guard !want.isEmpty, let ep = endpoint(for: folder) else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        do {
            let rows = try await ServerSyncIO.fetchCatchUp(client: ep.client, wid: ep.wid, want: want)
            while s.pushing || s.pulling {
                await Self.pause(0.3)
                try Task.checkCancellation()
            }
            try Task.checkCancellation()
            guard m.store != nil, sessions[k] === s else { return }
            s.pulling = true
            let before = db.totalChanges
            let rep: SyncClient.PullReport
            do {
                defer { s.pulling = false }
                rep = try ServerSyncIO.applyCatchUp(db, folder: folder, want: want, rows: rows)
                s.seenChanges += db.totalChanges - before      // 同步自己写的不算「本机改动」
            }
            let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
            DiagLog.ws("[SYNC-LIVE] \(folder.lastPathComponent): 补拉了 \(rows.count) 行（\(want.sorted().joined(separator: ","))），\(ms)ms")
            guard !rows.isEmpty else { return }
            m.applyRemoteRows(rows)
            record(k, rep.conflicts.map(Self.describe))
            if rows.contains(where: { $0.table == "web_doc" && !$0.deleted }) {
                try? await ServerSyncIO.downloadMissingWebFiles(db: db, folder: folder, client: ep.client, wid: ep.wid)
                if m.store != nil { m.refreshWebDocs() }
            }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            DiagLog.ws("[SYNC-LIVE] \(folder.lastPathComponent): 补拉新表没做完（下次打开再来）：\(error.localizedDescription)")
        }
    }

    /// 开着工作区时拉别的设备的改动：行写进库（用窗口那条连接，主线程）→ 界面与开着的文档跟上 →
    /// 补图片 → 笔记文件（编辑器里开着的那几篇绕开）→ 新书的小 PDF。
    /// 🔴 与推送互斥（`pushing` / `pulling`）：两边同时改基线会互相踩。
    private func pullWhileOpen(_ m: WorkspaceManager, _ s: Session, _ ep: (client: ServerClient, wid: String),
                               noteHead: UInt64) async throws {
        guard let folder = m.folder else { return }
        let k = WorkspaceRegistry.key(folder)
        while s.pushing { await Self.pause(0.3); if Task.isCancelled { return } }
        guard let store = m.store, sessions[k] === s else { return }
        s.pulling = true
        defer { s.pulling = false }
        let db = store.withMirrorDB { $0 }
        let t0 = CFAbsoluteTimeGetCurrent()

        // ① 行
        let since = SyncClient.pulledRev(db)
        let fetched = try await SyncClient.fetchPulled(since: since) { rev in
            try SyncWire.decodePullResponse(try await ep.client.pull(ep.wid, since: rev))
        }
        guard m.store != nil, sessions[k] === s else { return }
        var newImages = false, newBooks = false, newWeb = false
        if !fetched.rows.isEmpty || fetched.head != since {
            let before = db.totalChanges
            let rep = try SyncClient.applyPulled(db, folder: folder, rows: fetched.rows)
            try SyncClient.setPulledRev(db, fetched.head)
            s.seenChanges += db.totalChanges - before          // 同步自己写的不算「本机改动」
            m.applyRemoteRows(fetched.rows)
            record(k, rep.conflicts.map(Self.describe))
            newImages = fetched.rows.contains { $0.table == SyncRows.imageTable && !$0.deleted }
            newBooks = fetched.rows.contains { $0.table == "variant" && !$0.deleted }
            newWeb = fetched.rows.contains { $0.table == "web_doc" && !$0.deleted }
            if !fetched.rows.isEmpty {
                DiagLog.ws("[SYNC-LIVE] 拉到 \(fetched.rows.count) 行（冲突 \(rep.conflicts) 跳过 \(rep.skipped)）"
                      + " \(Set(fetched.rows.map(\.table)).sorted().joined(separator: ","))")
            }
        }
        // ② 新图片
        // 开着时补下载的图：界面先前问过、记下了「没有」，到了要清掉重取（原来一直显示缺图到下次打开，清理方案 P0-34）
        if newImages, let got = try? await ServerSyncIO.downloadMissingImages(db: db, folder: folder, client: ep.client, wid: ep.wid) {
            m.imageFilesArrived(got)
        }
        if newWeb {
            try? await ServerSyncIO.downloadMissingWebFiles(db: db, folder: folder, client: ep.client, wid: ep.wid)
            m.refreshWebDocs()
        }
        // ③ 笔记文件
        let notes = try await ServerSyncIO.syncNotes(db: db, folder: folder, client: ep.client, wid: ep.wid,
                                                     mode: .full, skip: m.openNoteSyncSkip())
        Self.logNotes(notes, folder: folder, round: "live")
        s.noteHead = noteHead
        // ④ 新书
        if newBooks { s.prefetch = Task { [weak self, weak m] in if let m { await self?.prefetchSmallPDFs(m) } } }
        guard sessions[k] === s else { return }
        status[k] = .synced(Date())
        let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        if ms > 500 { DiagLog.ws("[SYNC-LIVE] 一次拉取用了 \(ms)ms") }
    }

    func pushAll() {
        for s in sessions.values { if let m = s.manager { Task { await push(m, onlyIfPending: true) } } }
    }

    /// 只推不拉：找本地改动（后台读）→ 先传新文件 → 推送 → **主线程**逐行记基线（不开事务，见 `SyncClient.recordPushed`）。
    /// - onlyIfPending: 库自上次推送成功后没改过（`Session.dbPending` 为假）就跳过库比对、只推笔记文件。
    ///   定时推送 / 切到别的 App 时用；用户手点、关工作区这些显式的推送照旧整库比对。
    func push(_ m: WorkspaceManager, onlyIfPending: Bool = false) async {
        guard let folder = m.folder, let store = m.store else { return }
        let k = WorkspaceRegistry.key(folder)
        guard let s = sessions[k], !s.pushing, !s.pulling else { return }
        guard let ep = endpoint(for: folder) else { status[k] = .noAccount; return }
        s.pushing = true
        s.dirtyAt = nil
        s.lastPush = Date()
        defer { s.pushing = false }
        let db = store.withMirrorDB { $0 }
        let nowChanges = db.totalChanges
        if nowChanges != s.seenChanges { s.seenChanges = nowChanges; s.dbPending = true }   // 上一次 tick 之后才改的
        let compareDB = !onlyIfPending || s.dbPending
        do {
            let t0 = CFAbsoluteTimeGetCurrent()
            let changes = compareDB ? try await Task.detached(priority: .utility) {
                try SyncClient.localChanges(db, folder: folder)
            }.value : []
            let compareMs = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
            if compareMs > 300 { DiagLog.ws("[SYNC-LIVE] 找本机改动用了 \(compareMs)ms（\(changes.count) 处）") }
            if !changes.isEmpty {
                // 删得太多先问（§4.6）：这一批删除没被确认过就整批先不推（别的改动也一起等——同一次推送是一个事务，
                // 拆开推会让子行先于父行的删除到服务器，判成孤儿）
                if let x = SyncDeleteGuard.excess(in: changes, baseCounts: ServerSyncIO.baseCounts(db),
                                                  allowed: allowedDeletes[k] ?? []) {
                    if pendingDeletes[k] != x { DiagLog.ws("[SYNC] 这次推送要删 \(x.total) 行，超过阈值，等用户确认") }
                    pendingDeletes[k] = x
                    status[k] = .needsConfirm(x.total)
                    return
                }
                pendingDeletes[k] = nil
                allowedDeletes[k] = nil
                status[k] = .syncing
                try await ServerSyncIO.uploadFiles(for: changes, db: db, folder: folder, client: ep.client, wid: ep.wid)
                let req = SyncWire.PushRequest(schemaVersion: LibraryStore.schemaVersion, changes: changes)
                let resp = try SyncWire.decodePushResponse(try await ep.client.push(ep.wid, body: SyncWire.encode(req)))
                // 推的时候窗口关了（关闭后那一轮会再推一次）、或变回了本地工作区（基线表已经删了）：不记
                guard m.store != nil, sessions[k] === s else { return }
                let before = db.totalChanges
                try SyncClient.recordPushed(db, pushed: changes, response: resp)
                s.seenChanges += db.totalChanges - before          // 记基线是同步自己写的，不算「本机改动」
                record(k, resp.conflicts.map(Self.describe))
            }
            // 库这边推完了（或比对下来没东西）。推送途中用户又改了的，下一次 tick 看到改动计数变了会再标上
            if compareDB { s.dbPending = false }
            // 笔记文件（`Notes/`）：只推。基线在 `UniReader/note-sync.json` 里（不碰库连接），后台线程做
            let notes = try await ServerSyncIO.syncNotes(db: nil, folder: folder, client: ep.client, wid: ep.wid, mode: .pushOnly)
            Self.logNotes(notes, folder: folder, round: "open")
            guard m.store != nil, sessions[k] === s else { return }
            if !changes.isEmpty || notes.touched || status[k] != .syncing { status[k] = .synced(Date()) }
        } catch {
            if sessions[k] === s { status[k] = Self.classify(error) }
        }
    }

    /// 笔记文件这一步做了什么：有动静或有失败才写日志（`[SYNC-NOTES]`），免得每分钟刷一行。
    nonisolated static func logNotes(_ r: ServerNoteSync.Report, folder: URL, round: String) {
        guard r.touched || !r.failed.isEmpty else { return }
        DiagLog.ws("[SYNC-NOTES] \(round) \(folder.lastPathComponent): \(r.summary)")
        for c in r.conflicts { DiagLog.ws("[SYNC-NOTES]   冲突副本 \(c)") }
        for f in r.failed.prefix(10) { DiagLog.ws("[SYNC-NOTES]   失败 \(f)") }
    }

    // MARK: - PDF

    /// 正在下载的书：工作区键 → 文档 id → 进度（0~1）。侧栏那一行与阅读区占位页都看它（2026-10-29 用户要求「下载进度显示在条目上」）。
    @Published private(set) var downloads: [String: [String: Double]] = [:]
    /// 同一本只下一趟：侧栏右键、占位页按钮、后台预取可能撞上同一本，后来的等先来的那一趟。键 = 工作区键 + 文档 id。
    private var downloadTasks: [String: (token: UUID, task: Task<Bool, Error>)] = [:]

    func downloadProgress(_ m: WorkspaceManager, documentId: String) -> Double? {
        m.folder.flatMap { downloads[WorkspaceRegistry.key($0)]?[documentId] }
    }

    /// 本机没文件的书：服务器上有、而且不大的，后台下载下来。本设备的偏好（`ServerOfflinePrefs`）：
    /// 「保持离线」的不管多大都下、排在前面；「移除本机文件」过的不下（用户明说过不要放在本机）。
    private func prefetchSmallPDFs(_ m: WorkspaceManager) async {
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
    private func fetchDocument(_ m: WorkspaceManager, documentId: String, folder: URL,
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
    private func setDownload(_ k: String, _ documentId: String, _ fraction: Double?) {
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
    private func fetchPDF(_ m: WorkspaceManager, variant v: LibVariant, folder: URL,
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

    /// 工作区 id → 下载进度。启动页那一行看它。
    @Published private(set) var workspaceDownloads: [String: WorkspaceDownload] = [:]
    /// 建本机缓存（资料库 + 图片）：同一个工作区只跑一趟，启动页点开、右键下载、「从服务器打开」面板撞上了等同一趟。
    private var cacheTasks: [String: Task<URL, Error>] = [:]
    /// 「下载到本机」的第二步（不大的 PDF）。打开这个工作区之前先停掉它（`prepareToOpen`）。
    private var pdfTasks: [String: (token: UUID, task: Task<Void, Error>)] = [:]

    /// 本机已有这个服务器工作区的缓存就直接用它；没有就下载快照建一份。返回缓存文件夹（调用方再 `route` 过去）。
    /// [progress] 只有发起这一趟的调用方收得到（撞上别人那一趟的只等结果）；进度同时记进 `workspaceDownloads`。
    func openFromServer(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo,
                        progress: ((String) -> Void)? = nil) async throws -> URL {
        try await ensureCache(a, ws, keepProgress: false, progress: progress)
    }

    private func ensureCache(_ a: ServerAccount, _ ws: ServerClient.WorkspaceInfo, keepProgress: Bool,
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

    private func setWorkspaceDownload(_ wid: String, _ step: String, _ fraction: Double?) {
        let new = WorkspaceDownload(step: step, fraction: fraction)
        // 整百分点或这一步变了才发（每次发启动页都要找那一行）
        if let old = workspaceDownloads[wid], old.step == step,
           old.fraction.map({ Int($0 * 100) }) == fraction.map({ Int($0 * 100) }) { return }
        workspaceDownloads[wid] = new
    }

    private func updateWorkspaceFraction(_ wid: String, _ fraction: Double?) {
        guard let cur = workspaceDownloads[wid] else { return }   // 下完之后迟到的进度别把这一行又点亮
        setWorkspaceDownload(wid, cur.step, fraction)
    }

    private func clearWorkspaceDownload(_ wid: String) {
        if workspaceDownloads[wid] != nil { workspaceDownloads[wid] = nil }
    }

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
        try store.withMirrorDB { try ServerSyncIO.detach($0, folder: folder) }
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
        try store.withMirrorDB { try SyncClient.writeBase($0, plan.base, pulledRev: ws.head) }
        m.objectWillChange.send()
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
        try store.withMirrorDB { try ServerSyncIO.detach($0, folder: folder) }
        status[k] = nil
        m.objectWillChange.send()
    }

    /// 这个文件夹是不是 App 自己建的缓存（`cachesRoot` 下面）。
    nonisolated static func isInCachesFolder(_ folder: URL) -> Bool {
        folder.standardizedFileURL.path.hasPrefix(ServerSyncIO.cachesRoot.standardizedFileURL.path + "/")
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
