#if DEBUG
import AppKit
import UniCore

/// 阅读区用例：贴片、标记层与拖选、⌘+滚轮缩放、文档内查找、命中闪烁、高亮撤销、冒烟。
@MainActor
enum ReaderCases {
    static func tiles(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        _ = await x.goto(page: 5)
        for _ in 0..<3 {
            let b = rv.clipView.bounds
            _ = rv.commandWheel(factor: 1.5, docPoint: NSPoint(x: b.midX, y: b.midY))
            await x.sleep(0.05)
        }
        _ = await x.wait(5) { !rv.isZooming }
        await x.sleep(1.0)
        x.check(rv.zoom > 2.5, String(format: "放大到 %.2f 倍", rv.zoom))
        let page = x.s.currentPageIndex
        // 等贴片是「这一档倍率」的那块（放大途中挂上的上一档那块，平移时被换掉是对的）
        let hasTile = await x.wait(8) {
            guard let t = rv.tiles[page] else { return false }
            return abs(t.image.width - Int((t.normRect.width * rv.pageW * rv.backingScale).rounded())) <= 2
        }
        x.check(hasTile, "当前页挂上了这一档倍率的高清贴片")
        await x.sleep(0.5)
        _ = Probe.take()
        _ = Probe.takeNotes()
        for _ in 0..<8 { await x.pan(rv, by: 0.01) }
        var c = Probe.take()
        x.check(c[.tileRequest] == 0, "小幅平移 8 次（累计 8% 视口高）：贴片出图 \(c[.tileRequest]) 次（应为 0）")
        for n in Probe.takeNotes() { x.metric(n) }
        await x.pan(rv, by: 0.6, settle: 0.6)
        c = Probe.take()
        x.check(c[.tileRequest] >= 1, "大幅平移（60% 视口高）：重新出图 \(c[.tileRequest]) 次")
        let covered = await x.wait(8) {
            let vis = rv.clipView.bounds
            return rv.realized.allSatisfy { i in
                let pf = rv.pageFrame(i)
                let core = vis.intersection(pf)
                guard !core.isNull, core.width > 1, core.height > 1 else { return true }
                guard let t = rv.tiles[i] else { return false }
                let cn = CGRect(x: (core.minX - pf.minX) / pf.width, y: (core.minY - pf.minY) / pf.height,
                                width: core.width / pf.width, height: core.height / pf.height)
                return t.normRect.insetBy(dx: -0.001, dy: -0.001).contains(cn)
            }
        }
        x.check(covered, "新贴片盖住了视口里的每一页")
        await x.zoom(rv, to: 1, settle: 0.8)
        x.check(abs(rv.zoom - 1) < 0.05, String(format: "缩回 %.2f 倍", rv.zoom))
    }

    static func marks(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        _ = await x.goto(page: 30)
        let p = x.s.currentPageIndex
        let rects = [CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.018), CGRect(x: 0.1, y: 0.222, width: 0.4, height: 0.018)]
        let added = (p...min(p + 2, x.pageCount - 1)).map { q in
            Highlight(page: q, anchor: rects[0].union(rects[1]), quote: "自测", rects: rects,
                      color: InkColor(r: 255, g: 214, b: 0, a: 1), style: .fill)
        }
        x.s.highlights.append(contentsOf: added)
        await x.sleep(0.8)
        x.check(rv.groups[p]?.marks.marks.isEmpty == false, "高亮进了标记层")
        _ = Probe.take()
        for _ in 0..<6 { await x.pan(rv, by: 0.01) }
        var c = Probe.take()
        x.check(c[.marksDraw] == 0, "滚动停下 6 次：标记层位图重画 \(c[.marksDraw]) 次（应为 0）")

