#if DEBUG
import UIKit
import UniCore
import UniStore
import UniSyncClient

/// 连服务器同步（要 `UNIREADER_SELFTEST_SERVER` / `UNIREADER_SELFTEST_PAIRING`，`ios/selftest.sh` 会起一台临时服务器；没给就跳过）。
/// 「另一台设备」= 同一个工作区的另一份副本，用没开着时那条同步路径（`ServerSyncIO.closedRound`）推拉。
extension SelfTest {
    func serverSync() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["UNIREADER_SELFTEST_SERVER"], let code = env["UNIREADER_SELFTEST_PAIRING"] else {
            log("· 连服务器：没有临时服务器，跳过")
            return
        }
        let fm = FileManager.default, coord = ServerSyncCoordinator.shared, accounts = ServerAccounts.shared
        ServerAccounts.selfTestTokens = [:]   // 令牌只记内存，不碰钥匙串
        let account = try await accounts.add(address: url, code: code, deviceName: "iOS 自测")
        defer { accounts.remove(account.id) }
        guard let client = accounts.client(account) else { throw Stop(description: "没有客户端") }

        // 另一台设备：建工作区、加书、写几样标注、传上服务器
        let name = "同步-" + UUID().uuidString.prefix(8)
        let base = fm.temporaryDirectory.appendingPathComponent("other-device", isDirectory: true)
        try? fm.removeItem(at: base)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let other = base.appendingPathComponent(name + ".unrd", isDirectory: true)
        try WorkspaceManager.createWorkspace(at: other)
        let m = try WorkspaceRegistry.shared.acquire(folder: other)
        let doc = try await importSample(into: m)
        func mark(_ y: Double) -> Highlight {
            let r = CGRect(x: 0.1, y: y, width: 0.5, height: 0.02)
            return Highlight(page: 2, anchor: r, quote: "另一台设备", rects: [r], color: Highlight.defaultColor)
        }
        func stroke(_ y: Double) -> InkStroke {
            InkStroke(page: 2, color: .defaultInk, width: 8, points: (0..<20).map { InkPoint(0.2 + Double($0) * 0.02, y, 0.5) })
        }
        try m.saveHighlight(documentId: doc, mark(0.2))
        _ = try m.saveInkBatch(documentId: doc, upserts: [stroke(0.4), stroke(0.5)], deletes: [])
        _ = try await coord.upload(m, to: account) { _, _ in }
        coord.stopSession(other)
        WorkspaceRegistry.shared.release(m)
        await coord.waitForIdle(other)
        // 这台设备：从服务器打开
        let list = try await client.workspaces()
        guard let info = list.first(where: { $0.name == name }) else { throw Stop(description: "服务器上没有这个工作区：\(list.map(\.name))") }
        let wid = info.id
        func otherSync() async throws { _ = try await ServerSyncIO.closedRound(folder: other, client: client, wid: wid) }
        func otherStore<T>(_ body: (LibraryStore) throws -> T) throws -> T {
            let s = try LibraryStore(workspaceFolder: other)
            defer { s.close() }
            return try body(s)
        }
        let folder = try await coord.openFromServer(account, info)
        defer { try? fm.removeItem(at: folder) }
        check(folder.path.hasPrefix(ServerSyncIO.cachesRoot.path) && folder != other, "从服务器下载工作区到本机缓存")
        await router.open(folder)
        guard let ws = router.current?.workspace else { throw Stop(description: "服务器工作区没打开") }
        check(ws.isServerWorkspace && ws.documents.count == 1, "打开服务器工作区，书在")
        router.current?.open(documentId: doc)
        // 刚下来的缓存里没有 PDF：后台自动补，补到了阅读界面自己换上
        guard await wait(15, { self.router.current?.reader?.reader?.didSetup == true }), let r = router.current?.reader?.reader else { throw Stop(description: "PDF 没下来或没自动打开") }
        let s = r.session
        check(true, "PDF 自动下载，下完自己打开")
        s.jump(page: 2, frac: 0, kind: .list)
        check(await wait { s.highlights.count == 1 && s.strokes.count == 2 }, "另一台设备的高亮和笔迹都在", "高亮 \(s.highlights.count)，笔迹 \(s.strokes.count)")
        check(await wait(10) { if case .synced? = coord.status(of: folder) { return true } else { return false } }, "状态显示已同步", "\(String(describing: coord.status(of: folder)))")
        _ = await wait { !r.follower.isSuppressing }

        // 拉：开着书时另一台设备又加了一条
        let at = r.topDocY
        try otherStore { s in if let n = mark(0.3).toNote(documentId: doc) { try s.upsertNote(n) } }
        try await otherSync()
        check(await wait(12) { s.highlights.count == 2 }, "开着时收到另一台设备新加的高亮", "\(s.highlights.count) 条")
        check(abs(r.topDocY - at) < 1, "收到改动时页面不动", "\(at) → \(r.topDocY)")

        // 推：这台设备写一笔、加一条批注
        s.inkEdit("Draw", kind: .draw) { s.strokes.append(stroke(0.6)) }
        s.inkEdit("Note", kind: .note) { s.textNotes.append(TextNote(page: 2, anchor: CGRect(x: 0.5, y: 0.7, width: 0, height: 0), quote: "", text: "来自 iOS", rects: [])) }
        func arrived(_ ink: Int, _ notes: Int) async -> Bool {
            let end = Date().addingTimeInterval(15)
            while Date() < end {
                try? await otherSync()
                if (try? otherStore { s in
                    try s.inkRows(documentId: doc, kind: InkStroke.noteKind).count == ink && s.notes(documentId: doc, kind: TextNote.noteKind).count == notes
                }) == true { return true }
                await pause(0.7)
            }
            return false
        }
        check(await arrived(3, 1), "这台设备写的笔迹和批注传到了另一台")

        // 断网：照常写，连上后补传
        accounts.updateURL(account.id, to: "http://127.0.0.1:1")
        s.inkEdit("Draw", kind: .draw) { s.strokes.append(stroke(0.8)) }
        check(await wait(12) { if case .offline? = coord.status(of: folder) { return true } else { return false } }, "连不上服务器时标成离线", "\(String(describing: coord.status(of: folder)))")
        check(((try? ws.store?.inkRows(documentId: doc, kind: InkStroke.noteKind)) ?? []).count == 4, "离线时照常落在本机库里")
        router.showLauncher()
        await coord.waitForIdle(folder)
        accounts.updateURL(account.id, to: url)
        await router.open(folder)
        check(await arrived(4, 1), "连上后重新打开，离线时写的补传上去")
        shot("8-服务器工作区")
        router.showLauncher()
        await coord.waitForIdle(folder)
    }
}
#endif
