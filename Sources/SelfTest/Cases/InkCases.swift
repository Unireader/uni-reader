#if DEBUG
import AppKit
import UniCore

/// 笔迹用例：平板写字、收笔交接、批量改、框选与擦除的四条路径、写满字的页、滚过写满字的页、跳到正在写的那一页。
/// 每项写的笔做完都删掉（`removeInk(addedSince:)`）。
@MainActor
enum InkCases {
    static func ink(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        let s = x.s
        let had = x.inkSnapshot()
        let page = s.currentPageIndex
        let before = s.strokes.count
        let pageBefore = s.strokes.filter { $0.page == page }.count
        let strokes = 8
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        let points = await x.drawStrokes(count: strokes)
        meter.stop()
        let c = Probe.take()
        await x.waitInkPersisted()

        x.check(s.strokes.count == before + strokes, "\(strokes) 笔都进了会话（\(s.strokes.count - before)）")
        let added = x.inkSnapshot().subtracting(had).count
        x.check(added == strokes, "\(strokes) 笔都落了库（\(added)）")
        let limit = strokes * 3
        for (key, name) in [(ProbeKey.paneRefresh, "阅读窗格整体刷新"), (.windowTitle, "窗口标题刷新"), (.sidebarSync, "侧栏摆选中")] {
            x.check(c[key] <= limit, "\(name) \(c[key]) 次（≤ \(limit)；这期间 \(points) 个笔点）")
        }
        x.check(c[.inspectorRefresh] == 0, "Inspector 收起着：刷新 \(c[.inspectorRefresh]) 次（应为 0）")
        let draws = c[.inkLiveDraw], px = c[.inkLivePx]
        x.check(draws >= points / 2, "正在写的那一笔跟着画了（\(draws) 次 / \(points) 个点）")
        if let g = rv.groups[page] {
            let pagePx = Int(g.ink.bounds.width * g.ink.bounds.height * g.ink.contentsScale * g.ink.contentsScale)
            let avg = px / max(1, draws)
            x.check(avg * 5 < pagePx, "每次只画这一笔的外框：平均 \(avg / 1000)K 像素，整页 \(pagePx / 1000)K 像素")
        } else {
            x.check(false, "当前页的图层组不在")
        }
        x.check(rv.groups.values.allSatisfy { $0.live.strokes.isEmpty && $0.live.contents == nil }, "收笔后「正在写」那层清空")
        x.metric(String(format: "主线程：%d 个笔点共忙 %.0fms（每点 %.2fms），最长一拍 %.1fms，%d 拍",
                        points, meter.busy * 1000, meter.busy * 1000 / Double(max(1, points)), meter.longest * 1000, meter.turns))
        // 这一页原本没有笔迹时，第一笔整页画一次（没有可以补画的底图）
        let firstOnBlank = pageBefore == 0 ? 1 : 0
        x.check(c.fullInkRenders <= firstOnBlank && c[.inkLayerAppend] >= strokes - firstOnBlank,
                "收笔只补画新的一笔：补画 \(c[.inkLayerAppend]) 次，整页重画 \(c.fullInkRenders) 次（应 ≤ \(firstOnBlank)）")
        await x.removeInk(addedSince: had)
    }

