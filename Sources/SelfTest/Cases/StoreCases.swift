#if DEBUG
import AppKit
import UniCore
import UniStore

/// 落库用例：写库失败补写、离线副本推送 / 合并、打开时整理笔迹、备份与还原。
@MainActor
enum StoreCases {
    /// 写库失败时不能把那条当成已存（清理方案 P0-3）：用一个临时触发器让库拒收某一行，
    /// 核对 ① 被拒的那条不在「已落库」快照里（原来照样记进去，之后再也比不出差异、永远不补写）；
    /// ② 去掉触发器后下一次改动把它补写进库。文字批注（逐条写）与笔迹（一批一个事务）两条路各走一遍。
    static func persistRetry(_ x: SelfTestContext) async throws {
        guard let store = x.ws.store else { throw SelfTestFailure("工作区没开着") }
        let s = x.s
        func refuse(_ id: UUID) throws {
            try store.withMirrorDB { try $0.run("""
            CREATE TEMP TRIGGER selftest_refuse BEFORE INSERT ON note WHEN NEW.id = '\(id.uuidString)'
            BEGIN SELECT RAISE(ABORT, 'selftest: write refused'); END
            """) }
        }
        func allow() { try? store.withMirrorDB { try $0.run("DROP TRIGGER IF EXISTS temp.selftest_refuse") } }
        defer { allow() }
        func inDB(_ id: UUID) -> Bool {
            ((try? store.withMirrorDB { db in
                try db.query("SELECT COUNT(*) FROM note WHERE id=?", [.text(id.uuidString)]) { $0.int64(0) }
            })?.first ?? 0) > 0
        }

        // 文字批注：逐条写
        let refused = TextNote(page: 0, anchor: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), quote: "", text: "被拒的批注", rects: [])
        try refuse(refused.id)
        _ = Probe.take()
        s.textNotes.append(refused)
        await x.sleep(0.4)
        x.check(!inDB(refused.id) && s.persistedTextNotes[refused.id] == nil,
              "批注被库拒收：不算已存（库里 \(inDB(refused.id) ? "有" : "没有")，已存快照里 \(s.persistedTextNotes[refused.id] == nil ? "没有" : "有")）")
        let logged = Probe.take()[.persistFailed]
        x.check(logged == 1, "没写成的那条记进了日志（\(logged) 条，应为 1）")
        allow()
        let next = TextNote(page: 0, anchor: CGRect(x: 0.1, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "下一条", rects: [])
        s.textNotes.append(next)
        let retried = await x.wait(3) { inDB(refused.id) && inDB(next.id) }
        x.check(retried, "下一次改动时补写：被拒那条 \(inDB(refused.id) ? "已进库" : "仍没进库")，新的一条 \(inDB(next.id) ? "已进库" : "没进库")")
        s.textNotes.removeAll { $0.id == refused.id || $0.id == next.id }
        _ = await x.wait(3) { !inDB(refused.id) && !inDB(next.id) }

        // 笔迹：一批一个事务，其中一笔被拒
        _ = await x.goto(page: 10)
        let page = s.currentPageIndex
        func stroke(_ k: Int) -> InkStroke {
            InkStroke(page: page, color: .defaultInk, width: 2, type: .ballpoint,
                      points: (0..<20).map { InkPoint(0.1 + Double($0) * 0.01, 0.1 + Double(k) * 0.05, 0.5) },
                      layerId: s.activeLayerID ?? InkLayer.defaultID)
        }
        let batch = (0..<3).map(stroke)
        try refuse(batch[1].id)
        s.strokes.append(contentsOf: batch)
        await x.sleep(0.4)
        let landed = batch.filter { inDB($0.id) }.count
        x.check(landed == 2 && s.persistedStrokes[batch[1].id] == nil,
              "一批三笔其中一笔被拒：另外两笔进库（\(landed) 笔），被拒的不算已存（快照里 \(s.persistedStrokes[batch[1].id] == nil ? "没有" : "有")）")
        allow()
        let extra = stroke(3)
        s.strokes.append(extra)
        let inkRetried = await x.wait(3) { inDB(batch[1].id) && inDB(extra.id) }
        x.check(inkRetried, "下一笔落库时补写被拒的那笔（\(inDB(batch[1].id) ? "已进库" : "仍没进库")）")
        let mine = Set(batch.map(\.id) + [extra.id])
        s.strokes.removeAll { mine.contains($0.id) }
        _ = await x.wait(3) { mine.allSatisfy { !inDB($0) } }
    }

