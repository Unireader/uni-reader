#if DEBUG
import AppKit
import UniCore

/// 参考窗独立窗口第一次弹出的落点（`REF-WINDOW-PLAN.md §11.3` b，原写「待真机验」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 没有窗口位置记忆时，落在阅读窗右下角内侧（离右边、下边各 24 点）、尺寸 = 覆盖层记着的尺寸——看起来是覆盖层原地弹出来的；
/// 之后按位置记忆。
/// 只改自测副本自己的偏好设置（窗口位置记忆、参考窗形态），用完放回。
@MainActor
enum RefWindowCases {
    static func refWindowFirstPlacement(_ x: SelfTestContext) async throws {
        guard let host = x.c.window else { throw SelfTestFailure("没有阅读窗") }
        let d = UserDefaults.standard, frameKey = "NSWindow Frame RefWindow"
        let savedFrame = d.object(forKey: frameKey)
        let model = x.c.refWindow
        let mode0 = model.mode
        defer {
            if model.isOpen { model.close() }
            model.setMode(mode0)
            if let savedFrame { d.set(savedFrame, forKey: frameKey) } else { d.removeObject(forKey: frameKey) }
        }
        if model.isOpen { model.close() }
        await x.sleep(0.2)
        d.removeObject(forKey: frameKey)
        model.setMode(.window)
        x.c.toggleReference()
        _ = await x.wait(3) { x.c.refWindowController?.window?.isVisible == true }
        guard let win = x.c.refWindowController?.window else { throw SelfTestFailure("参考窗独立窗口没出来") }
        let f = win.frame, h = host.frame, size = model.size
        x.check(abs(f.width - size.width) < 1 && abs(f.height - size.height) < 1,
                "第一次弹出：尺寸 = 覆盖层记着的尺寸（\(Int(f.width))×\(Int(f.height))，应为 \(Int(size.width))×\(Int(size.height))）")
        x.check(abs(f.maxX - (h.maxX - 24)) < 1 && abs(f.minY - (h.minY + 24)) < 1,
                "落在阅读窗右下角内侧（右边差 \(Int(h.maxX - f.maxX))、下边差 \(Int(f.minY - h.minY))，应各 24）")

        // 之后按记忆：挪开、关掉、再打开 → 回到挪过的地方
        let moved = f.offsetBy(dx: -150, dy: 80)
        win.setFrame(moved, display: false)
        model.close()
        _ = await x.wait(2) { x.c.refWindowController == nil }
        x.c.toggleReference()
        _ = await x.wait(3) { x.c.refWindowController?.window?.isVisible == true }
        let again = x.c.refWindowController?.window?.frame ?? .zero
        x.check(abs(again.minX - moved.minX) < 1 && abs(again.minY - moved.minY) < 1, "再打开：回到上次挪到的地方（按位置记忆）")
    }

    /// §11.3 第 d 条：覆盖层 → 独立窗口 → 覆盖层来回切，每种形态下 ⌘+滚轮都还能缩放；渲染认领登记表里只有眼下这种形态的一份页流
    /// （§11.3 坑 1、2：切回覆盖层时把新页流的认领一起没收、或旧窗口的认领没交还）。
    static func refZoomSwitch(_ x: SelfTestContext) async throws {
        let model = x.c.refWindow, mode0 = model.mode, zoom0 = model.viewZoom
        defer {
            if model.isOpen { model.close() }
            model.setMode(mode0)
            model.viewZoom = zoom0
        }
        if model.isOpen { model.close() }
        model.viewZoom = 1
        func streams(_ w: NSWindow?) -> [RefPageStreamView] {
            func walk(_ v: NSView) -> [RefPageStreamView] { ((v as? RefPageStreamView).map { [$0] } ?? []) + v.subviews.flatMap(walk) }
            return w?.contentView.map(walk) ?? []
        }
        func current() -> RefPageStreamView? {
            model.mode == .window ? streams(x.c.refWindowController?.window).first : streams(x.c.window).first
        }
        model.setMode(.overlay)
        x.c.toggleReference()
        model.load(documentId: x.docId, workspace: x.ws)   // 装上自测那本书（不然没有排版，缩放入口不接）
        _ = await x.wait(4) { model.layout != nil }
        for (step, mode) in [("覆盖层", RefWindowMode.overlay), ("切到独立窗口", .window), ("切回覆盖层", .overlay)] {
            if model.mode != mode { model.setMode(mode) }
            _ = await x.wait(4) { current() != nil && model.layout != nil }
            await x.sleep(0.4)
            guard let v = current() else { x.check(false, "\(step)：页流没出来"); continue }
            let z0 = v.selfTestMagnification
            let handled = v.selfTestCommandWheel(1.3)
            await x.sleep(0.3)
            x.check(handled && v.selfTestMagnification > z0 + 0.05, "\(step)：⌘+滚轮能缩放（\(String(format: "%.2f", z0)) → \(String(format: "%.2f", v.selfTestMagnification))）")
            let hosts = model.renderClients.values.map(\.host)
            x.check(hosts.count == 1 && hosts.first == (mode == .window ? .window : .overlay),
                    "\(step)：渲染认领只有眼下这一份页流（\(hosts)）")
            _ = v.selfTestCommandWheel(1 / 1.3)
        }
    }