    /// 用户 2026-12-05 报「写几笔就有一笔闪一下」：按真实节奏连写，每一拍画完后核对屏幕上该有的笔都在（`HandoffTally`）。
    /// 笔长、成批、间隔由报告抬头的随机种子定（`Fixtures.handoffPlan`），偶发失败照种子重跑写的是同一遍（清理方案 §2.6 / AM D.7）。
    static func handoff(_ x: SelfTestContext) async throws {
        let rv = try x.rv()
        let had = x.inkSnapshot()
        _ = await x.goto(page: 60)
        let plan = Fixtures.handoffPlan(seed: x.seed, count: 40)
        x.metric("种子 \(x.seed) 的写法指纹 \(Fixtures.fingerprint(plan))（同一个种子每次都该一样）")
        for zoomTarget: CGFloat in [1.0, 1.3] {
            await x.zoom(rv, to: zoomTarget, settle: 0.8)
            let s = x.s, page = s.currentPageIndex
            let watch = HandoffWatch(rv: rv, page: page)
            watch.start()
            _ = Probe.take()
            for (k, stroke) in plan.enumerated() {
                let y0 = 0.08 + Double(k % 20) * 0.042, x0 = k < 20 ? 0.1 : 0.55, n = stroke.points
                func pt(_ i: Int) -> InkPoint {
                    let t = Double(i) / Double(n - 1)
                    return InkPoint(x0 + 0.3 * t, y0 + 0.01 * sin(t * 14 + Double(k)), 0.5)
                }
                x.app.inkBegin(in: s, page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: [pt(0)])
                var i = 1
                for (m, delay) in zip(stroke.batches, stroke.delays) {   // 笔点 1~3 个一批（UDP 成批到），一批 8~16ms
                    x.app.inkAppend((i..<(i + m)).map(pt), in: s)
                    i += m
                    await x.sleep(delay)
                }
                x.app.inkEnd(in: s)
                // 笔与笔之间：有时紧接着下一笔（同一拍里收笔又落笔），有时停一会儿
                if stroke.gap > 0 { await x.sleep(stroke.gap) }
            }
            await x.sleep(0.6)
            watch.stop()
            let c = Probe.take()
            let t = watch.tally, tag = String(format: "%.1f 倍", rv.zoom)
            x.check(t.count(.strokeMissing) == 0,
                    "\(tag)：\(t.turns) 拍里，已收笔的笔不在屏幕上（整页层和正在写的层都没有）的拍 \(t.count(.strokeMissing)) 次" + watch.firstDetail(.strokeMissing))
            x.check(t.count(.inkBlank) == 0, "\(tag)：整页层有笔却没内容（这一页笔迹整片空白）的拍 \(t.count(.inkBlank)) 次" + watch.firstDetail(.inkBlank))
            x.check(t.count(.liveBlank) == 0, "\(tag)：正在写的那一笔画出来后又没了的拍 \(t.count(.liveBlank)) 次" + watch.firstDetail(.liveBlank))
            x.metric("\(tag)：新一笔头一帧晚到 \(t.count(.liveFirstFrameLate)) 拍（屏幕上原来就没有它，不是闪；改动前后都有）")
            x.check(t.count(.inkPending) == 0, "\(tag)：整页层在后台出图（屏幕上是旧图）的拍 \(t.count(.inkPending)) 次")
            x.check(c[.liveHandoffMissing] == 0, "\(tag)：换笔 / 清空时上一笔不在整页层 \(c[.liveHandoffMissing]) 次")
            x.check(c[.inkStrokeGone] == 0, "\(tag)：有笔从整页层里消失 \(c[.inkStrokeGone]) 次")
            x.metric("\(tag)：写字途中的停手补渲 \(c[.settleWhileWriting]) 次；交接时整页层后台出图在途 \(c[.liveHandoffInkPending]) 次")
        }
        await x.zoom(rv, to: 1)
        await x.removeInk(addedSince: had)
    }

    static func batch(_ x: SelfTestContext) async throws {
        _ = await x.goto(page: 90)
        let s = x.s, page = s.currentPageIndex, n = 200
        func stroke(_ k: Int) -> InkStroke {
            let y0 = 0.05 + Double(k % 40) * 0.022, x0 = 0.05 + Double(k / 40) * 0.18
            let pts = (0..<80).map { i -> InkPoint in
                let t = Double(i) / 79
                return InkPoint(x0 + 0.15 * t, y0 + 0.006 * sin(t * 20), 0.5)
            }
            return InkStroke(page: page, color: .defaultInk, width: 2, type: .ballpoint, points: pts,
                             layerId: s.activeLayerID ?? InkLayer.defaultID)
        }
        let had = x.inkSnapshot()
        let batch = (0..<n).map(stroke)
        func measure(_ label: String, expectRows: Int, _ change: () -> Void) async {
            let (c, _) = await x.counting(change, until: { s.persistedStrokes.isClean(s.strokes) })
            let us = c.micros(.persistInk), rows = c[.persistInkRows]
            x.check(rows == expectRows, "\(label)：写了 \(rows) 条（应为 \(expectRows)）")
            x.metric(String(format: "%@：落库对账主线程 %.1fms（%d 条，每条 %.0fµs）", label, Double(us) / 1000, rows,
                            Double(us) / Double(max(1, rows))))
        }
        await measure("一次加 \(n) 笔", expectRows: n) { s.strokes.append(contentsOf: batch) }
        let ids = Set(batch.map(\.id))
        await measure("这 \(n) 笔整体挪一下", expectRows: n) {
            s.strokes = s.strokes.map { st in
                guard ids.contains(st.id) else { return st }
                var m = st
                m.points = st.points.map { InkPoint(Double($0.x) + 0.01, Double($0.y), Double($0.z)) }
                return m
            }
        }
        let mid = x.inkSnapshot().subtracting(had).count
        x.check(mid == n, "库里多了 \(n) 笔（\(mid)）")
        await measure("这 \(n) 笔一起删掉", expectRows: n) { s.strokes.removeAll { ids.contains($0.id) } }
        let after = x.inkSnapshot()
        x.check(after == had, "删完库里回到原样（\(after.count) / \(had.count) 笔）")
    }

