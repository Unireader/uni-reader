#if DEBUG
import AppKit
import UniCore
import UniStore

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
        let app = x.app, s = x.s, server = app.server, before = s.strokes, pinned = app.padSelectedSessionID, clipboard = InkClipboard.board
        InkClipboard.board = .withUniqueName()   // 不碰用户的剪贴板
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
            InkClipboard.board = clipboard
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
        await lassoAndNotes(x, n: n25 + 2)
        await scratch(x)
        try await boardAndNote(x)
        _ = await x.wait(20) { server.clientCount == 0 || FileManager.default.fileExists(atPath: dir + "/done") }
    }

    /// 第 26 页上框选着挪、复制、粘贴、剪切；批注与书签两头互通。`n` = 这一页此刻有几笔。
    private static func lassoAndNotes(_ x: SelfTestContext, n: Int) async {
        let s = x.s, notes = s.textNotes, highlights = s.highlights, bookmarks = s.bookmarks
        defer { s.textNotes = notes; s.highlights = highlights; s.bookmarks = bookmarks }
        func on25() -> [InkStroke] { s.strokes.filter { $0.page == 25 } }
        func top(_ st: InkStroke?) -> Float { st?.points.map(\.y).min() ?? 0 }
        x.check(await x.wait(20) { on25().count == n && top(on25().last) > 0.78 }, "iOS 框选连挪两次：只有圈中的那一笔动了、动了两次（顶在 \(top(on25().last))）")
        x.check(await x.wait(15) { on25().count == n + 1 }, "复制再粘贴：多出一笔")
        x.check(await x.wait(15) { on25().count == n }, "剪切：少一笔")
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.02)
        let note = TextNote(page: 25, anchor: rect, quote: "原文", text: "自测批注", rects: [rect])
        s.textNotes.append(note)
        s.highlights.append(Highlight(page: 25, anchor: rect, quote: "", rects: [rect], color: Highlight.palette[0].color))
        x.check(await x.wait(15) { s.textNotes.first { $0.id == note.id }?.text == "iOS 改过" }, "iOS 上改了批注的字，Mac 收到")
        x.check(await x.wait(15) { s.bookmarks.contains { $0.title == "自测书签" && $0.page == 25 } }, "iOS 上加的书签到了")
        x.check(s.textNotes.first { $0.id == note.id }?.quote == "原文", "没上线的字段（引用原文）没被冲掉")
        await x.sleep(1)   // 对面还要看一眼书签在不在，别马上清掉
    }

    /// 书上的草稿纸：iOS 新建、写、擦、撤销、框选、改纸样、收起。
    private static func scratch(_ x: SelfTestContext) async {
        let s = x.s
        guard await x.wait(15, { s.openPadID != nil }), let pad = s.openPadID else { x.check(false, "iOS 新建草稿纸：Mac 上没开出来"); return }
        defer { s.removeScratchPad(id: pad) }
        func strokes() -> [InkStroke] { s.strokes(pad: pad) }
        x.check(await x.wait(15) { strokes().count == 2 }, "纸上写的两笔到了")
        x.check(await x.wait(15) { strokes().count == 1 }, "擦掉一笔")
        x.check(await x.wait(15) { strokes().count == 2 }, "撤销：回来了")
        let left = strokes().last?.points.first?.x ?? 0
        x.check(await x.wait(15) { (strokes().last?.points.first?.x ?? 0) > left + 20 }, "纸上框选挪动")
        x.check(await x.wait(15) { s.scratchPads.first { $0.id == pad }?.pattern == .grid }, "改底纹")
        x.check(await x.wait(15) { s.openPadID == nil }, "收起")
    }

    /// 分页画板：iOS 新建、写、两边一起滚、拉到底加页、看得到 Mac 放的图；同一个标签换成笔记，iOS 跟着显示。
    private static func boardAndNote(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let app = x.app, initial = Set(delegate.readerWindowControllers.map(ObjectIdentifier.init))
        defer {
            for c in delegate.readerWindowControllers where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            x.c.tabs.focusWindow()
        }
        guard await x.wait(15, { app.padSession?.boardPages.count == 3 }), let b = app.padSession, let id = b.openPadID else {
            throw SelfTestFailure("iOS 新建分页画板：Mac 上没开出来")
        }
        x.check(await x.wait(15) { b.strokes(pad: id).count == 1 }, "画板上写的一笔到了")
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:])
        if let img = png.flatMap({ ImageAssets.prepare($0) }) {
            b.boardImages.append(BoardImage(image: try x.ws.storeImage(img).sha256, rect: CGRect(x: -100, y: 500, width: 200, height: 200)))
        }
        await x.sleep(0.8)
        b.boardScrollAnchor = (2, 0)
        app.broadcastBoardScroll(b)   // → iOS 跟到第 3 页，再自己滑回第 1 页
        x.check(await x.wait(15) { b.boardScrollAnchor?.page == 0 }, "iOS 滑回第 1 页，Mac 跟过去（第 \((b.boardScrollAnchor?.page ?? -1) + 1) 页）")
        x.check(await x.wait(15) { b.boardPages.count == 4 }, "iOS 拉到底：加了一页")
        await x.sleep(0.8)

        guard let tab = delegate.readerWindowControllers.first(where: { $0.tabs.tab.session === b })?.tabs.tab else { throw SelfTestFailure("找不到画板的标签") }
        let ref = try x.ws.createNote(named: "自测输入板笔记", text: "# 标题\n第一版", in: NoteRoot.workspaceID, folder: "")
        defer { if let u = x.ws.noteURL(ref) { try? FileManager.default.removeItem(at: u) } }
        tab.openMarkdown(ref)
        await x.sleep(2)
        try x.ws.saveNoteBody(ref, text: "# 标题\n第二版")
        await x.sleep(2)
        app.selectPadDoc(x.pdfTab.id.uuidString)   // → iOS 回到书页
    }
}
#endif
