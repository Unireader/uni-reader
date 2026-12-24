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
        await pause(1.8)
        await padLasso(vc, r, s, ink, n: n25 + 2)
        await padNotes(r, s)
        await padScratch(vc, r)
        await padBoardAndNote(vc)
        await padExercises(vc)
        fm.createFile(atPath: dir + "/done", contents: nil)
        vc.leave()
        check(await wait { self.root.presentedViewController == nil }, "断开：回到首页")
    }

    private var root: UIViewController { router.rootForTest }

    /// 框选：只动圈中的；连挪两次中间不闪回；复制、粘贴、剪切用 Mac 的剪贴板。
    private func padLasso(_ vc: PadViewController, _ r: ReaderView, _ s: DocSession, _ ink: PadInk, n: Int) async {
        vc.use(tool: .lasso)
        func sample(_ x: CGFloat, _ y: CGFloat) -> ReaderView.InkSample { .init(at: r.docPoint(page: 25, nx: x, ny: y), pressure: 0.5, isPencil: false) }
        func drag(_ pts: [(CGFloat, CGFloat)]) {
            _ = r.beginStroke([sample(pts[0].0, pts[0].1)])
            for p in pts.dropFirst() { r.moveStroke([sample(p.0, p.1)]) }
            r.endStroke(cancelled: false)
        }
        drag([(0.1, 0.66), (0.4, 0.64), (0.8, 0.66), (0.8, 0.74), (0.4, 0.75), (0.1, 0.74)])
        guard let id = r.lassoSelection?.strokeIDs.first, r.lassoSelection?.strokeIDs.count == 1 else { check(false, "圈中一笔", "\(r.lassoSelection?.strokeIDs.count ?? 0)"); return }
        func top() -> Float { s.strokes.first { $0.id == id }?.points.map(\.y).min() ?? -1 }
        let from = top()
        drag([(0.45, 0.7), (0.45, 0.72), (0.45, 0.75)])
        drag([(0.45, 0.75), (0.45, 0.77), (0.45, 0.8)])
        let to = top()
        check(abs(to - from - 0.1) < 0.005, "挪两次：当场就在新位置", "\(from) → \(to)")
        var steady = true
        for _ in 0..<60 { await pause(0.02); steady = steady && top() == to }
        check(steady && ink.pending.isEmpty, "等回推的过程里不闪回、还是同一笔")
        check(r.lassoSelection?.strokeIDs == [id], "选中的还选着")
        ink.clip(cut: false, page: 25, strokes: [id], notes: [])
        await pause(0.2)
        ink.paste(page: 25, at: CGPoint(x: 0.5, y: 0.5))
        check(await wait { s.strokes.filter { $0.page == 25 }.count == n + 1 }, "粘贴：多出来的一笔显示出来")
        await pause(0.5)
        ink.clip(cut: true, page: 25, strokes: [id], notes: [])
        check(top() == -1, "剪切：当场就没了")
        await pause(0.6)
        check(s.strokes.filter { $0.page == 25 }.count == n && top() == -1, "剪切后不会又冒出来")
        vc.use(tool: .read)
    }

    private func padNotes(_ r: ReaderView, _ s: DocSession) async {
        check(await wait(10) { s.textNotes.contains { $0.text == "自测批注" && $0.rects.count == 1 } && s.highlights.count >= 1 }, "Mac 加的批注和高亮显示出来")
        guard let i = s.textNotes.firstIndex(where: { $0.text == "自测批注" }) else { return }
        let id = s.textNotes[i].id
        check(await wait { r.pins[id] != nil }, "页上有图钉")
        s.textNotes[i].text = "iOS 改过"
        await pause(0.6)
        check(s.textNotes.first { $0.id == id }?.text == "iOS 改过", "改了字，回推后还是改过的")
        check(s.addBookmark(page: 25, frac: 0.1, title: "自测书签") != nil, "加书签")
        await pause(0.5)
        check(s.bookmarks.contains { $0.title == "自测书签" }, "书签还在")
    }

    private func padScratch(_ vc: PadViewController, _ r: ReaderView) async {
        r.onNewPad(25, 0.5, 0.5)
        guard await wait(10, { vc.shown == .scratch && vc.canvas?.didPlace == true }), let v = vc.canvas, let ink = vc.canvasInk, let s = vc.canvasSession else {
            check(false, "草稿纸打开", "\(vc.shown)"); return
        }
        check(true, "新建草稿纸：这边跟着打开")
        check(await wait(8) { v.hasPageImage }, "纸下面垫着书页")
        func at(_ x: CGFloat, _ y: CGFloat) -> ScratchPadView.Sample { (CGPoint(x: (x - v.vp.origin.x) * v.vp.zoom, y: (y - v.vp.origin.y) * v.vp.zoom), 0.6, false) }
        func drag(_ pts: [(CGFloat, CGFloat)]) {
            _ = v.beginStroke([at(pts[0].0, pts[0].1)])
            for p in pts.dropFirst() { v.moveStroke([at(p.0, p.1)]) }
            v.endStroke(cancelled: false)
        }
        func line(_ y: CGFloat) -> [(CGFloat, CGFloat)] { (0...30).map { (CGFloat($0) * 4 - 60, y + sin(CGFloat($0) / 4) * 4) } }
        vc.pick(pen: 0)
        v.fingerDraws = true
        drag(line(-60))
        check(s.scratchStrokes.count == 1, "写完当场就在")
        drag(line(40))
        check(await wait { ink.pending.isEmpty && ink.truth.count == 2 }, "Mac 回推、销账")
        check(s.scratchStrokes.count == 2, "还是两笔")
        await pause(0.4)
        shot("14c-草稿纸")
        vc.use(tool: .erase)
        drag(line(-60))
        check(s.scratchStrokes.count == 1, "擦：当场就没了", "\(s.scratchStrokes.count)")
        await pause(0.7)
        vc.undo(redo: false)
        check(await wait { s.scratchStrokes.count == 2 }, "撤销：回来了")
        await pause(0.4)
        vc.use(tool: .lasso)
        drag([(-90, 20), (0, 15), (90, 20), (90, 60), (0, 65), (-90, 60)])
        check(v.lassoSel?.ids.count == 1, "圈中一笔", "\(v.lassoSel?.ids.count ?? 0)")
        let before = s.scratchStrokes.last?.points.first?.x ?? 0
        drag([(0, 40), (10, 40), (40, 40)])
        await pause(0.6)
        check((s.scratchStrokes.last?.points.first?.x ?? 0) > before + 20, "框选挪动")
        vc.changePad { $0.pattern = .grid }
        check(await wait { vc.pads.last?.pattern == .grid && v.pad?.pattern == .grid }, "改底纹")
        await pause(0.3)
        let id = v.padID
        vc.open(pad: -1)
        check(await wait { vc.shown == .page && r.pins[id] != nil }, "收起：回到书页，页上有图钉")
    }

    private func padExercises(_ vc: PadViewController) async {
        let ex = vc.exercise
        func group() -> [String: Any]? { vc.exerciseGroups.first { PadWire.str($0, "key").hasPrefix("doc:") && PadWire.int($0, "count") == 3 } }
        guard await wait(15, { group() != nil }), let g = group() else { check(false, "习题分组下来了", "\(vc.exerciseGroups.count) 组"); return }
        vc.open(exercises: PadWire.str(g, "key"))
        guard await wait(8, { vc.shown == .exercise && ex.items.count == 3 }) else { check(false, "开了一组题", "\(vc.shown)，\(ex.items.count) 道"); return }
        ex.go(ex.items.firstIndex { $0.exercise.kind == .single } ?? 0)
        check(ex.options.count == 3 && ex.stem.markdown.contains("输入板自测题 1"), "题干和选项显示出来")
        check(await wait(8) { ex.originalImage != nil }, "带图的题摆出原题图")
        ex.toggle("A")
        check(await wait { ex.current?.answer?.correct == true && ex.resultLabel.text == L("Correct") }, "单选点了就交：判对")
        await pause(0.3)
        shot("14f-习题")
        ex.go(ex.items.firstIndex { $0.exercise.kind == .multiple } ?? 0)
        check(ex.current?.answer == nil && !ex.submitButton.isHidden && !ex.submitButton.isEnabled, "多选：没勾不能交")
        ex.toggle("A")
        ex.submit()
        check(await wait { ex.current?.answer?.correct == false }, "少选：判错", ex.resultLabel.text ?? "")
        await pause(0.2)
        ex.toggleStar()
        check(await wait { ex.current?.exercise.starred == true }, "收藏")
        check(await wait(8) { ex.current?.exercise.kind == .fill }, "Mac 翻到填空题：跟着翻")
        await pause(0.4)
        vc.exerciseScratch = true
        guard await wait(8, { vc.shown == .exerciseScratch && vc.canvas?.didPlace == true }), let v = vc.canvas else { check(false, "题目草稿纸打开", "\(vc.shown)"); return }
        vc.use(tool: .write)
        v.fingerDraws = true
        _ = v.beginStroke([(CGPoint(x: 200, y: 200), 0.6, false)])
        for i in 1...30 { v.moveStroke([(CGPoint(x: 200 + CGFloat(i) * 5, y: 200), 0.6, false)]) }
        v.endStroke(cancelled: false)
        check(await wait { vc.canvasInk?.truth.count == 1 && vc.canvasInk?.pending.isEmpty == true }, "草稿纸上写一笔，Mac 收到")
        await pause(0.5)
        vc.exerciseScratch = false
        check(vc.shown == .exercise, "回到题目")
        ex.close()
        check(await wait { vc.shown == .page }, "退出习题：回到书页")
        check(await wait(10) { vc.shown == .exercise && ex.items.count == 3 }, "Mac 切到习题：跟着开")
        check(await wait(10) { vc.shown == .page }, "Mac 切回书：跟着收起")
        await pause(0.5)
    }

    private func padBoardAndNote(_ vc: PadViewController) async {
        vc.link.send(["type": "boardAdd", "mode": 1, "w": 595, "h": 842, "template": Int(BoardTemplate.lined.code), "count": 3])
        guard await wait(10, { vc.shown == .board && vc.canvas?.didPlace == true && vc.canvas?.paged == true }), let v = vc.canvas, let s = vc.canvasSession else {
            check(false, "画板打开", "\(vc.shown)"); return
        }
        check(s.boardPages.count == 3, "新建分页画板：三页", "\(s.boardPages.count)")
        vc.use(tool: .write)
        v.fingerDraws = true
        _ = v.beginStroke([(CGPoint(x: 200, y: 200), 0.6, false)])
        for i in 1...30 { v.moveStroke([(CGPoint(x: 200 + CGFloat(i) * 5, y: 200), 0.6, false)]) }
        v.endStroke(cancelled: false)
        check(await wait(10) { !s.boardImages.isEmpty && v.imagesLayer.hasImage(s.boardImages[0].image) }, "Mac 放的图取来了")
        await pause(0.3)
        shot("14d-画板")
        check(await wait(10) { v.currentPage == 2 && !v.isMoving }, "Mac 滚到第 3 页：跟过去", "第 \(v.currentPage + 1) 页")
        await pause(0.4)
        v.dragBy(CGPoint(x: 0, y: 6000))
        v.dragEnded()
        check(v.currentPage == 0, "自己滑回第 1 页")
        await pause(0.8)
        v.dragBy(CGPoint(x: 0, y: -9000))
        v.dragBy(CGPoint(x: 0, y: -200))
        v.dragEnded()
        check(await wait { s.boardPages.count == 4 }, "拉到底：Mac 加了一页，这边也有了", "\(s.boardPages.count)")

        check(await wait(10) { vc.shown == .note && vc.note?.body.markdown.contains("第一版") == true }, "Mac 换成笔记：显示正文")
        await pause(0.3)
        shot("14e-笔记")
        check(await wait(10) { vc.note?.body.markdown.contains("第二版") == true }, "笔记存盘后跟着更新")
        check(await wait(10) { vc.shown == .page && vc.reader?.isHidden == false }, "换回书页")
    }
}
#endif