    /// 框选与擦除的四条路径（Mac 阅读区 / 草稿纸视图、平板页内 / 纸上）走同一份规则（清理方案 T7）：
    /// 平板经上行入口、Mac 经阅读区的松手提交，把同样的笔挪到页边——都停在页边、形状不变、两边结果相同；
    /// 缩放线宽跟着变；纸上框选不夹；两种擦除模式页内 / 纸上都对、隐藏图层不被擦。做完全部撤回 / 删掉。
    static func lasso(_ x: SelfTestContext) async throws {
        let app = x.app, s = x.s, rv = try x.rv()
        _ = await x.goto(page: 40)
        let page = s.currentPageIndex
        let had = x.inkSnapshot()
        let pinned0 = app.padSelectedSessionID, mode0 = app.eraserMode
        app.padSelectedSessionID = x.pdfTab.id
        var madePad: UUID?
        defer {
            rv.clearLassoSelection()
            app.padSelectedSessionID = pinned0
            app.eraserMode = mode0
            if s.openPadID != nil { s.openPadID = nil }
            if let id = madePad {
                s.scratchStrokes.removeAll { $0.padId == id }
                s.scratchPads.removeAll { $0.id == id }
            }
            if s.inkLayers.indices.contains(0), !s.inkLayers[0].visible { s.inkLayers[0].visible = true }
        }
        func send(_ o: [String: Any]) { app.server.onMessage?(o) }
        func nums(_ v: [Double]) -> [NSNumber] { v.map { NSNumber(value: $0) } }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-4 }
        let layer = s.activeLayerID ?? InkLayer.defaultID
        func line(_ x0: Double, _ y: Double, pad: UUID? = nil, step: Double = 0.01) -> InkStroke {
            InkStroke(page: pad == nil ? page : 0, color: .defaultInk, width: 2, type: .ballpoint,
                      points: (0..<10).map { InkPoint(x0 + Double($0) * step, y, 0.5) }, layerId: layer, padId: pad)
        }
        func span(_ id: UUID, in list: [InkStroke]) -> (lo: Double, hi: Double, w: Double)? {
            list.first { $0.id == id }.map { st in
                let xs = st.points.map { Double($0.x) }
                return (xs.min() ?? 0, xs.max() ?? 0, st.width)
            }
        }

        // —— 页内：平板与 Mac 本机把同样的笔挪到页边 ——
        let a = line(0.80, 0.20), b = line(0.80, 0.30)
        s.inkEdit("Draw", kind: .draw) { s.strokes += [a, b] }
        send(["type": "lassoMove", "page": page, "poly": nums([0.75, 0.15, 0.95, 0.15, 0.95, 0.25, 0.75, 0.25]), "dx": 0.5, "dy": 0.0])
        let pa = span(a.id, in: s.strokes)
        x.check(pa.map { near($0.hi, 1) && near($0.hi - $0.lo, 0.09) } ?? false,
                "平板框选挪过页边：停在页边、形状不变（\(pa.map { "\($0.lo)…\($0.hi)" } ?? "没了")）")
        rv.lassoSelection = LassoSelection(page: page, strokeIDs: [b.id], noteIDs: [], bounds: InkEdit.bounds([b]))
        rv.lassoGhostOffset = CGSize(width: 100_000, height: 0)
        rv.finishLassoDrag(mode: .move)
        let pb = span(b.id, in: s.strokes)
        x.check(pb.map { p in pa.map { near(p.lo, $0.lo) && near(p.hi, $0.hi) } ?? false } ?? false,
                "Mac 本机框选挪同样远：结果与平板那条相同（\(pb.map { "\($0.lo)…\($0.hi)" } ?? "没了")）")
        x.check(rv.lassoSelection.map { near(Double($0.bounds.maxX), 1) } ?? false, "Mac 本机：选中框跟到挪完的位置")
        // 缩放：平板绕给定锚点、Mac 绕对侧手柄，比例相同 → 长度与线宽都减半
        send(["type": "lassoScale", "page": page, "poly": nums([0.75, 0.15, 1.0, 0.15, 1.0, 0.25, 0.75, 0.25]),
              "ax": pa?.lo ?? 0, "ay": 0.2, "sx": 0.5, "sy": 0.5])
        let qa = span(a.id, in: s.strokes)
        x.check(qa.map { near($0.hi - $0.lo, 0.045) && $0.w == 1 } ?? false, "平板框选缩到一半：长度、线宽都减半")
        rv.lassoGhostScale = LassoScale(sx: 0.5, sy: 0.5, handle: .r)
        rv.finishLassoDrag(mode: .scale(.r))
        let qb = span(b.id, in: s.strokes)
        x.check(qb.map { near($0.hi - $0.lo, 0.045) && $0.w == 1 } ?? false, "Mac 本机框选缩到一半：长度、线宽都减半")
        // 四步都进了撤销栈
        for _ in 0..<4 { app.undoInk(in: s, redo: false) }
        x.check(span(a.id, in: s.strokes).map { near($0.lo, 0.80) && $0.w == 2 } ?? false
                && span(b.id, in: s.strokes).map { near($0.lo, 0.80) && $0.w == 2 } ?? false, "撤销四步：两笔回到原处")
        rv.clearLassoSelection()

