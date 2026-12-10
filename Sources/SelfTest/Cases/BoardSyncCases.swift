#if DEBUG
import AppKit
import UniCore
import UniStore

/// 分页画板与平板的同步（`BOARD-NOTE-PLAN.md` §10.1-a、§12-a、§12-b、§12-c，原写「待用户实测」，后两条是 v0.3.4 / v0.3.6 回归过的；
/// 分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）。画板开在一个没选中的标签里（没有画板视图），经平板上行的同一个处理函数喂消息。
@MainActor
enum BoardSyncCases {
    static func boardSync(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let app = x.app
        let board = try x.ws.createBoard(title: "自测-同步分页画板",
                                         spec: .init(paged: (size: CGSize(width: 595, height: 842), template: .blank, count: 6)))
        guard let store = x.ws.store else { throw SelfTestFailure("库没开") }
        // 库里先存一份 Mac 视图的视口（缩放 1、停在第 3 页附近），模拟「以前在 Mac 上看过」
        try store.saveBoardViewport(id: board.id.uuidString, x: 0, y: 2 * 842 + 300, zoom: 1)
        guard let c = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了后台标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        c.tabs.tab.openBoard(board.id)
        let s = c.tabs.tab.session
        _ = await x.wait(3) { s.isPagedBoard }
        guard s.isPagedBoard else { throw SelfTestFailure("画板没以分页装上") }
        x.check(s.boardView == nil, "前提：后台标签里没有画板视图")

        // §12-c：没显示过的分页画板 → 按库里的视口折算出位置并广播（不是首页顶）
        var frames: [[String: Any]] = []
        let pinned0 = app.padSelectedSessionID
        app.server.recorder = { frames.append($0) }
        app.padSelectedSessionID = c.tabs.tab.id
        defer { app.server.recorder = nil; app.padSelectedSessionID = pinned0 }
        s.boardScrollAnchor = nil
        app.broadcastBoardScroll(s)
        let sent = frames.last { $0["type"] as? String == "boardScroll" }
        let sentPage = sent?["page"] as? Int ?? -1
        x.check(sent != nil && sentPage >= 2, "没显示过的分页画板：按库里视口广播了位置（第 \(sentPage + 1) 页，不是首页顶）")

        // §12-b：标签没激活时平板滚动 → 记在会话上，停手 0.6 秒写库
        app.applyBoardScroll(["id": board.id.uuidString, "page": 4, "frac": 0.25, "t": 0], to: s)
        x.check(s.boardScrollAnchor?.page == 4, "平板滚动：位置先记在会话上（第 \(s.boardScrollAnchor.map { $0.page + 1 } ?? 0) 页）")
        await x.sleep(0.8)
        let row = (try? store.board(id: board.id.uuidString)) ?? nil
        let want = s.boardLayout.viewportY(page: 4, frac: 0.25, zoom: 1, anchorLine: Double(app.boardAnchorLine))
        x.check(abs((row?.viewportY ?? 0) - want) < 1, "停手 0.6 秒写进库（\(Int(row?.viewportY ?? -1)) ≈ \(Int(want))）")

        // §10.1-a：平板回传视口 = 按 id 只写那三列，不广播
        frames.removeAll()
        app.applyBoardViewport(["id": board.id.uuidString, "x": 12.0, "y": 345.0, "zoom": 1.5], to: s)
        let row2 = (try? store.board(id: board.id.uuidString)) ?? nil
        x.check(row2?.viewportX == 12 && row2?.viewportY == 345 && row2?.viewportZoom == 1.5, "平板回传视口：库里三列写成平板那份")
        x.check(!frames.contains { $0["type"] as? String == "boardViewport" }, "回传视口不往平板广播")
        app.applyBoardViewport(["id": board.id.uuidString, "x": 1.0, "y": 2.0, "zoom": 0], to: s)
        x.check(((try? store.board(id: board.id.uuidString)) ?? nil)?.viewportZoom == 1.5, "缩放不合法（0）：不写")
    }

