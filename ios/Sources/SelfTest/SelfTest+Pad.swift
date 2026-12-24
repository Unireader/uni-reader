#if DEBUG
import UIKit
import UniCore

/// 输入板对着真的 Mac 端（`Sources/SelfTest/Cases/PadHostCases.swift` 当服务端，`ios/selftest.sh pad` 把两头一起跑起来）：
/// 连接、页图、写、跟随、擦、撤销、长按选笔盘、断线补发。
extension SelfTest {
    func pad() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let target = env["UNIREADER_SELFTEST_PADURL"].flatMap(PadPairing.parse), let dir = env["UNIREADER_SELFTEST_PADDIR"] else {
            throw Stop(description: "没给 Mac 端的地址")
        }
        // 配对码不对：说得出来，不一直重试
        let wrong = PadViewController(target: .init(host: target.host, port: target.port, token: "wrong"), name: "")
        var rejected = false
        wrong.onRejected = { rejected = true }
        wrong.loadViewIfNeeded()
        check(await wait { rejected }, "配对码不对：Mac 拒绝，界面收到通知")
        wrong.close()

        let vc = PadViewController(target: target, name: "Mac")
        var first = false
        vc.onFirstConnect = { first = true }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        root.present(nav, animated: false)
        guard await wait(10, { vc.reader?.didSetup == true && vc.link.state == .connected }), let r = vc.reader, let s = vc.session, let ink = vc.ink else {
            throw Stop(description: "没连上 Mac：\(vc.link.state)")
        }
        check(first, "连上了")
        check(await wait { s.currentPageIndex == 2 && !r.follower.isActive }, "一来就在 Mac 看的那一页", "第 \(s.currentPageIndex) 页")
        func sharp(_ p: Int) -> Bool { (r.images[p]?.width ?? 0) >= min(r.basePixelW, 2300) && r.basePixelW > 0 }   // 要 2880 时 Mac 最多给到原尺寸的 4 倍
        check(await wait(8) { sharp(2) }, "页图从 Mac 取来了", "\(r.images[2]?.width ?? 0) / \(r.basePixelW)")
        check(await wait { vc.link.rtt > 0 }, "心跳有来回")
        check(await wait { !(vc.toolbarItems ?? []).isEmpty }, "笔从 Mac 同步过来")

        // 写两笔：当场显示，Mac 回推后销账，画面上还是两笔
        vc.pick(pen: 0)
        r.fingerDraws = true
        func on(_ page: Int) -> Int { s.strokes.filter { $0.page == page }.count }
        /// 真的画在屏幕上的（页面的笔迹层里有、位图也出来了），不只是数据里有。
        func drawn(_ p: Int) -> Int { r.groups[p]?.ink.contents == nil ? 0 : r.groups[p]?.ink.strokes.count ?? 0 }
        func sample(_ p: Int, _ x: CGFloat, _ y: CGFloat) -> ReaderView.InkSample { .init(at: r.docPoint(page: p, nx: x, ny: y), pressure: 0.6, isPencil: false) }
        func line(_ p: Int, _ y: CGFloat) async {
            _ = r.beginStroke([sample(p, 0.2, y)])
            for i in 1...50 { r.moveStroke([sample(p, 0.2 + CGFloat(i) * 0.01, y + sin(CGFloat(i) / 5) * 0.01)]); if i % 10 == 0 { await pause(0.01) } }
            r.endStroke(cancelled: false)
        }
        let n2 = on(2)
        await line(2, 0.3)
        check(on(2) == n2 + 1 && ink.pending.count == 1, "写完当场就在，等 Mac 回推")
        let id = s.strokes.last?.id
        check(await wait { ink.pending.isEmpty && ink.truth.filter { $0.page == 2 }.count == n2 + 1 }, "Mac 回推到了、销账")
        check(on(2) == n2 + 1 && s.strokes.last?.id == id, "还是同一笔：画面不重画、不闪")
        check(await wait { drawn(2) == n2 + 1 }, "笔迹画在页面上", "\(drawn(2)) 笔")
        // 第二根手指马上落下：这一笔不算，Mac 那边也收不到
        _ = r.beginStroke([sample(2, 0.5, 0.6)])
        r.endStroke(cancelled: true)
        check(on(2) == n2 + 1 && s.liveStroke == nil, "刚按下就换成两指滚动：不留笔迹")
        await line(2, 0.4)
        await pause(0.3)
        shot("14a-输入板")

        // Mac 翻页 → 跟过去；自己滑 → Mac 跟过来
        check(await wait(10) { s.currentPageIndex == 20 && !r.follower.isActive }, "Mac 跳到第 21 页：这边跟过去", "第 \(s.currentPageIndex) 页")
        await pause(0.8)
        let y = (r.pageLayout?.docY(page: 25, frac: 0.02) ?? 0) * r.ds * r.zoom - r.scrollView.adjustedContentInset.top
        r.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        r.maybeEmit(final: true)
        let n25 = on(25)
        check(await wait(10) { on(25) == n25 + 1 }, "Mac 上写的一笔到了")
        check(await wait { drawn(25) == n25 + 1 }, "也画在页面上", "\(drawn(25)) 笔")
        check(await wait(8) { sharp(25) }, "滑到的那一页出图")

        // 擦、撤销
        await pause(0.4)
        vc.use(tool: .erase)
        _ = r.beginStroke([sample(25, 0.18, 0.3)])
        for i in 0...48 { r.moveStroke([sample(25, 0.18 + CGFloat(i) * 0.01, 0.3)]) }
        r.endStroke(cancelled: false)
        check(on(25) == n25, "擦：当场就没了", "\(on(25) - n25) 笔")
        await pause(0.8)
        check(on(25) == n25 && drawn(25) == n25, "擦完不会又冒出来", "\(on(25)) / \(drawn(25))")
        vc.reader?.undoStep(redo: false)
        check(await wait { on(25) == n25 + 1 }, "撤销：Mac 撤，这边跟着回来")
        await pause(0.6)

        // 按住不动：Mac 判长按，盘画在这边；松手不留笔迹
        vc.use(tool: .write)
        _ = r.beginStroke([sample(25, 0.5, 0.5)])
        check(await wait(4) { vc.radial.isOpen && s.liveStroke == nil }, "按住不动：选笔盘出来，那半笔撤掉")
        await pause(0.4)
        shot("14b-选笔盘")
        r.endStroke(cancelled: false)
        check(await wait { !vc.radial.isOpen } && on(25) == n25 + 1, "松手：盘收起，不留笔迹")

        // 断线照写，连回来补上
        let fm = FileManager.default
        check(await wait(15) { fm.fileExists(atPath: dir + "/offline") } , "Mac 停了服务")
        check(await wait(10) { vc.link.state != .connected }, "这边知道断了")
        await line(25, 0.7)
        check(on(25) == n25 + 2 && !vc.reader!.isHidden, "断线时照写，页面还在")
        fm.createFile(atPath: dir + "/written", contents: nil)
        check(await wait(25) { vc.link.state == .connected && ink.pending.isEmpty }, "自己连回来，补发的那笔 Mac 收到了")
        check(on(25) == n25 + 2, "不多不少", "\(on(25) - n25)")
        await pause(2)
        fm.createFile(atPath: dir + "/done", contents: nil)
        vc.leave()
        check(await wait { self.root.presentedViewController == nil }, "断开：回到首页")
    }

    private var root: UIViewController { router.rootForTest }
}
#endif