        // —— 页内擦除：整笔 / 局部，隐藏图层不被擦 ——
        app.eraserMode = .partial
        send(["type": "erase", "phase": "move", "page": page, "pts": [nums([0.845, 0.20, 0.5])]])
        let parts = s.strokes.filter { $0.page == page && abs(Double($0.points.first?.y ?? 0) - 0.2) < 1e-6 }
        x.check(parts.count == 2 && !s.strokes.contains { $0.id == a.id }, "局部擦：中间擦断成两段（\(parts.count)）")
        app.eraserMode = .stroke
        s.inkLayers[0].visible = false
        send(["type": "erase", "phase": "move", "page": page, "pts": [nums([0.84, 0.30, 0.5])]])
        x.check(s.strokes.contains { $0.id == b.id }, "整笔擦：隐藏的图层上那笔不动")
        s.inkLayers[0].visible = true
        send(["type": "erase", "phase": "move", "page": page, "pts": [nums([0.84, 0.30, 0.5])]])
        x.check(!s.strokes.contains { $0.id == b.id }, "整笔擦：碰到就整笔删掉")

        // —— 纸上：平板框选不夹、缩放、擦除 ——
        let pads0 = Set(s.scratchPads.map(\.id))
        send(["type": "scratchAdd", "page": page, "nx": 0.5, "ny": 0.5])
        madePad = s.scratchPads.first { !pads0.contains($0.id) }?.id
        guard let padID = madePad, s.openPadID == padID else { x.check(false, "平板新建一张草稿纸并打开"); return }
        let c = line(100, 100, pad: padID, step: 10)
        s.scratchEdit("Draw", kind: .draw) { s.scratchStrokes.append(c) }
        send(["type": "lassoMove", "poly": nums([90, 90, 300, 90, 300, 110, 90, 110]), "dx": -5000.0, "dy": 0.0])
        x.check(span(c.id, in: s.scratchStrokes).map { near($0.lo, -4900) && near($0.hi - $0.lo, 90) } ?? false,
                "纸上框选挪远：画布不夹、形状不变")
        send(["type": "lassoScale", "poly": nums([-5000, 90, -4000, 90, -4000, 110, -5000, 110]),
              "ax": -4900.0, "ay": 100.0, "sx": 2.0, "sy": 2.0])
        x.check(span(c.id, in: s.scratchStrokes).map { near($0.hi - $0.lo, 180) && $0.w == 4 } ?? false, "纸上框选放大一倍：长度、线宽都翻倍")
        app.eraserMode = .partial
        send(["type": "erase", "phase": "move", "pts": [nums([-4810, 100, 0.5])]])
        send(["type": "erase", "phase": "end"])
        let left = s.scratchStrokes.filter { $0.padId == padID }
        x.check(left.count == 2 && !left.contains { $0.id == c.id }, "纸上局部擦：擦断成两段（\(left.count)）")

