import Combine
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import UniCore
import UniStore
import UniSync
import UniSyncClient

// 工作区开着时：几秒内推出去（时机在 `PushSchedule`）、服务器一有动静就拉、补拉旧版跳过的新表、块向量上传。
// （清理方案 63.8 从 `ServerSyncCoordinator.swift` 按职责拆出；状态都在主文件里。）

extension ServerSyncCoordinator {
    // MARK: - 开着时（S4：几秒内推出去、服务器一有动静就拉）

    final class Session {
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
        /// 什么时候推（停手 2 秒 / 至少隔 5 秒 / 每分钟兜底、库没改过就不比对），规矩在 `PushSchedule`。
        /// 库比对要整表读出全部同步表再逐行算 SHA-256，且整条语句占着库锁（主线程的读写都得等），所以能不比就不比。
        var schedule: PushSchedule
        init(schedule: PushSchedule) { self.schedule = schedule }
        var noteSaved: AnyCancellable?
        /// 块向量上传（`ServerVectorSync`）：上次检查的时刻、上次传成功时索引的向量指纹、正在传的任务。
        var vectorCheckedAt = Date.distantPast
        var vectorSig: String?
        var vectors: Task<Void, Never>?
        /// 服务器程序太旧、没有向量接口：到这个时刻之前不再试（服务器可能中途升级，不能整个会话都不试）。
        var vectorsRetryAt = Date.distantPast
    }


    /// 服务器工作区开起来了（`WorkspaceRegistry.acquire` 新建实例时调）：起推送计时，挂上服务器通知，后台下载小 PDF。
    func workspaceOpened(_ m: WorkspaceManager) {
        guard let folder = m.folder, m.isServerWorkspace else { return }
        let k = WorkspaceRegistry.key(folder)
        guard sessions[k] == nil else { return }
        // 打开前不再先同步（`readyToOpen`）：开起来第一次 tick 就推一次，把上次没推出去的送上去（`PushSchedule.init`）
        let s = Session(schedule: PushSchedule(changes: m.store?.connection.totalChanges ?? 0, now: Date()))
        s.manager = m
        s.link = m.store.flatMap(ServerSyncIO.serverLink)
        s.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak m, weak s] _ in
            Task { @MainActor in if let self, let m, let s { await self.tick(m, s) } }
        }
        // 笔记正文存盘（自动保存）：文件改动不经过库，单独记一笔
        s.noteSaved = m.events.sink { [weak s] e in
            if case .noteSavedInApp = e { s?.schedule.noteSaved(at: Date()) }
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
#if os(macOS)
            let resign = NSApplication.didResignActiveNotification
#else
            let resign = UIApplication.willResignActiveNotification
#endif
            NotificationCenter.default.addObserver(forName: resign, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.pushAll() }
            }
        }
    }

    func stopSession(_ folder: URL) {
        guard let s = sessions.removeValue(forKey: WorkspaceRegistry.key(folder)) else { return }
        s.timer?.invalidate()
        s.prefetch?.cancel()
        s.watch?.cancel()
        s.catchUp?.cancel()
        s.vectors?.cancel()
        s.noteSaved = nil
    }

    /// 每秒一次：本机有改动且停手满 2 秒 → 推；距上次推送满一分钟 → 兜底推一次。
    func tick(_ m: WorkspaceManager, _ s: Session) async {
        guard let store = m.store, !s.pushing, !s.pulling else { return }
        let now = Date()
        if now.timeIntervalSince(s.vectorCheckedAt) >= Self.currentVectorCheckInterval, s.vectors == nil, now >= s.vectorsRetryAt {
            s.vectorCheckedAt = now
            s.vectors = Task { [weak self, weak m, weak s] in
                if let self, let m, let s { await self.uploadVectors(m, s) }
                s?.vectors = nil
            }
        }
        if s.schedule.tick(changes: store.connection.totalChanges, now: now) {
            // 每分钟的兜底主要为了笔记文件（外部编辑器改的不经过库）：库没改过就不比对（2026-12-05，原来每分钟整库比一遍）
            await push(m, onlyIfPending: true)
        }
    }

    // MARK: 块向量 → 服务器（`SEMANTIC-SYNC-PLAN.md §3`）

    /// 多久看一次索引的向量变没变（只查一条 COUNT，便宜）；变了才对账上传。
    static let vectorCheckInterval: TimeInterval = 60