        // 拖选：合成事件直接交给阅读区（不经过系统，光标不动）
        guard let win = rv.window else { throw SelfTestFailure("阅读区不在窗口里") }
        let pf = rv.pageFrame(p)
        func event(_ type: NSEvent.EventType, nx: CGFloat, ny: CGFloat) -> NSEvent? {
            let d = NSPoint(x: pf.minX + nx * pf.width, y: pf.minY + ny * pf.height)
            return NSEvent.mouseEvent(with: type, location: rv.docView.convert(d, to: nil), modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        _ = Probe.take()
        guard let down = event(.leftMouseDown, nx: 0.1, ny: 0.30) else { throw SelfTestFailure("合成不了鼠标事件") }
        rv.readerMouseDown(down)
        for i in 1...12 {
            if let e = event(.leftMouseDragged, nx: 0.1 + 0.05 * CGFloat(i), ny: 0.30 + 0.004 * CGFloat(i)) {
                rv.readerMouseDragged(e)
            }
            await x.sleep(0.02)
        }
        if let up = event(.leftMouseUp, nx: 0.7, ny: 0.348) { rv.readerMouseUp(up) }
        await x.sleep(0.4)
        c = Probe.take()
        let selRects = rv.selection?.rects[p] ?? []
        x.check(!selRects.isEmpty, "拖选出了选区（\(selRects.count) 行）")
        x.check(rv.groups[p]?.selection.path != nil, "选区画在单独的矢量层上")
        x.check(c[.marksDraw] == 0, "拖选 12 下：标记层位图重画 \(c[.marksDraw]) 次（应为 0）")
        rv.clearSelection()
        await x.sleep(0.3)
        x.check(rv.groups[p]?.selection.path == nil, "清掉选区后矢量层也清空")
        // 摆回：删掉加的高亮
        let ids = Set(added.map(\.id))
        x.s.highlights.removeAll { ids.contains($0.id) }
        _ = await x.wait(3) { !x.ws.highlights(documentId: x.docId).contains { ids.contains($0.id) } }
    }

    /// ⌘+滚轮一段：`steps` 下，每下乘 `factor`，16ms 一下（≈ 触控板连续滚），以视口中心为锚。
    /// 返回这段手势期间（最后一下之后、停手补渲之前）的计数与主线程忙闲。
    private static func wheelGesture(_ x: SelfTestContext, _ rv: ReaderView, factor: CGFloat, steps: Int) async -> (counts: ProbeCounts, meter: MainBusyMeter) {
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        for _ in 0..<steps {
            _ = rv.commandWheel(factor: factor, docPoint: rv.viewportCenterAnchor.doc)
            await x.sleep(0.016)
        }
        meter.stop()
        return (Probe.take(), meter)
    }

    static func wheelZoom(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        let s = x.s
        let had = x.inkSnapshot()
        let center = min(100, x.pageCount - 1)
        guard await x.goto(page: center) else { throw SelfTestFailure("跳不到第 \(center + 1) 页") }
        // 前后 12 页各写一笔：缩小时新露出来的页有笔迹要画
        for p in max(0, center - 12)...min(x.pageCount - 1, center + 12) {
            let pts = (0..<8).map { InkPoint(0.2 + 0.07 * Double($0), 0.5, 0.5) }
            x.app.inkBegin(in: s, page: p, color: .defaultInk, width: 2.5, type: .ballpoint, points: [pts[0]])
            x.app.inkAppend(Array(pts.dropFirst()), in: s)
            x.app.inkEnd(in: s)
        }
        await x.sleep(0.8)
        let z0 = rv.zoom
        // 放大到约 2.5 倍（看得见的页变少）
        let zin = await wheelGesture(x, rv, factor: 1.08, steps: 12)
        let zoomedIn = rv.zoom
        await x.sleep(0.6)
        // 缩小到约 0.5 倍（新露出来很多页）
        let zout = await wheelGesture(x, rv, factor: 0.9, steps: 15)
        let zoomedOut = rv.zoom
        func line(_ name: String, _ r: (counts: ProbeCounts, meter: MainBusyMeter)) -> String {
            let c = r.counts
            return "\(name)：拆页 \(c[.realizeDrop])、建页 \(c[.realizeAdd])、主线程画笔迹 \(c.fullInkRenders) 次、"
                + "排队出图 \(c[.baseRequest]) 次；主线程最长一拍 \(Int(r.meter.longest * 1000))ms、共忙 \(Int(r.meter.busy * 1000))ms"
        }
        x.metric(String(format: "倍率 %.2f → %.2f → %.2f", z0, zoomedIn, zoomedOut))
        x.metric(line("放大 12 下", zin))
        x.metric(line("缩小 15 下", zout))
        for (name, r) in [("放大", zin), ("缩小", zout)] {
            let c = r.counts
            x.check(c[.realizeDrop] == 0, "\(name)途中不拆页（拆了 \(c[.realizeDrop]) 页）")
            x.check(c.fullInkRenders == 0, "\(name)途中不在主线程画笔迹（画了 \(c.fullInkRenders) 次）")
            x.check(c[.baseRequest] == 0, "\(name)途中不排队出图（排了 \(c[.baseRequest]) 次）")
        }
        // 停手后：补渲一次，倍率回报给会话，看得见的页都有页图、笔迹层按新倍率画好
        let settled = await x.wait(3) {
            s.readZoom == rv.zoom && rv.groups.keys.allSatisfy { rv.images[$0] != nil }
                && rv.groups.values.allSatisfy { $0.ink.strokes.isEmpty || !$0.ink.isRenderingInBackground }
        }
        x.check(settled, String(format: "停手后补渲完：倍率 %.2f 回报给会话，%d 页都有页图、笔迹画好", rv.zoom, rv.groups.count))
        // 摆回：1 倍、删掉写的笔
        await x.zoom(rv, to: 1)
        await x.removeInk(addedSince: had)
    }

    /// ⌘F：结果写进会话、跳到命中处、发锚点（进度落库 + 平板广播）都得在主线程（清理方案 P0-9：原来 `await` 搜完之后
    /// 在线程池上接着写 `@Published`、调进 `DocTabModel`）。
    static func findInDoc(_ x: SelfTestContext) async throws {
        let s = x.s
        defer { s.clearSearch() }
        _ = Probe.take()
        s.searchQuery = "lazy dog 1233"
        s.scheduleSearch()
        let t0 = Date()
        while s.searchMatches.isEmpty || s.isSearching, Date().timeIntervalSince(t0) < 10 { await x.sleep(0.05) }
        await x.sleep(0.1)
        let c = Probe.take()
        x.check(s.searchMatches.contains { $0.page == 12 }, "搜到第 13 页（\(s.searchMatches.count) 处，\(x.ms(since: t0))）")
        x.check(c[.anchorEmit] >= 1, "跳到了命中处（发锚点 \(c[.anchorEmit]) 次，至少 1 次）")
        x.check(c[.anchorOffMain] == 0, "锚点都在主线程发（后台线程上 \(c[.anchorOffMain]) 次，应为 0）")
        // ⌘P 点正文命中：词要停在命中的那一页上，不是离它最近的上一页末行
        s.clearSearch()
        s.jump(page: 13, frac: 0, kind: .search)
        s.find("lazy", startingAt: 13)
        _ = await x.wait(10) { !s.searchMatches.isEmpty && !s.isSearching }
        let at = s.currentMatchIndex.map { s.searchMatches[$0].page }
        x.check(at == 13, "从正文命中打开：停在第 14 页上的第一处（在第 \((at ?? -2) + 1) 页）")
    }

    /// ⌘F 查找栏（2026-12-13 用户定换成系统查找栏的样子，工具栏搜索框去掉）：⌘F 那条路打开、挂在阅读区滚动视图的查找栏位上、
    /// 焦点在搜索框；在框里输词就搜、计数跟着变；完成收起、搜索清掉、焦点回阅读区。
    static func findBar(_ x: SelfTestContext) async throws {
        let s = x.s
        let rv = try x.rv()
        defer { s.clearSearch() }
        guard let pane = x.c.readerPane, let win = x.c.window else { throw SelfTestFailure("没有窗格") }
        x.c.beginReaderSearch(nil)   // 编辑菜单「查找…」⌘F 那条路
        await x.sleep(0.2)
        let bar = rv.scrollView.findBarView as? FindBar
        x.check(bar != nil && rv.scrollView.isFindBarVisible && pane.findBarShown, "⌘F：查找栏挂在阅读区上、显示着")
        guard let bar else { return }
        x.check((win.firstResponder as? NSView)?.isDescendant(of: bar.field) == true || win.firstResponder === bar.field,
                "焦点在搜索框里")
        bar.field.stringValue = "lazy dog 1233"
        bar.field.sendAction(bar.field.action, to: bar.field.target)   // 同打字（边打边搜）
        guard await x.wait(10, { !s.searchMatches.isEmpty && !s.isSearching }) else { throw SelfTestFailure("没搜到") }
        await x.sleep(0.2)
        x.check(s.searchQuery == "lazy dog 1233", "框里的词进了会话")
        x.check(bar.count.stringValue == String(format: L("%d of %d"), (s.currentMatchIndex ?? 0) + 1, s.searchMatches.count),
                "计数：\(bar.count.stringValue)")
        x.check(bar.arrows.isEnabled, "有命中：上 / 下一个能点")
        // 位置（2026-12-13 用户报两处）：栏紧贴工具栏下沿、不悬空；浮层（搜索结果等）摆在栏下面、不叠在栏上
        let barRect = bar.convert(bar.bounds, to: nil)
        let toolbarBottom = win.contentLayoutRect.maxY
        x.check(abs(barRect.maxY - toolbarBottom) < 0.5, "查找栏顶边贴着工具栏下沿（栏顶 \(barRect.maxY)，工具栏下沿 \(toolbarBottom)）")
        let layer = pane.floating.convert(pane.floating.bounds, to: nil)
        x.check(layer.maxY <= barRect.minY + 0.5, "浮层在查找栏下面（浮层顶 \(layer.maxY)，栏底 \(barRect.minY)）")
        x.check(abs(rv.visibleTopInset - (toolbarBottom == 0 ? 0 : rv.scrollView.contentInsets.top + barRect.height)) < 0.5,
                "阅读区按「工具栏 + 查找栏」算看得见的顶边（\(rv.visibleTopInset)）")
        bar.done.performClick(nil)
        await x.sleep(0.2)
        x.check(!rv.scrollView.isFindBarVisible && !pane.findBarShown, "完成：收起")
        x.check(s.searchQuery.isEmpty && s.searchMatches.isEmpty, "完成：搜索清掉")
        x.check(win.firstResponder === rv || (win.firstResponder as? NSView)?.isDescendant(of: rv) == true, "完成：焦点回阅读区")
        x.check(rv.scrollView.contentInsets.top == rv.topInset + ReaderView.topGap, "完成：第一页上方的留白回来了")
    }

    /// 清理方案 P0-31：切到一处命中时那 0.45 秒的闪烁，原来每帧都重画一次标记层整页位图。
    static func matchPulse(_ x: SelfTestContext) async throws {
        let s = x.s
        let rv = try x.rv()
        defer { s.clearSearch() }
        s.searchQuery = "lazy dog 1233"
        s.scheduleSearch()
        guard await x.wait(10, { !s.searchMatches.isEmpty && !s.isSearching }) else { throw SelfTestFailure("没搜到") }
        await x.sleep(1.0)   // 跳过去、落位、第一次闪烁都过去
        _ = Probe.take()
        rv.beginMatchPulseAnimation()
        await x.sleep(0.8)
        let c = Probe.take()
        x.check(!rv.isMatchPulsing, "闪烁结束了")
        x.check(c[.marksDraw] == 0, "闪烁期间标记层整页位图重画 \(c[.marksDraw]) 次（应为 0）")
    }

    /// 高亮的四种改动都进撤销栈（决策 10，清理方案 P0-42）：原来批注进、高亮不进，⌘Z 撤不回刚铺的高亮。
    /// 走阅读区的 ⌘Z 那条路（`performUndo`），每一步同时核对会话里的高亮与库里的行。
    /// 清理方案 80.10 把 `layoutOverlay` 按种类拆成几个函数：各种图钉照旧建、照旧收。
    static func overlayPins(_ x: SelfTestContext) async throws {
        let s = x.s, rv = try x.rv()
        let page = rv.realized.lowerBound   // 用眼下实化着的页（前面的用例可能把阅读区滚到了别处，不依赖顺序）
        let note = TextNote(page: page, anchor: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "自测图钉", rects: [])
        s.textNotes.append(note)
        let bm = s.addBookmark(page: page, frac: 0.3, title: "自测书签")
        let oldMarks = s.reviewMarks
        let mark = ReviewMark(page: page, frac: 0.4, tag: "自测")
        s.reviewMarks = oldMarks + [mark]
        let pad = x.app.addScratchPad(in: s, page: page, nx: 0.5, ny: 0.5)
        s.openPadID = nil   // 新建的纸会直接打开；先关上，图钉才显示
        defer {
            s.textNotes.removeAll { $0.id == note.id }
            if let bm { s.deleteBookmark(id: bm.id) }
            s.reviewMarks = oldMarks
            x.app.removeScratchPad(in: s, id: pad.id)
            s.openPadID = nil
        }
        func keys() -> Set<String> { rv.layoutOverlay(); return Set(rv.overlay.pins.keys) }
        let want = ["n-" + note.id.uuidString, "b-" + (bm?.id.uuidString ?? "-"), "r-" + mark.id.uuidString, "s-" + pad.id.uuidString]
        let k1 = keys()
        x.check(want.allSatisfy(k1.contains), "四种图钉都建了：缺 \(want.filter { !k1.contains($0) })")
        s.openPadID = pad.id
        x.check(keys().isEmpty, "草稿纸盖着：页上的图钉全收起")
        s.openPadID = nil
        s.textNotes.removeAll { $0.id == note.id }
        let k2 = keys()
        x.check(!k2.contains(want[0]) && want.dropFirst().allSatisfy(k2.contains), "删掉批注：只拆它那枚，其余三枚还在")
    }

    static func highlightUndo(_ x: SelfTestContext) async throws {
        let s = x.s, rv = try x.rv()
        func mine(_ id: UUID) -> Highlight? { s.highlights.first { $0.id == id } }
        func stored(_ id: UUID) -> Highlight? { x.ws.highlights(documentId: x.docId).first { $0.id == id } }
        func settled(_ want: Highlight?, _ id: UUID) async -> Bool {
            await x.wait(3) { mine(id) == want && stored(id)?.color == want?.color && stored(id)?.style == want?.style
                && (stored(id) == nil) == (want == nil) }
        }
        let h = Highlight(page: 0, anchor: CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.02), quote: "自测高亮",
                          rects: [CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.02)], color: Highlight.palette[0].color)
        s.addHighlights([h])
        x.check(await settled(h, h.id), "铺高亮：会话与库里都有")
        rv.performUndo(redo: false)
        x.check(await settled(nil, h.id), "撤销铺高亮：会话里没了（\(mine(h.id) == nil ? "没了" : "还在")），库里的行也删了（\(stored(h.id) == nil ? "删了" : "还在")）")
        rv.performUndo(redo: true)
        x.check(await settled(h, h.id), "重做：高亮回来，库里也回来（\(stored(h.id) == nil ? "库里没有" : "库里有")）")