        send(["type": "scratchOpen", "index": -1])
        await x.removeInk(addedSince: had)
    }

    static func fullPage(_ x: SelfTestContext) async throws {
        let s = x.s
        let had = x.inkSnapshot()
        guard await x.goto(page: 60) else { throw SelfTestFailure("跳不到第 61 页") }
        let page = s.currentPageIndex
        // 这一页先写满 150 笔，再按平板节奏写 8 笔
        s.strokes.append(contentsOf: Fixtures.fullPageStrokes(page: page, layer: s.activeLayerID ?? InkLayer.defaultID))
        await x.waitInkPersisted()
        await x.sleep(1.0)
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        let points = await x.drawStrokes(count: 8)
        meter.stop()
        let c = Probe.take()
        let n = c.fullInkRenders, us = c.micros(.inkLayerRender)
        let na = c[.inkLayerAppend], ua = c.micros(.inkLayerAppend)
        x.metric("页上已有 150 笔，再写 8 笔（\(points) 个笔点）：收笔补画 \(na) 次共 \(ua / 1000)ms（每次 \(ua / max(1, na) / 1000)ms）；"
                 + "整页重画 \(n) 次共 \(us / 1000)ms")
        x.metric("主线程共忙 \(Int(meter.busy * 1000))ms、最长一拍 \(Int(meter.longest * 1000))ms；落库对账 \(c.micros(.persistInk) / 1000)ms、"
                 + "整页层刷新 \(c.micros(.inkRefresh) / 1000)ms")
        x.check(n == 0 && na >= 8, "写满字的页上收笔：只补画新的一笔（补画 \(na) 次），不整页重画（\(n) 次）")
        if let g = try x.rv().groups[page] {
            let want = s.visibleStrokesByPage(in: page...page)[page] ?? []
            x.check(g.ink.strokes == want, "整页层上的笔迹就是会话里这一页的（\(g.ink.strokes.count) / \(want.count) 笔）")
            x.check(g.ink.selfTestMatchesFullRender(), "补画了 8 笔之后，屏幕上的整页位图与整页重画一遍逐字节相同")
        } else {
            x.check(false, "这一页的图层组不在")
        }
        // 改窗口宽度（页框跟着变）：整页层按新尺寸重画、不走系统现画；接着写一笔照样只补画
        guard let win = x.c.window else { throw SelfTestFailure("窗口不在") }
        let frame0 = win.frame
        _ = Probe.take()
        win.setFrame(NSRect(x: frame0.minX, y: frame0.minY, width: frame0.width - 180, height: frame0.height), display: true)
        try x.rv().refitNow()
        await x.sleep(0.8)
        var r = Probe.take()
        if let g = try x.rv().groups[page] {
            x.check(r[.inkLayerDraw] == 0 && !g.ink.needsResize && g.ink.selfTestMatchesFullRender(),
                    "窗口改窄后：整页层按新尺寸重画成位图（走系统现画 \(r[.inkLayerDraw]) 次，应为 0），与整页重画逐字节相同")
        }
        _ = await x.drawStrokes(count: 1, row0: 12)
        await x.sleep(0.3)
        r = Probe.take()
        x.check(r[.inkLayerAppend] >= 1 && r.fullInkRenders == 0,
                "改宽度之后再写一笔：只补画（补画 \(r[.inkLayerAppend]) 次，整页重画 \(r.fullInkRenders) 次）")
        win.setFrame(frame0, display: true)
        try x.rv().refitNow()
        await x.sleep(0.5)
        await x.removeInk(addedSince: had)
    }

    struct ScrollRun {
        var counts: ProbeCounts
        var meter: MainBusyMeter
        /// 每一帧画完后数：视口里有笔迹、整页层却还是空的页（= 页出来了笔迹还没到）。
        var lateInkFrames: Int
    }

    /// 从 `from` 页顶连续往下滚 `frames` 帧，每帧滚视口高的 `step`（16ms 一帧 ≈ 触控板快速滑动）。
    /// `active`：当前台窗口（实化范围比视口多一屏）还是后台窗口（只实化看得见的页）。自测窗口本身不是前台窗口，这里直接设。
    static func scrollRun(_ x: SelfTestContext, from: Int, frames: Int, step: CGFloat, active: Bool) async throws -> ScrollRun {
        let rv = try x.rv()
        x.treatAsFrontWindow(active)
        defer { x.treatAsFrontWindow(false) }
        guard await x.goto(page: from) else { throw SelfTestFailure("跳不到第 \(from + 1) 页") }
        await x.sleep(1.0)   // 窗格刷新把「算不算前台窗口」交给阅读区 + 停手补渲 + 笔迹按页窗口装好
        guard rv.isActiveWindow == active else { throw SelfTestFailure("阅读区没跟上「算不算前台窗口」（应为 \(active)）") }
        _ = Probe.take()
        let meter = MainBusyMeter()
        meter.start()
        var late = 0
        for _ in 0..<frames {
            var o = rv.clipView.bounds.origin
            o.y += rv.clipView.bounds.height * step
            rv.scrollClip(to: o)
            await x.sleep(0.016)
            let vis = rv.clipView.bounds
            let lateNow = rv.groups.filter { i, g in
                !g.ink.strokes.isEmpty && g.ink.contents == nil && rv.pageFrame(i).intersects(vis)
            }
            if !lateNow.isEmpty {
                late += 1
                if late <= 4 {
                    for (i, g) in lateNow {
                        x.metric("    晚到：p\(i + 1) 笔迹 \(g.ink.strokes.count) 笔，后台出图中=\(g.ink.isRenderingInBackground)，"
                                 + "needsDisplay=\(g.ink.needsDisplay())，图层 \(Int(g.ink.bounds.width))×\(Int(g.ink.bounds.height))，"
                                 + "页框 y=\(Int(rv.pageFrame(i).minY))…\(Int(rv.pageFrame(i).maxY))，视口 y=\(Int(vis.minY))…\(Int(vis.maxY))")
                    }
                }
            }
        }
        meter.stop()
        return ScrollRun(counts: Probe.take(), meter: meter, lateInkFrames: late)
    }

    static func scrollInk(_ x: SelfTestContext) async throws {
        let s = x.s
        let had = x.inkSnapshot()
        let first = 120, pages = 20
        // 20 页各写满（每页 150 笔），一次加进会话 → 落库
        let layer = s.activeLayerID ?? InkLayer.defaultID
        let all = (first..<(first + pages)).flatMap { Fixtures.fullPageStrokes(page: $0, layer: layer) }
        s.strokes.append(contentsOf: all)
        let saved = await x.waitInkPersisted()
        x.check(saved, "\(pages) 页各写满（共 \(all.count) 笔）落库")
        let frames = 150, step: CGFloat = 0.12
        x.metric("滚 \(frames) 帧，每帧视口高的 \(Int(step * 100))%")
        func line(_ name: String, _ r: ScrollRun) -> String {
            let c = r.counts
            return "\(name)：建页 \(c[.realizeAdd])，主线程画笔迹 \(c.fullInkRenders) 次共 \(c.micros(.inkLayerRender) / 1000)ms；"
                + "主线程共忙 \(Int(r.meter.busy * 1000))ms、最长一拍 \(Int(r.meter.longest * 1000))ms；笔迹晚到 \(r.lateInkFrames) 帧"
                + "（按页装笔迹 \(c.micros(.inkWindow) / 1000)ms、整页层刷新 \(c.micros(.inkRefresh) / 1000)ms）"
        }
        // 前台窗口：新进来的页在视口外就建好了 → 后台画；滚到时应已画好
        let ink = try await scrollRun(x, from: first, frames: frames, step: step, active: true)
        let plain = try await scrollRun(x, from: 20, frames: frames, step: step, active: true)
        x.metric(line("前台窗口 · 写满字的页", ink))
        x.metric(line("前台窗口 · 没写字的页", plain))
        x.check(ink.counts.fullInkRenders == 0, "前台窗口滚动：新进来的页不在主线程画笔迹（画了 \(ink.counts.fullInkRenders) 次）")
        x.check(ink.lateInkFrames == 0, "前台窗口滚动：没有「页出来了笔迹还没到」的帧（\(ink.lateInkFrames) 帧）")
        // 后台窗口（跟着平板翻页的那种）：只实化看得见的页 → 进视口才建，照旧当场画，笔迹不晚到
        let bg = try await scrollRun(x, from: first, frames: frames, step: step, active: false)
        x.metric(line("后台窗口 · 写满字的页", bg))
        x.check(bg.lateInkFrames == 0, "后台窗口滚动：进视口才建的页当场画，笔迹不晚到（\(bg.lateInkFrames) 帧）")
        await x.removeInk(addedSince: had)
        _ = await x.goto(page: 0)
    }

    /// INK-PAGING §6 第 1 条（原写「用户实测 footprint 前 ~10 MB → 后 < 1 MB」）：一篇有 80 页写满笔迹的文档，
    /// 跳到远处再跳回中间——内存里只装着眼前这一段的笔迹（实化范围 ± `InkWindow.keep` 页），点数按 16 字节一个算的大小
    /// 只占整篇的一小部分，且不随整篇页数涨；装上的与库里那几页一致。整个进程的 footprint 波动太大，只记一笔不判。
    static func inkMemoryWindow(_ x: SelfTestContext) async throws {
        let s = x.s, had = x.inkSnapshot()
        let first = 40, pages = 80
        let layer = s.activeLayerID ?? InkLayer.defaultID
        let all = (first..<(first + pages)).flatMap { Fixtures.fullPageStrokes(page: $0, layer: layer) }
        s.strokes.append(contentsOf: all)
        x.check(await x.waitInkPersisted(), "\(pages) 页各写满（共 \(all.count) 笔）落库")
        s.inkUndo.reset()   // 撤销栈会钉住页不卸（设计如此）
        // 直接塞进会话的这几页不算「从库里装进来的」（淘汰只管 `inkLoadedPages`）；它们已经全部落库，登记成已装上 = 重开文档后读进来的样子
        s.inkLoadedPages.formUnion(first..<(first + pages))
        let foot0 = MemoryDiag.footprintBytes()
        func bytes(_ list: [InkStroke]) -> Int { list.reduce(0) { $0 + $1.points.count * 16 } }
        let totalBytes = bytes(all)
        guard await x.goto(page: x.pageCount - 1) else { throw SelfTestFailure("跳不到最后一页") }
        _ = await x.wait(4) { !s.strokes.contains { (first..<(first + pages)).contains($0.page) } }
        x.check(!s.strokes.contains { (first..<(first + pages)).contains($0.page) }, "跳到远处：那 \(pages) 页的笔迹都卸出了内存")
        let mid = first + pages / 2
        guard await x.goto(page: mid) else { throw SelfTestFailure("跳不回第 \(mid + 1) 页") }
        _ = await x.wait(5) { s.strokes.contains { $0.page == mid } }
        await x.sleep(0.6)
        let loaded = Set(s.strokes.map(\.page))
        let span = (loaded.min() ?? mid)...(loaded.max() ?? mid)
        let loadedBytes = bytes(s.strokes.filter { (first..<(first + pages)).contains($0.page) })
        x.metric("整篇 \(totalBytes / 1024) KB 笔迹点，装着 \(loadedBytes / 1024) KB（第 \(span.lowerBound + 1)～\(span.upperBound + 1) 页）；进程 footprint \(foot0 / 1_048_576) → \(MemoryDiag.footprintBytes() / 1_048_576) MB")
        x.check(loaded.contains(mid) && loaded.allSatisfy { abs($0 - mid) <= InkWindow.keep + 3 },
                "跳回中间：只装着眼前这一段（第 \(span.lowerBound + 1)～\(span.upperBound + 1) 页，窗口 ±\(InkWindow.keep) 页）")
        x.check(loadedBytes * 2 < totalBytes, "装着的笔迹点 \(loadedBytes / 1024) KB，不到整篇 \(totalBytes / 1024) KB 的一半")
        let lib = ((try? x.ws.store?.inkRows(documentId: x.docId, kind: InkStroke.noteKind)) ?? []).filter { loaded.contains($0.page) }
        x.check(Set(lib.map(\.id)) == Set(s.strokes.filter { loaded.contains($0.page) }.map(\.id.uuidString)), "装上的就是库里那几页的笔迹（\(lib.count) 笔）")
        await x.removeInk(addedSince: had)
        _ = await x.goto(page: 0)
    }

    /// 清理方案 P0-31：页刚实化时，「正在写」那层原来先按整页出一张图（`configureInkLayer` 当场画，之后才 `layoutLive` 缩到这一笔的外框）。
    /// 在一页还没实化的页上开始写一笔，再跳过去让它实化：那一页没有已落的笔迹，主线程上整页出图一次都不该有。
    static func liveOnNewPage(_ x: SelfTestContext) async throws {
        let s = x.s
        let had = x.inkSnapshot()
        let far = x.pageCount - 1
        s.jump(page: 0, frac: 0, kind: .toc)
        await x.sleep(0.6)
        x.app.inkBegin(in: s, page: far, color: .defaultInk, width: 2.5, type: .ballpoint, points: [InkPoint(0.4, 0.5, 0.5)])
        x.app.inkAppend((1..<20).map { InkPoint(0.4 + Double($0) * 0.01, 0.5, 0.5) }, in: s)
        _ = Probe.take()
        s.jump(page: far, frac: 0, kind: .toc)
        await x.sleep(0.8)
        let c = Probe.take()
        x.app.inkEnd(in: s)
        x.check(c[.realizeAdd] > 0, "跳过去实化了新页（\(c[.realizeAdd]) 页）")
        x.check(c[.inkLayerRender] == 0, "主线程上整页出图 \(c[.inkLayerRender]) 次（应为 0：正在写的那层只画这一笔的外框）")
        await x.removeInk(addedSince: had)
        s.jump(page: 0, frac: 0, kind: .toc)
        await x.sleep(0.4)
    }
}
#endif

