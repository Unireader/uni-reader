#if DEBUG
import UIKit
import UniCore

/// 手写笔与手指**经系统触摸**进来的那条路（别的用例直接喂采样点，走不到手势和压感换算）。系统不让 App 自己造触摸，所以要另一头配合：
/// 这里把要画什么写进 `ask.txt`（第几题、动作、窗口坐标），另一头看到新的一题就画，这里等结果核对。
/// 只在 `UNIREADER_SELFTEST_PART=pencil` 时跑，另一头是 iPadOS 虚拟机的手写笔工具（`docs/IOS-PLAN.md §7`）。
extension SelfTest {
    func pencil() async throws {
        let folder = WorkspaceRegistry.documentsRoot.appendingPathComponent("自测-" + UUID().uuidString.prefix(8) + ".unrd", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try WorkspaceManager.createWorkspace(at: folder)
        await router.open(folder)
        guard let split = router.current else { throw Stop(description: "工作区没打开") }
        split.open(documentId: try await importSample(into: split.workspace))
        guard await wait(8, { split.reader?.reader?.didSetup == true }), let r = split.reader?.reader else { throw Stop(description: "阅读区没落位") }
        let s = r.session, finger = r.fingerDraws
        defer { r.fingerDraws = finger }
        s.jump(page: 4, frac: 0, kind: .list)
        _ = await wait { s.currentPageIndex == 4 && !r.follower.isActive }
        await pause(0.5)

        var asked = 0
        func at(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint { r.convert(r.displayPoint(ofDoc: r.docPoint(page: 4, nx: nx, ny: ny)), to: nil) }
        /// 出一题：`动作 x1 y1 x2 y2 参数`。
        func ask(_ what: String, _ a: CGPoint, _ b: CGPoint, _ more: String = "-") {
            asked += 1
            let line = "\(asked) \(what) \(Int(a.x)) \(Int(a.y)) \(Int(b.x)) \(Int(b.y)) \(more)"
            try? line.write(to: out.appendingPathComponent("ask.txt"), atomically: true, encoding: .utf8)
        }
        func offset() -> CGFloat { r.scrollView.contentOffset.y }
        func still() async {   // 滚动停下来
            var y = offset()
            for _ in 0..<40 { await pause(0.15); if abs(offset() - y) < 0.5 { return }; y = offset() }
        }

        // 1 笔从轻到重画一条横线：一笔、位置对、压感跟着变
        r.fingerDraws = false
        r.tool = .write
        ask("pencil", at(0.15, 0.3), at(0.75, 0.3), "p=0.05:1,s=1")
        check(await wait(20) { s.strokes.count == 1 && s.liveStroke == nil }, "笔画一条线：落下一笔", "\(s.strokes.count) 笔")
        if let st = s.strokes.first, let a = st.points.first, let b = st.points.last {
            let ps = st.points.map(\.dz), n = ps.count
            log("  \(n) 个点，压感 \(ps.prefix(4).map { String(format: "%.2f", $0) }) … \(ps.suffix(4).map { String(format: "%.2f", $0) })")
            check(n > 100, "高频采样都收到了（1 秒的线）", "\(n) 个点")
            check(abs(a.x - 0.15) < 0.01 && abs(b.x - 0.75) < 0.01 && st.points.allSatisfy { abs($0.y - 0.3) < 0.005 }, "画在笔尖下面",
                  "起 \(a.x),\(a.y) 止 \(b.x),\(b.y)")
            check(ps[n / 10] < 0.45 && ps[n * 9 / 10] > 0.85, "压感从轻到重", "\(ps[n / 10]) → \(ps[n * 9 / 10])")
            check(zip(ps.dropFirst(3), ps.dropFirst(4)).allSatisfy { $1 > $0 - 0.05 }, "中途和收笔没有突然变细", "\(ps.suffix(6))")
        }
        await pause(0.3)
        shot("18a-手写笔")

        // 2 只用笔写时，手指滚动页面、不留笔迹
        var y0 = offset()
        ask("swipe", at(0.5, 0.45), at(0.5, 0.3))   // 再往下就按到工具条上了
        check(await wait(20) { abs(offset() - y0) > 20 }, "手指划：页面滚动", "\(offset() - y0)")
        await still()
        check(s.strokes.count == 1, "手指不留笔迹", "\(s.strokes.count) 笔")

        // 3 写着的时候手掌蹭到屏幕：页面不动，笔迹不断
        s.jump(page: 4, frac: 0, kind: .list)
        await still()
        y0 = offset()
        ask("palm", at(0.15, 0.4), at(0.75, 0.4), "p=0.5,s=2")
        check(await wait(20) { s.strokes.count == 2 && s.liveStroke == nil }, "手掌蹭着也写完一笔", "\(s.strokes.count) 笔")
        await still()
        check(abs(offset() - y0) < 1, "写的时候手掌蹭到：页面不滚", "\(offset() - y0)")
        if let st = s.strokes.last, let b = st.points.last { check(abs(b.x - 0.75) < 0.01, "这一笔没被打断", "止于 \(b.x)") }

        // 4 橡皮
        r.tool = .erase
        ask("pencil", at(0.45, 0.25), at(0.45, 0.35), "p=0.5,s=0.4")
        check(await wait(20) { s.strokes.count == 3 }, "笔当橡皮：第一条线从中间断开", "\(s.strokes.count) 条")

        // 5 手指也能写：一根手指划出一笔，压感取固定值
        r.tool = .write
        r.fingerDraws = true
        let n0 = s.strokes.count
        await pause(0.3)
        ask("swipe", at(0.2, 0.5), at(0.6, 0.5))
        check(await wait(20) { s.strokes.count == n0 + 1 && s.liveStroke == nil }, "打开「手指写字」：手指划出一笔", "\(s.strokes.count - n0) 笔")
        check(s.strokes.last?.points.allSatisfy { $0.dz == 0.5 } == true, "手指没有压感，用固定值")
        await pause(0.3)
        shot("18b-手指与橡皮")

        // 6 阅读时笔也能滚动，不留笔迹
        r.tool = .read
        r.fingerDraws = false
        await still()
        let n1 = s.strokes.count
        y0 = offset()
        ask("pencil", at(0.5, 0.65), at(0.5, 0.5), "p=0.5,s=0.4")
        check(await wait(20) { abs(offset() - y0) > 20 }, "阅读时用笔划：页面滚动", "\(offset() - y0)")
        await still()
        check(s.strokes.count == n1, "不留笔迹")
        router.showLauncher()
        await pause(0.3)
    }
}
#endif