        let blue = Highlight.palette[2].color
        rv.recolorHighlight(h.id, color: blue)
        x.check(await x.wait(3) { mine(h.id)?.color == blue && stored(h.id)?.color == blue }, "改色：会话与库里都换了")
        rv.performUndo(redo: false)
        x.check(await x.wait(3) { mine(h.id)?.color == h.color && stored(h.id)?.color == h.color }, "撤销改色：颜色回到原来的（库里 \(stored(h.id)?.color == h.color ? "也回了" : "没回")）")

        rv.restyleHighlight(h.id, style: .underline)
        x.check(await x.wait(3) { mine(h.id)?.style == .underline && stored(h.id)?.style == .underline }, "改画法：会话与库里都换了")
        rv.performUndo(redo: false)
        x.check(await x.wait(3) { mine(h.id)?.style == .fill && stored(h.id)?.style == .fill }, "撤销改画法：回到铺色")

        rv.deleteHighlight(h.id)
        x.check(await settled(nil, h.id), "删高亮：会话与库里都没了")
        rv.performUndo(redo: false)
        x.check(await x.wait(3) { mine(h.id) != nil && stored(h.id) != nil }, "撤销删除：高亮回来，库里也回来（\(stored(h.id) == nil ? "库里没有" : "库里有")）")