#if DEBUG
/// 笔迹按页装载的端到端（`INK-PAGING-PLAN.md §6` 第 2、3 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 跳到远处一页再跳回来，那页的笔迹与库里一致、不缺不重；擦一笔 → 滚出装载范围 → 滚回 → 撤销，库里与擦之前一致。
@MainActor
enum InkPagingCases {
    static func inkPagingJump(_ x: SelfTestContext) async throws {
        let app = x.app, s = x.s
        let pinned0 = app.padSelectedSessionID, mode0 = app.eraserMode
        app.padSelectedSessionID = x.pdfTab.id
        let had = x.inkSnapshot()
        defer { app.padSelectedSessionID = pinned0; app.eraserMode = mode0 }
        guard await x.goto(page: 150) else { throw SelfTestFailure("跳不到第 151 页") }
        let page = s.currentPageIndex
        await x.drawStrokes(count: 3, row0: 3)
        await x.waitInkPersisted()
        func libraryPage() -> Set<String> {
            Set(((try? x.ws.store?.inkRows(documentId: x.docId, kind: InkStroke.noteKind)) ?? []).filter { $0.page == page }.map(\.id))
        }
        func sessionPage() -> [String] { s.strokes.filter { $0.page == page }.map(\.id.uuidString) }
        let lib0 = libraryPage()
        x.check(lib0.count >= 3, "前提：第 \(page + 1) 页库里有 \(lib0.count) 条")

        // 第 2 条：跳到远处（这一页被卸出内存）再跳回来。刚画的几笔在撤销栈里会钉住这一页不卸（设计如此），先清掉撤销栈
        s.inkUndo.reset()
        _ = await x.goto(page: 0)
        _ = await x.wait(3) { !s.strokes.contains { $0.page == page } }
        let evicted = !s.strokes.contains { $0.page == page }
        x.check(evicted, "跳到第 1 页：第 \(page + 1) 页的笔迹卸出了内存")
        _ = await x.goto(page: page)
        _ = await x.wait(5) { Set(sessionPage()) == lib0 }
        let ids = sessionPage()
        x.check(Set(ids) == lib0 && ids.count == Set(ids).count,
                "跳回来重新装上：第 \(page + 1) 页的笔迹与库里一致、不缺不重（\(ids.count) / \(lib0.count)）")

        // 第 3 条：擦一笔 → 滚远 → 滚回 → 撤销（擦的那一页被撤销栈钉住、滚远也不卸，撤销才对得上）
        guard let victim = s.strokes.first(where: { $0.page == page }), let p = victim.points.first else { throw SelfTestFailure("没有可擦的笔迹") }
        app.eraserMode = .stroke
        app.server.onMessage?(["type": "erase", "phase": "move", "page": page, "pts": [[NSNumber(value: p.x), NSNumber(value: p.y), 0.5]]])
        app.server.onMessage?(["type": "erase", "phase": "end"])
        await x.waitInkPersisted()
        x.check(!libraryPage().contains(victim.id.uuidString), "擦掉一笔：库里没了")
        _ = await x.goto(page: 0)
        await x.sleep(0.5)
        _ = await x.goto(page: page)
        _ = await x.wait(5) { s.strokes.contains { $0.page == page } }
        app.undoInk(in: s, redo: false)
        await x.waitInkPersisted()
        _ = await x.wait(3) { libraryPage() == lib0 }
        x.check(libraryPage() == lib0 && s.strokes.contains { $0.id == victim.id }, "滚远再滚回后撤销：那一笔回来了，库里与擦之前一致")
        await x.removeInk(addedSince: had)
        _ = await x.goto(page: 0)
    }
}
#endif