    /// §12-a：Mac 跟随平板滚动（开着画板视图的标签）：平滑收敛到平板的位置、跟随中不回发；本机滚一下就不再跟、改由本机领头广播。
    /// 本机滚动用合成的滚轮事件直接交给画板视图的 `scrollWheel`（同用户滚轮那条路）。
    static func boardFollow(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let app = x.app
        let board = try x.ws.createBoard(title: "自测-跟随分页画板",
                                         spec: .init(paged: (size: CGSize(width: 595, height: 842), template: .blank, count: 8)))
        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        c.tabs.tab.openBoard(board.id)
        let s = c.tabs.tab.session
        var view: ScratchPadNSView?
        _ = await x.wait(4) { view = s.boardView as? ScratchPadNSView; return view != nil && s.boardScrollAnchor != nil }
        guard let view else { throw SelfTestFailure("画板视图没出来") }
        var frames: [[String: Any]] = []
        let pinned0 = app.padSelectedSessionID
        app.padSelectedSessionID = c.tabs.tab.id
        app.server.recorder = { frames.append($0) }
        defer { app.server.recorder = nil; app.padSelectedSessionID = pinned0 }
        await x.sleep(0.3)
        frames.removeAll()

        // 平板一串滚动（带平板时间戳），停在第 5 页 0.3 处
        let t0 = ProcessInfo.processInfo.systemUptime * 1000
        for (k, f) in [0.6, 1.2, 2.0, 3.1, 4.3].enumerated() {
            app.applyBoardScroll(["id": board.id.uuidString, "page": Int(f), "frac": f - Double(Int(f)), "t": t0 + Double(k) * 50], to: s)
            await x.sleep(0.05)
        }
        let settled = await x.wait(4) { !view.selfTestFollowingPad }
        let a = s.boardScrollAnchor
        x.check(settled && a?.page == 4 && abs((a?.frac ?? 0) - 0.3) < 0.01,
                "跟随平板：收敛到第 5 页 0.3 处（\(a.map { "第 \($0.page + 1) 页 \(String(format: "%.3f", $0.frac))" } ?? "无")）")
        let echoed = frames.filter { $0["type"] as? String == "boardScroll" }.count
        x.check(echoed == 0, "跟随中不回发：发出 \(echoed) 条 boardScroll")
        await x.sleep(0.1)
        x.check(!view.selfTestFrameDriverRunning, "跟随收敛后帧驱动撤了")

        // 视口过渡和跟随平板同时在走：共用一个帧驱动，两样都走完就撤（清理方案第 78 项，原来各起一个）
        view.selfTestAnimateToPage(1)
        app.applyBoardScroll(["id": board.id.uuidString, "page": 3, "frac": 0.0, "t": t0 + 500], to: s)
        x.check(view.selfTestFrameDriverRunning, "过渡与跟随同时在走：帧驱动在跑")
        _ = await x.wait(3) { !view.selfTestFrameDriverRunning }
        x.check(!view.selfTestFrameDriverRunning && !view.selfTestFollowingPad, "两样都走完：帧驱动撤了")
        frames.removeAll()

        // 平板再滚（就近一小段，跟随走平滑动画），跟随途中本机滚一下：不再跟，改由本机领头、把自己的位置发给平板
        app.applyBoardScroll(["id": board.id.uuidString, "page": 5, "frac": 0.2, "t": t0 + 1000], to: s)
        await x.sleep(0.03)
        let wasFollowing = view.selfTestFollowingPad
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -40, wheel2: 0, wheel3: 0),
           let ev = NSEvent(cgEvent: cg) {
            view.scrollWheel(with: ev)
        }
        let afterScroll = s.boardScrollAnchor
        await x.sleep(0.6)
        x.check(wasFollowing && !view.selfTestFollowingPad, "跟随途中本机滚一下：停止跟随")
        let now = s.boardScrollAnchor
        x.check(now?.page == afterScroll?.page && abs((now?.frac ?? 0) - (afterScroll?.frac ?? 1)) < 1e-6
                && !(now?.page == 5 && abs((now?.frac ?? 0) - 0.2) < 1e-3),
                "停在本机滚到的地方，之后没再被拽向平板那份（\(now.map { "第 \($0.page + 1) 页 \(String(format: "%.3f", $0.frac))" } ?? "无")）")
        x.check(frames.contains { $0["type"] as? String == "boardScroll" }, "本机领头：把自己的位置发给了平板")
    }
}
#endif