    /// 离线副本的自动推送（清理方案 P0-2）：同一个工作区开着三个标签（每个标签窗口一个侧栏），App 切到后台时
    /// 源这边新加的书签推到副本，而且**只推一次**（原来每个侧栏各推一份，三个后台任务同时往同一份副本里写）。
    static func mirrorPush(_ x: SelfTestContext) async throws {
        guard let folder = x.ws.folder, let delegate = AppDelegate.shared else { throw SelfTestFailure("工作区没开着") }
        let mirror = x.out.appendingPathComponent("data/selftest-mirror.unrd")
        try? FileManager.default.removeItem(at: mirror)
        _ = try await x.ws.makeMirror(to: mirror, documentsWithPDF: [])   // 建成就挂到这个工作区上
        var extra: [ReaderWindowController] = []
        defer {
            for c in extra { x.dismiss(c) }
            WorkspaceRegistry.shared.setMirror(nil, forSource: folder, id: x.ws.workspaceId)
            try? FileManager.default.removeItem(at: mirror)
        }
        // 每个新标签都切过去露一次面（侧栏的视图第一次露面才装上；用户切过的标签都是这样），再回到原来那个
        for _ in 0..<2 {
            guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { continue }
            extra.append(c)
            c.tabs.focusWindow()
            await x.sleep(0.4)
        }
        x.c.tabs.focusWindow()
        await x.sleep(0.5)
        let mark = Bookmark(page: 3, frac: 0.2, title: "自测离线副本")
        try x.ws.saveBookmark(documentId: x.docId, mark)
        defer { try? x.ws.deleteBookmark(id: mark.id) }
        func inMirror() -> Bool {
            guard let db = try? SQLiteDB(readOnlyPath: mirror.appendingPathComponent("UniReader/library.sqlite").path) else { return false }
            defer { db.close() }
            return ((try? db.query("SELECT COUNT(*) FROM note WHERE id=?", [.text(mark.id.uuidString)]) { $0.int64(0) })?.first ?? 0) > 0
        }
        await x.ws.mirrorMonitor.idle()   // 建副本时喊的那一趟先跑完，别算进来
        _ = Probe.take()
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
        let pushed = await x.wait(10) { inMirror() }
        await x.ws.mirrorMonitor.idle()
        await x.sleep(0.5)   // 万一还有别处在推，也等它跑完再数
        let pushes = Probe.take()[.mirrorAutoPush]
        x.check(pushed, "源这边新加的书签推到了副本")
        x.check(pushes == 1, "开着 \(1 + extra.count) 个标签，切到后台推了 \(pushes) 次（应为 1）")
    }

    /// 离线副本合并回源之后，开着的文档要按库重读（清理方案 P0-44）：副本上删了批注 N、加了批注 M，合并回来后
    /// 眼前这篇里 N 没了、M 出来了；接着改别的批注，N 也不会被对账写回库（原来内存里还留着 N，一改就复活）。
    static func mirrorMerge(_ x: SelfTestContext) async throws {
        guard let folder = x.ws.folder else { throw SelfTestFailure("工作区没开着") }
        let s = x.s
        let n = TextNote(page: 0, anchor: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "副本上会被删掉的", rects: [])
        s.textNotes.append(n)
        func inDB(_ id: UUID) -> Bool { x.ws.textNotes(documentId: x.docId).contains { $0.id == id } }
        guard await x.wait(3, { inDB(n.id) }) else { throw SelfTestFailure("批注没落库") }

        let mirror = x.out.appendingPathComponent("data/selftest-merge-mirror.unrd")
        try? FileManager.default.removeItem(at: mirror)
        _ = try await x.ws.makeMirror(to: mirror, documentsWithPDF: [])
        await x.ws.mirrorMonitor.idle()
        defer {
            WorkspaceRegistry.shared.setMirror(nil, forSource: folder, id: x.ws.workspaceId)
            try? FileManager.default.removeItem(at: mirror)
        }
        // 副本上：删 N、加 M
        let m = TextNote(page: 0, anchor: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.02), quote: "", text: "副本上新加的", rects: [])
        do {
            let ms = try LibraryStore(workspaceFolder: mirror)
            defer { ms.close() }
            try ms.deleteNote(id: n.id.uuidString)
            if let row = m.toNote(documentId: x.docId) { try ms.upsertNote(row) }
        }
        let dry = try await x.ws.mirrorDryRun(with: mirror)
        _ = try await x.ws.mirrorApply(with: mirror, plan: dry.plan)
        defer { s.textNotes.removeAll { $0.id == m.id || $0.id == n.id } }