    /// 参考窗切夜间模式（清理方案第 78 项 / P0-31 留下的那处）：页图只替换不清空——切的那一拍起每一拍查一遍，没有一页变空；
    /// 最后每页都换成新颜色的那一版。来回切两次（第二次在反色还没回来时就切）也一样。
    static func refNightSwitch(_ x: SelfTestContext) async throws {
        let model = x.c.refWindow, mode0 = model.mode, night0 = NightMode.isOn
        defer {
            if model.isOpen { model.close() }
            model.setMode(mode0)
            UserDefaults.standard.set(night0, forKey: NightMode.key)
        }
        if model.isOpen { model.close() }
        model.setMode(.overlay)
        x.c.toggleReference()
        model.load(documentId: x.docId, workspace: x.ws)
        func stream() -> RefPageStreamView? {
            func walk(_ v: NSView) -> RefPageStreamView? { (v as? RefPageStreamView) ?? v.subviews.lazy.compactMap(walk).first }
            return x.c.window?.contentView.flatMap(walk)
        }
        _ = await x.wait(5) { stream()?.selfTestPageImages.contains { $0.current } == true }
        guard let v = stream() else { throw SelfTestFailure("参考窗页流没出来") }
        _ = await x.wait(3) { !v.selfTestPageImages.isEmpty && v.selfTestPageImages.allSatisfy(\.current) }
        x.check(v.selfTestPageImages.allSatisfy(\.current), "前提：参考窗各页的图都到位（\(v.selfTestPageImages.count) 页）")
        for (step, flips) in [("切一次", 1), ("连切两次（反色还没回来就再切）", 2)] {
            var blanks = 0
            for _ in 0..<flips {
                NightMode.toggle()
                if v.selfTestPageImages.contains(where: { !$0.shown }) { blanks += 1 }
            }
            let t0 = Date()
            while Date().timeIntervalSince(t0) < 1.5 {
                if v.selfTestPageImages.contains(where: { !$0.shown }) { blanks += 1 }
                if v.selfTestPageImages.allSatisfy(\.current) { break }
                await x.sleep(0.01)
            }
            x.check(blanks == 0, "\(step)：没有一拍出现空白页（\(blanks) 拍有空页，应为 0）")
            x.check(v.selfTestPageImages.allSatisfy(\.current), "\(step)：每页都换成了\(NightMode.isOn ? "夜间" : "白天")那一版（\(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000))ms）")
        }
    }

    /// §9 第 c 条（§7 的风险）：参考窗快速滚动时，主阅读区跳到新页、新页图到位的耗时有没有被挤长。
    /// 先量不开参考窗时跳到一页远处出图要多久，再开参考窗、一边每帧滚它一边让主阅读区跳到另一页远处，比两次。
    static func refScrollStarve(_ x: SelfTestContext) async throws {
        let rv = try x.rv(), model = x.c.refWindow, mode0 = model.mode
        defer { if model.isOpen { model.close() }; model.setMode(mode0) }
        if model.isOpen { model.close() }
        func jumpAndTime(_ page: Int) async -> Double {
            let t0 = CFAbsoluteTimeGetCurrent()
            _ = await x.goto(page: page)
            _ = await x.wait(6) { rv.hasTargetImage(page, width: rv.currentBaseWidth()) }
            return (CFAbsoluteTimeGetCurrent() - t0) * 1000
        }
        _ = await jumpAndTime(2)
        let alone = await jumpAndTime(min(x.pageCount - 1, 120))

        model.setMode(.overlay)
        x.c.toggleReference()
        model.load(documentId: x.docId, workspace: x.ws)
        _ = await x.wait(4) { model.layout != nil }
        func stream(_ v: NSView) -> RefPageStreamView? { (v as? RefPageStreamView) ?? v.subviews.lazy.compactMap(stream).first }
        _ = await x.wait(4) { x.c.window?.contentView.flatMap(stream) != nil }
        await x.sleep(0.4)
        guard let ref = x.c.window?.contentView.flatMap(stream) else { throw SelfTestFailure("参考窗页流没出来") }
        let y0 = ref.selfTestScrollY
        var scrolling = true
        let scroller = Task { @MainActor in
            while scrolling { ref.selfTestScroll(byViewportFraction: 0.35); try? await Task.sleep(for: .milliseconds(16)) }
        }
        await x.sleep(0.3)
        let target = min(x.pageCount - 1, 170)
        let busy = await jumpAndTime(target)
        scrolling = false
        await scroller.value
        x.check(ref.selfTestScrollY > y0 + 500, "参考窗确实一直在滚（滚了 \(Int(ref.selfTestScrollY - y0)) pt）")
        x.metric("主阅读区跳页出图：不开参考窗 \(Int(alone)) ms，参考窗一边快滚 \(Int(busy)) ms")
        x.check(rv.hasTargetImage(target, width: rv.currentBaseWidth()), "参考窗快滚时：主阅读区跳去的那一页页图照样到位")
        x.check(busy < max(alone * 3, alone + 400), "参考窗快滚时主阅读区出图没被挤长太多（\(Int(busy)) ms，不开时 \(Int(alone)) ms，线 = 三倍或多 400 ms）")
    }
}
#endif