        s.highlights.removeAll { $0.id == h.id }   // 收尾（不进撤销栈）
        _ = await x.wait(3) { stored(h.id) == nil }
    }

    static func smoke(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        let t0 = Date()
        var reached = 0
        for p in stride(from: 0, to: x.pageCount, by: 20) {
            if await x.goto(page: p) { reached += 1 }
        }
        x.check(reached == (x.pageCount + 19) / 20, "整本隔 20 页跳一次，都跳到了（\(reached) 次，\(x.ms(since: t0))）")
        for factor in [1.6, 1.6, 1 / 1.6, 1 / 1.6] {
            let b = rv.clipView.bounds
            _ = rv.commandWheel(factor: factor, docPoint: NSPoint(x: b.midX, y: b.midY))
            _ = await x.wait(5) { !rv.isZooming }
            await x.sleep(0.5)
        }
        x.check(abs(rv.zoom - 1) < 0.05, String(format: "缩放来回后回到 %.2f 倍", rv.zoom))
        let p = x.s.currentPageIndex
        let shown = await x.wait(8) { rv.images[p] != nil }
        x.check(shown, "当前页有页图")
        x.metric("内存 \(SelfTest.memoryMB) MB")
    }

    /// 程序化缩放 / 重排之后的位置上报（清理方案第 78 项 / RD D5）：原来做完后 0.3 秒内一律不报，用户紧接着滚的那一下就丢了
    /// （量过：那 0.3 秒里程序化操作自己没有再来过位置通知，窗口只挡得住用户的滚动）。现在每种操作做完：
    /// ① 不滚：报出去的位置还是钉住的那一处（页码不乱跳）；② 紧接着像用户那样滚一下：新位置当场报出去。
    static func emitAfterZoom(_ x: SelfTestContext) async throws {
        let rv = try x.rv(), s = x.s
        guard await x.goto(page: min(60, x.pageCount - 1)) else { throw SelfTestFailure("跳不到") }
        await x.sleep(0.6)
        let f0 = x.c.window?.frame
        defer { if let f0 { x.c.window?.setFrame(f0, display: true) } }
        func pos() -> Double { s.scrollAnchor.map { Double($0.page) + $0.frac } ?? -1 }
        func userScroll() {
            var o = rv.clipView.bounds.origin
            o.y += rv.clipView.bounds.height * 0.4
            rv.clipView.scroll(to: o)
            rv.scrollView.reflectScrolledClipView(rv.clipView)
        }
        let ops: [(String, () async -> Void)] = [
            ("⌘+滚轮放大", { for _ in 0..<6 { _ = rv.commandWheel(factor: 1.06, docPoint: rv.viewportCenterAnchor.doc); await x.sleep(0.016) }
                             _ = await x.wait(1) { !rv.isZooming } }),
            ("⌘0 回 fit", { rv.commandZoomFit(); _ = await x.wait(2) { !rv.isZooming } }),
            ("窗口变窄重排", { if let f0 { x.c.window?.setFrame(f0.insetBy(dx: 60, dy: 0), display: true) } }),
            ("窗口变回重排", { if let f0 { x.c.window?.setFrame(f0, display: true) } }),
        ]
        for (name, op) in ops {
            let before = pos()
            await op()
            await x.sleep(0.02)
            let pinned = pos()
            x.check(abs(pinned - before) < 0.02, "\(name)：报出去的位置还是钉住的那一处（\(String(format: "%.3f → %.3f", before, pinned))）")
            userScroll()
            await x.sleep(0.03)
            let after = pos()
            x.check(after > pinned + 0.05, "\(name)：做完紧接着滚一下，新位置当场报出去（\(String(format: "%.3f → %.3f", pinned, after))）")
            await x.sleep(0.4)
        }
    }

    /// 阅读区切夜间模式（`ReaderView.scheduleNightRender`，原地反色 + 喂回缓存；清理方案第 78 项改走 `PageImageSlots` 后补的自测）：
    /// 切的那一拍起每一拍查一遍，实化着的页没有一页的图变空；最后每页都是当前颜色、当前宽度的那一版。来回切两次也一样。
    static func readerNightSwitch(_ x: SelfTestContext) async throws {
        let rv = try x.rv(), night0 = NightMode.isOn
        defer { UserDefaults.standard.set(night0, forKey: NightMode.key) }
        guard await x.goto(page: min(30, x.pageCount - 1)) else { throw SelfTestFailure("跳不到") }
        await x.sleep(0.8)
        func pages() -> [Int] { Array(rv.realized).filter { rv.groups[$0] != nil } }
        func blank() -> Bool { pages().contains { rv.groups[$0]?.image.contents == nil } }
        // 图层上的图就是缓存里当前颜色、当前宽度那一张（夜间标志先改、反色后才换图，光看标志会提前算到位）
        func allCurrent() -> Bool {
            pages().allSatisfy { i in
                guard let want = PageRenderEngine.shared.cached(rv.baseKey(i, width: rv.basePixelW)) else { return false }
                return (rv.groups[i]?.image.contents as AnyObject?) === want
            }
        }
        _ = await x.wait(3) { allCurrent() }
        x.check(allCurrent(), "前提：实化着的 \(pages().count) 页图都到位")
        for (step, flips) in [("切一次", 1), ("连切两次", 2)] {
            var blanks = 0
            for _ in 0..<flips { NightMode.toggle(); if blank() { blanks += 1 } }
            let t0 = Date()
            while Date().timeIntervalSince(t0) < 2 {
                if blank() { blanks += 1 }
                if allCurrent() { break }
                await x.sleep(0.01)
            }
            x.check(blanks == 0, "\(step)：没有一拍出现空白页（\(blanks) 拍，应为 0）")
            x.check(allCurrent(), "\(step)：每页都换成了\(NightMode.isOn ? "夜间" : "白天")那一版（\(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000))ms）")
        }
    }
}
#endif
