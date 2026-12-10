#if DEBUG
import AppKit
import UniCore
import UniStore

/// 服务器工作区里一本书的本机文件（`SERVER-MODE-PLAN.md` 清单 5～7，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）。
/// 对着 `selftest.sh` 起的临时服务器（只听本机 127.0.0.1，数据在这次的输出目录里）：另建一个本地工作区、传上去变成服务器工作区，然后——
/// - 6「移除本机文件…」：文件删了、记成只在服务器上、行尾变成下载图标；再「从服务器下载」能下回来、标记清掉；
/// - 5「保持离线」：勾上后要马上下的就是没下的那本、记进偏好；重开时（`prefetchSmallPDFs`）保持离线的照下；
/// - 7 正开着的书不许移除、文件还在；服务器连不上时移除报错、文件还在。
/// 令牌只记在内存里（`ServerAccounts.selfTestTokens`），不碰钥匙串。
@MainActor
enum ServerOfflineCases {
    static func serverOffline(_ x: SelfTestContext) async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["UNIREADER_SELFTEST_SERVER"], let code = env["UNIREADER_SELFTEST_PAIRING"] else {
            x.metric("跳过：没有临时服务器（selftest.sh 没起成，见输出目录里的 server-build.log / server.log）")
            return
        }
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let coord = ServerSyncCoordinator.shared
        ServerAccounts.selfTestTokens = [:]
        let account = try await ServerAccounts.shared.add(address: url, code: code, deviceName: "自测")
        defer { ServerAccounts.shared.remove(account.id); ServerAccounts.selfTestTokens = nil }

        // 另建一个本地工作区：放两本书（拷进工作区），传上服务器
        let tag = String(UUID().uuidString.prefix(4))
        let folder = x.out.appendingPathComponent("data/server-ws-\(tag).\(WorkspaceManager.packageExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let m = try WorkspaceRegistry.shared.acquire(folder: folder)
        let initial = Set(delegate.readerWindowControllers.map(ObjectIdentifier.init))
        defer {
            for c in delegate.readerWindowControllers where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            coord.stopSession(folder)
            WorkspaceRegistry.shared.release(m)
            x.c.tabs.focusWindow()
        }
        var ids: [String] = []
        for i in 0..<2 {
            let u = x.out.appendingPathComponent("data/服务器书\(tag)-\(i).pdf")
            try Fixtures.makeTextPDF(at: u, pages: 3)
            let d = try await m.importPDF(at: u).document
            try m.copyToWorkspace(documentId: d.id)
            try FileManager.default.removeItem(at: u)   // 只留工作区里那份（同从服务器下载来的书）；工作区外的文件「移除本机文件」按设计不碰
            ids.append(d.id)
        }
        _ = try await coord.upload(m, to: account) { _, _ in }
        x.check(m.isServerWorkspace, "本地工作区传上临时服务器：成了服务器工作区")
        func file(_ id: String) -> URL? { m.currentFilePath(documentId: id).map(URL.init(fileURLWithPath:)) }
        guard let f0 = file(ids[0]) else { throw SelfTestFailure("第一本书没有本机文件") }

        // 6：移除本机文件 → 只在服务器上、行尾下载图标；再下载回来
        try await coord.removeLocalFile(m, documentId: ids[0])
        x.check(!FileManager.default.fileExists(atPath: f0.path) && !m.hasLocalFileCached(ids[0]),
                "「移除本机文件」：文件删了、行尾变成下载图标")
        x.check(ServerOfflinePrefs.onlineOnly(m.workspaceId).contains(ids[0]), "记成「只在服务器上」（重开不会自动下回来）")
        await coord.prefetchSmallPDFs(m)
        x.check(file(ids[0]) == nil, "重开时的后台补文件：移除过的不下回来")
        try await coord.downloadPDF(m, documentId: ids[0])
        x.check(file(ids[0]).map { FileManager.default.fileExists(atPath: $0.path) } == true && !ServerOfflinePrefs.onlineOnly(m.workspaceId).contains(ids[0]),
                "再「从服务器下载」：下回来了、「只在服务器上」的标记清掉")

        // 5：保持离线 → 没下的那本马上下；重开照下
        try await coord.removeLocalFile(m, documentId: ids[0])
        let now = coord.setKeepOffline(m, ids: Set(ids), on: true)
        x.check(now == [ids[0]], "勾上「保持离线」：要马上下的就是本机没有的那本（\(now.count) 本）")
        x.check(coord.isKeptOffline(m, documentId: ids[0]) && coord.isKeptOffline(m, documentId: ids[1]), "两本都记进「保持离线」")
        await coord.prefetchSmallPDFs(m)
        _ = await x.wait(5) { file(ids[0]) != nil }
        x.check(file(ids[0]) != nil, "重开时的后台补文件：保持离线的照下（续下）")
        _ = coord.setKeepOffline(m, ids: Set(ids), on: false)

        // 7：正开着的不许移除；服务器连不上时报错、文件还在
        let (c, _) = try delegate.show(.pdf(documentID: ids[1]), in: m, activate: false)
        _ = await x.wait(3) { ServerSyncCoordinator.isShowing(m, ids[1]) }
        var refused: Error?
        do { try await coord.removeLocalFile(m, documentId: ids[1]) } catch { refused = error }
        x.check((refused as? ServerSyncError) == .documentOpen && file(ids[1]) != nil, "正开着的书：不许移除、文件还在")
        x.dismiss(c)
        _ = await x.wait(3) { !ServerSyncCoordinator.isShowing(m, ids[1]) }
        ServerAccounts.shared.updateURL(account.id, to: "http://127.0.0.1:1")   // 换成没人听的端口 = 服务器停了
        var offline: Error?
        do { try await coord.removeLocalFile(m, documentId: ids[1]) } catch { offline = error }
        x.check(offline != nil && file(ids[1]) != nil, "服务器连不上：移除报错（\(offline.map { "\($0)".prefix(50) } ?? "没报错")）、文件还在")
    }
}
#endif