#if DEBUG
/// 画板模式的页边宽开文档即对（`INK-PAGING-PLAN.md §6` 第 5 条，原写「待用户实测」）：笔迹按页装载后内存里只有眼前几页，
/// 页边要多宽（笔迹伸到页外多少）由第一批装载时按库里全篇的 x 范围（`inkXExtent`）算好，不用滚到那页。
@MainActor
enum InkMarginCases {
    static func inkMarginOnOpen(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let s = x.s, had = x.inkSnapshot()
        guard await x.goto(page: 170) else { throw SelfTestFailure("跳不到第 171 页") }
        // 一笔从页右边伸出去，最远到页外 0.315 页宽（画板模式写在页边上的那种）
        var st = InkStroke(page: s.currentPageIndex, color: .defaultInk, width: 2, type: .ballpoint,
                           points: (0..<10).map { InkPoint(1.0 + Double($0) * 0.035, 0.5, 0.5) }, layerId: s.activeLayerID ?? InkLayer.defaultID)
        st.id = UUID()
        s.strokes.append(st)
        await x.waitInkPersisted()
        _ = await x.goto(page: 0)
        x.pdfTab.saveProgress(why: "自测")
        defer { Task { @MainActor in await x.removeInk(addedSince: had) } }

        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        let s2 = c.tabs.tab.session
        c.tabs.tab.select(x.docId)
        _ = await x.wait(5) { !s2.inkLoadedPages.isEmpty }
        x.check(!s2.inkLoadedPages.contains(170) && !s2.strokes.contains { $0.id == st.id },
                "新开的标签停在前面：第 171 页的笔迹还没装进内存")
        let want = Double(st.points.map(\.x).max() ?? 1) - 1
        x.check(abs(s2.inkOverflow() - want) < 0.005,
                "页边宽开文档就对：伸出页外 \(String(format: "%.3f", s2.inkOverflow()))（应为 \(String(format: "%.3f", want))）")
    }
}
#endif