#if DEBUG
    /// 自测用：不为 nil 时按这个间隔查（等不起一分钟）。
    static var selfTestVectorCheckInterval: TimeInterval?
    static var currentVectorCheckInterval: TimeInterval { selfTestVectorCheckInterval ?? vectorCheckInterval }
#else
    static var currentVectorCheckInterval: TimeInterval { vectorCheckInterval }
#endif
    /// 服务器太旧时隔多久再试（2026-11-16：App 先开、服务器后升级，原先整个会话都不再试，得重开工作区）。
    static let vectorRetryUnsupported: TimeInterval = 600

    /// 索引里本机模型的向量和上次传成功时不一样 → 问服务器缺哪些、只传缺的。安卓搜索时用（它只算查询向量）。
    func uploadVectors(_ m: WorkspaceManager, _ s: Session) async {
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
    func watchLoop(_ m: WorkspaceManager, _ s: Session) async {
        var failures = 0
        while !Task.isCancelled {
            guard let folder = m.folder, let store = m.store, sessions[WorkspaceRegistry.key(folder)] === s else { return }
            guard let ep = endpoint(for: folder) else { await Self.pause(10); continue }
            let db = store.connection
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

    nonisolated static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// 开着时补拉一次旧版跳过的新表（网页，`SyncClient.catchUp`；同安卓 `ServerSync.catchUpWhileOpen`）。
    /// 🔴 补拉要从修订号 0 把整个工作区拉一遍：打开前那一轮最多等 2.5～3 秒，大工作区每次都超时被取消；关掉后那一轮又常被
    /// 再次打开取消——于是永远补不上（2026-11-20：mac-mini 上 301 工作区 3.2 万个修订号，升级后网页一直是空的）。
    /// 拉取在后台、不占推送 / 拉取的互斥；攒齐后等推送空下来，在主线程用窗口那条连接清基线 + 应用 + 记上（中间没有 await，
    /// 推送插不进来），再让界面跟上、补网页文件。失败不要紧，下次打开再来。
    func catchUpWhileOpen(_ m: WorkspaceManager, _ s: Session) async {
        guard let folder = m.folder, let store = m.store else { return }
        let k = WorkspaceRegistry.key(folder)
        let db = store.connection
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
                rep = try SyncClient.applyCatchUp(db, folder: folder, want: want, rows: rows)
                s.schedule.absorbOwnWrites(db.totalChanges - before)      // 同步自己写的不算「本机改动」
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
    func pullWhileOpen(_ m: WorkspaceManager, _ s: Session, _ ep: (client: ServerClient, wid: String),
                               noteHead: UInt64) async throws {
        guard let folder = m.folder else { return }
        let k = WorkspaceRegistry.key(folder)
        while s.pushing { await Self.pause(0.3); if Task.isCancelled { return } }
        guard let store = m.store, sessions[k] === s else { return }
        s.pulling = true
        defer { s.pulling = false }
        let db = store.connection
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
            s.schedule.absorbOwnWrites(db.totalChanges - before)          // 同步自己写的不算「本机改动」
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
    /// - onlyIfPending: 库自上次推送成功后没改过（`PushSchedule.dbPending` 为假）就跳过库比对、只推笔记文件。
    ///   定时推送 / 切到别的 App 时用；用户手点、关工作区这些显式的推送照旧整库比对。
    func push(_ m: WorkspaceManager, onlyIfPending: Bool = false) async {
        guard let folder = m.folder, let store = m.store else { return }
        let k = WorkspaceRegistry.key(folder)
        guard let s = sessions[k], !s.pushing, !s.pulling else { return }
        guard let ep = endpoint(for: folder) else { status[k] = .noAccount; return }
        s.pushing = true
        defer { s.pushing = false }
        let db = store.connection
        let compareDB = s.schedule.beginPush(changes: db.totalChanges, now: Date(), onlyIfPending: onlyIfPending)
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
                s.schedule.absorbOwnWrites(db.totalChanges - before)          // 记基线是同步自己写的，不算「本机改动」
                record(k, resp.conflicts.map(Self.describe))
            }
            // 库这边推完了（或比对下来没东西）。推送途中用户又改了的，下一次 tick 看到改动计数变了会再标上
            if compareDB { s.schedule.finishedDatabasePush() }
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
}
