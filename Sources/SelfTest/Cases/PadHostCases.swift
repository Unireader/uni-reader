#if DEBUG
import AppKit
import UniCore

/// 给 iOS 输入板当服务端（`ios/selftest.sh pad`，`docs/IOS-PLAN.md §7`）：真的 `LANServer` + 真的 `AppModel`，对面是 iOS 版自测
/// （`ios/Sources/SelfTest/SelfTest+Pad.swift`）。两边不互相发暗号，各自看自己这边的状态走到哪一步，走到了就做下一步。
/// 只听另一组端口（`LANServer.selfTestPort`）；平时跑自测没有这个端口，直接跳过。
@MainActor
enum PadHostCases {
    static func padHost(_ x: SelfTestContext) async throws {
        guard LANServer.selfTestPort != nil, let dir = ProcessInfo.processInfo.environment["UNIREADER_SELFTEST_PADDIR"] else {
            x.metric("跳过：只由 ios/selftest.sh pad 跑（要另一头的 iOS 自测来连）")
            return
        }
        let app = x.app, s = x.s, server = app.server, before = s.strokes, pinned = app.padSelectedSessionID
        func on(_ page: Int) -> [InkStroke] { s.strokes.filter { $0.page == page } }
        app.padSelectedSessionID = x.pdfTab.id
        s.jump(page: 2, frac: 0, kind: .list)
        _ = await x.wait(4) { s.currentPageIndex == 2 }
        await x.sleep(0.5)
        server.start()
        defer {
            server.stop()
            s.strokes = before
            app.padSelectedSessionID = pinned
        }
        guard await x.wait(5, { server.isRunning }) else { throw SelfTestFailure("平板服务没起来") }
        let url = server.pageURL(host: "127.0.0.1")
        try url.write(toFile: dir + "/host.txt", atomically: true, encoding: .utf8)
        guard await x.wait(120, { server.clientCount == 1 }) else { throw SelfTestFailure("iOS 那头没连上来") }
        x.check(true, "iOS 输入板连上来、配对码对得上")

        let n2 = on(2).count
        guard await x.wait(20, { on(2).count == n2 + 2 }) else { throw SelfTestFailure("第 3 页没收到两笔，有 \(on(2).count - n2) 笔") }
        x.check(on(2).suffix(2).allSatisfy { $0.points.count > 30 && $0.color == app.pens[app.padPenIndex].color }, "收到两笔，点都在、颜色是那支笔的")
        await x.sleep(0.5)
        s.jump(page: 20, frac: 0.25, kind: .list)   // → iOS 跟过来
        x.check(await x.wait(20) { s.currentPageIndex == 25 }, "iOS 上自己滑到第 26 页：Mac 跟过去，现在第 \(s.currentPageIndex + 1) 页")
        await x.sleep(0.5)

        let n25 = on(25).count
        app.inkBegin(in: s, page: 25, color: .defaultInk, width: 8, points: [InkPoint(0.2, 0.3, 0.5)])
        app.inkAppend((1...40).map { InkPoint(0.2 + Double($0) * 0.01, 0.3, 0.5) }, in: s)
        app.inkEnd(in: s)   // → iOS 上看得到，随后被它擦掉
        x.check(await x.wait(20) { on(25).count == n25 }, "Mac 写的一笔被 iOS 擦掉")
        x.check(await x.wait(20) { on(25).count == n25 + 1 }, "iOS 点撤销：那一笔回来了")

        x.check(await x.wait(20) { app.inRadial }, "iOS 上按住不动：选笔盘出来")
        x.check(await x.wait(20) { !app.inRadial }, "松手：盘收起")
        await x.sleep(0.3)
        x.check(on(25).count == n25 + 1, "长按那一笔不留下，现在 \(on(25).count) 笔")

        // 断线：停服务，iOS 照写；再开，补上来
        server.stop()
        x.check(await x.wait(5) { !server.isRunning }, "停掉平板服务")
        try Data().write(to: URL(fileURLWithPath: dir + "/offline"))
        _ = await x.wait(20) { FileManager.default.fileExists(atPath: dir + "/written") }
        await x.sleep(0.5)
        server.start()
        x.check(await x.wait(25) { on(25).count == n25 + 2 }, "重新开服务：iOS 自己连回来、断线时写的那笔补上了，现在 \(on(25).count) 笔")
        await x.sleep(1.5)
        x.check(on(25).count == n25 + 2, "补发没有重复")
        _ = await x.wait(20) { server.clientCount == 0 || FileManager.default.fileExists(atPath: dir + "/done") }
    }
}
#endif