        let shown = Set(s.textNotes.map(\.id))
        x.check(!shown.contains(n.id) && shown.contains(m.id),
              "合并回来后眼前这篇：副本上删的那条\(shown.contains(n.id) ? "还显示着" : "没了")，新加的那条\(shown.contains(m.id) ? "出来了" : "没出来")")
        // 接着改眼前的每一条批注：对账不能把 N 写回库
        s.textNotes = s.textNotes.map { var t = $0; t.text += "（改）"; return t }
        await x.sleep(0.5)
        x.check(!inDB(n.id), "改了别的批注之后，副本上删掉的那条没有被写回库（库里\(inDB(n.id) ? "又有了" : "没有")）")
    }

    /// 打开工作区时的笔迹整理（`InkCompaction`，清理方案 P0-1）：塞一万行旧版格式（没有二进制、payload 带 JSON 点）的笔迹，
    /// 像打开工作区那样起整理；整理期间主线程不停写库并计时；做完核对全部转好。
    /// 塞的行挂在文档最后一页、做完删掉（冒烟之后跑，免得翻页时把一万笔读出来）。
    static func inkCompaction(_ x: SelfTestContext) async throws {
        guard let store = x.ws.store else { throw SelfTestFailure("工作区没开着") }
        let n = 10_000, page = x.pageCount - 1
        let payload = Data(#"{"points":[[0.25,0.5,1],[0.75,0.125,0.5]],"w":1}"#.utf8)
        let stamp = "2026-01-01T00:00:00.000Z"
        try store.withMirrorDB { db in
            try db.transaction {
                for i in 0..<n {
                    try db.run("""
                    INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
                    VALUES(?,?,2,?,0,0,0,0,?,?,?)
                    """, [.text(String(format: "selftest-legacy-%05d", i)), .text(x.docId), .int(Int64(page)),
                          .blob(payload), .text(stamp), .text(stamp)])
                }
            }
        }
        defer {
            try? store.withMirrorDB { try $0.run("DELETE FROM note WHERE id LIKE 'selftest-legacy-%'") }
            try? store.withMirrorDB { try $0.run("DELETE FROM meta WHERE key='selftest_compaction_tick'") }
        }
        func left() -> Int {
            ((try? store.withMirrorDB { db in
                try db.query("SELECT COUNT(*) FROM note WHERE id LIKE 'selftest-legacy-%' AND points IS NULL") { Int($0.int64(0)) }
            })?.first) ?? -1
        }

        x.ws.startInkPointsCompaction()
        guard let task = x.ws.inkCompaction else { throw SelfTestFailure("整理没起来") }
        final class Flag { var done = false }
        let finished = Flag()
        Task { @MainActor in await task.value; finished.done = true }
        var writes = 0, worst = 0.0
        while !finished.done && writes < 5000 {
            let t0 = CFAbsoluteTimeGetCurrent()
            try store.setMeta("selftest_compaction_tick", "\(writes)")
            worst = max(worst, CFAbsoluteTimeGetCurrent() - t0)
            writes += 1
            await x.sleep(0.002)
        }
        await task.value

        x.check(left() == 0, "\(n) 行旧格式笔迹全部转好（还剩 \(left()) 行）")
        x.check(writes > 0 && worst < 0.1,
              "整理期间主线程写库 \(writes) 次，最慢一次 \(Int(worst * 1000))ms（应 < 100ms；后台每批一个短事务，主线程只在两批之间等一下）")
    }

    /// 还原的完整流程（`BackupService.restore`，清理方案 P0-6）：留还原点 → 备份拷到库旁边并核对 → 关连接 → 原子替换。
    /// 备份面板还原后会退出 App；这里不退出，直接核对磁盘上的库。做完工作区就关了，所以排在最后。
    static func backupRestore(_ x: SelfTestContext) async throws {
        guard let folder = x.ws.folder, let store = x.ws.store else { throw SelfTestFailure("工作区没开着") }
        let key = "selftest_restore_mark"
        try store.setMeta(key, "备份时")
        guard case .done(let backupURL) = BackupService.shared.run(folder: folder, store: store, force: true) else {
            throw SelfTestFailure("备份没做成")
        }
        try store.setMeta(key, "备份之后改的")
        guard let item = BackupService.items(in: folder).first(where: { $0.url == backupURL }) else {
            throw SelfTestFailure("备份列表里找不到刚做的那份")
        }
        let point = try BackupService.shared.restore(item, into: x.ws)

        x.check(x.ws.store == nil, "还原后这个工作区已关（备份面板接着会退出 App）")
        let reopened = try LibraryStore(workspaceFolder: folder)
        defer { reopened.close() }
        x.check(reopened.meta(key) == "备份时", "重新打开磁盘上的库：标记回到备份时（\(reopened.meta(key) ?? "没有")）")
        x.check(FileManager.default.fileExists(atPath: point.path) && BackupService.items(in: folder).contains { $0.isRestorePoint },
              "还原前的库留成了还原点（\(point.lastPathComponent)）")
        let restorePointStore = try SQLiteDB(readOnlyPath: point.path)
        let pointMark = try restorePointStore.query("SELECT value FROM meta WHERE key=?", [.text(key)]).first?["value"] as? String
        restorePointStore.close()
        x.check(pointMark == "备份之后改的", "还原点里是还原前那一刻的库（\(pointMark ?? "没有")）")
        let libDir = reopened.fileURL.deletingLastPathComponent()
        let left = try FileManager.default.contentsOfDirectory(atPath: libDir.path).filter { $0.contains(".restoring-") }
        x.check(left.isEmpty, "没留下换库用的临时文件（\(left.count) 个）")
    }
}
#endif
