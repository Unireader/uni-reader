#if DEBUG
import AppKit
import UniCore

/// 平板镜像（清理方案 66.8 的前置测试）：平板手上的页内笔迹 / 草稿纸笔迹全靠 Mac 发的全量（`strokes` / `scratchStrokes`）
/// 与追加（`…Append`）拼出来，原来没有任何测试看得到「发给平板的是什么」。这里录下每一帧，按平板的规矩拼出它手上那份，
/// 每做一步（经平板上行的同一个入口 `server.onMessage`）核对与 Mac 一致，并记下每步发了几份全量 / 几帧追加。
@MainActor
enum PadMirrorCases {

    /// 一条笔迹在镜像里的样子（页、点数、首点；比顺序）。
    struct Sig: Equatable, CustomStringConvertible {
        var page: Int, n: Int, x: Int, y: Int
        var description: String { "p\(page)·\(n)点@\(x),\(y)" }
        init(page: Int, points: [InkPoint]) {
            self.page = page; n = points.count
            x = Int(((points.first?.x ?? 0) * 10000).rounded()); y = Int(((points.first?.y ?? 0) * 10000).rounded())
        }
        init?(dict d: [String: Any]) {
            guard let pts = d["pts"] as? [[Any]] else { return nil }
            func num(_ v: Any?) -> Double {
                if let f = v as? Float { return Double(f) }
                if let x = v as? Double { return x }
                return (v as? NSNumber)?.doubleValue ?? 0
            }
            page = (d["page"] as? Int) ?? 0; n = pts.count
            x = Int((num(pts.first?.first) * 10000).rounded()); y = Int((num(pts.first?.dropFirst().first) * 10000).rounded())
        }
    }

    /// 平板那一侧：按收到的帧拼出手上那份。
    final class Pad {
        var page: [Sig] = [], scratch: [Sig] = [], notes: [String] = []
        var pageFull = 0, pageAppend = 0, scratchFull = 0, scratchAppend = 0, notesFull = 0
        func receive(_ d: [String: Any]) {
            let list = ((d["list"] as? [[String: Any]]) ?? []).compactMap(Sig.init(dict:))
            switch d["type"] as? String {
            case "strokes": page = list; pageFull += 1
            case "strokesAppend": page += list; pageAppend += 1
            case "scratchStrokes": scratch = list.map { var s = $0; s.page = 0; return s }; scratchFull += 1
            case "scratchStrokesAppend": scratch += list.map { var s = $0; s.page = 0; return s }; scratchAppend += 1
            case "notes": notes = ((d["list"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }; notesFull += 1
            default: break
            }
        }
        func counts() -> (Int, Int, Int, Int, Int) { (pageFull, pageAppend, scratchFull, scratchAppend, notesFull) }
    }

    static func padMirror(_ x: SelfTestContext) async throws {
        let app = x.app, tab = x.pdfTab, s = tab.session
        if tab.docID != x.docId { tab.select(x.docId) }
        let pinned0 = app.padSelectedSessionID
        let inkBefore = x.inkSnapshot()
        let pad = Pad()
        app.padSelectedSessionID = tab.id
        app.server.recorder = { pad.receive($0) }
        var madePad: UUID?
        defer {
            app.server.recorder = nil
            app.padSelectedSessionID = pinned0
            if s.openPadID != nil { s.openPadID = nil }
            if let id = madePad {
                s.scratchStrokes.removeAll { $0.padId == id }
                s.scratchPads.removeAll { $0.id == id }
            }
            if s.inkLayers.indices.contains(0), !s.inkLayers[0].visible { s.inkLayers[0].visible = true }
        }
        func send(_ o: [String: Any]) { app.server.onMessage?(o) }
        func pts(_ p: [(Double, Double)]) -> [[NSNumber]] { p.map { [NSNumber(value: $0.0), NSNumber(value: $0.1), 0.5] } }
        let page = s.currentPageIndex
        let pen: [String: Any] = ["color": "rgba(20,20,20,1)", "w": 3, "t": "ballpoint"]

        let expectPage = { s.strokes.filter { s.visibleLayerIDs.contains($0.layerId) }.map { Sig(page: $0.page, points: $0.points) } }
        let expectScratch = { (s.openPadID.map { s.strokes(pad: $0) } ?? []).map { Sig(page: 0, points: $0.points) } }
        let expectNotes = { s.textNotes.map(\.id.uuidString) }
        /// 做一步，等镜像对上，核对并记下这一步发了几份全量 / 几帧追加；给了 `frames` 就核对帧数
        /// （页内：全量, 追加, 笔记；草稿纸：全量, 追加）——同一处改动发两遍（直接发 + 订阅又发）在这里现形。
        func step(_ what: String, scratch: Bool = false, frames: [Int]? = nil, _ action: () -> Void) async {
            let before = pad.counts()
            action()
            let want = scratch ? expectScratch : expectPage
            let ok = await x.wait(3) { (scratch ? pad.scratch : pad.page) == want() && pad.notes == expectNotes() }
            await x.sleep(0.6)   // 节流 / 抬笔补发都落地之后再数
            let c = pad.counts()
            x.check(ok && (scratch ? pad.scratch : pad.page) == want() && pad.notes == expectNotes(),
                    "\(what)：平板手上那份与 Mac 一致（平板 \((scratch ? pad.scratch : pad.page).count) 条、笔记 \(pad.notes.count) 条，Mac \(want().count) 条、笔记 \(expectNotes().count) 条）")
            let got = scratch ? [c.2 - before.2, c.3 - before.3] : [c.0 - before.0, c.1 - before.1, c.4 - before.4]
            let label = scratch ? "草稿纸全量 \(got[0]) 份、追加 \(got[1]) 帧" : "页内全量 \(got[0]) 份、追加 \(got[1]) 帧、笔记 \(got[2]) 份"
            if let frames { x.check(got == frames, "\(what)：\(label)（应为 \(frames.map(String.init).joined(separator: " / "))）") }
            else { x.metric("\(what)：\(label)") }
        }
        func write(_ y: Double, scratch: Bool = false) {
            let line: [(Double, Double)] = scratch ? (0..<20).map { (100 + Double($0) * 10, y) }
                                                   : (0..<20).map { (0.2 + Double($0) * 0.02, y) }
            send(["type": "ink", "phase": "begin", "page": page, "pen": pen, "pts": pts([line[0]])])
            for p in line.dropFirst() { send(["type": "ink", "phase": "move", "pts": pts([p])]) }
            send(["type": "ink", "phase": "end"])
        }

        // 接入：一份全量
        app.broadcastStrokes()
        app.broadcastNotes()
        app.broadcastScratchStrokes()
        x.check(pad.page == expectPage(), "接入时的全量：平板手上那份与 Mac 一致（\(pad.page.count) 条）")

        // —— 页内笔迹 ——
        await step("平板写一笔", frames: [0, 1, 0]) { write(0.30) }
        await step("再写一笔", frames: [0, 1, 0]) { write(0.34) }
        await step("擦掉第一笔中间一段", frames: [1, 0, 0]) {
            send(["type": "erase", "phase": "move", "page": page, "pts": pts([(0.38, 0.30), (0.40, 0.30)])])
        }
        await step("擦空白处（没擦到）", frames: [0, 0, 0]) {
            send(["type": "erase", "phase": "move", "page": page, "pts": pts([(0.9, 0.9), (0.91, 0.9)])])
        }
        // 平板发起的编辑：笔迹、笔记两份各回一份（平板等两份都到才清预览），随后的订阅不再发第二遍
        await step("框选第二笔挪一下", frames: [1, 0, 1]) {
            send(["type": "lassoMove", "page": page, "x0": 0.15, "y0": 0.33, "x1": 0.65, "y1": 0.35, "dx": 0.0, "dy": 0.05])
        }
        await step("框选空白处挪一下（零命中也回一份）", frames: [1, 0, 1]) {
            send(["type": "lassoMove", "page": page, "x0": 0.85, "y0": 0.85, "x1": 0.95, "y1": 0.95, "dx": 0.0, "dy": 0.02])
        }
        await step("撤销", frames: [1, 0, 1]) { send(["type": "undo"]) }
        await step("关掉第一个图层") { send(["type": "layerVisible", "index": 0, "visible": false]) }
        await step("再打开") { send(["type": "layerVisible", "index": 0, "visible": true]) }
        // Mac 这边改的：订阅发，只发变了的那份
        var madeNote: UUID?
        await step("Mac 本机加一条文字笔记", frames: [0, 0, 1]) {
            let n = TextNote(page: page, anchor: CGRect(x: 0.7, y: 0.2, width: 0, height: 0), quote: "", text: "自测", rects: [])
            madeNote = n.id
            s.textNotes.append(n)
        }
        await step("Mac 本机删掉它", frames: [0, 0, 1]) { s.textNotes.removeAll { $0.id == madeNote } }
        await step("Mac 本机写一笔", frames: [0, 1, 0]) {
            app.inkBegin(in: s, page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: [InkPoint(0.2, 0.5, 0.5)])
            app.inkAppend((1..<20).map { InkPoint(0.2 + Double($0) * 0.02, 0.5, 0.5) }, in: s)
            app.inkEnd(in: s)
        }

        // —— 草稿纸 ——
        let pads0 = Set(s.scratchPads.map(\.id))
        send(["type": "scratchAdd", "page": page, "nx": 0.5, "ny": 0.5])
        madePad = s.scratchPads.first { !pads0.contains($0.id) }?.id
        x.check(madePad != nil && s.openPadID == madePad, "平板新建一张草稿纸并打开")
        await step("纸上写一笔", scratch: true) { write(200, scratch: true) }
        await step("纸上再写一笔", scratch: true) { write(240, scratch: true) }
        await step("纸上擦一段", scratch: true) {
            send(["type": "erase", "phase": "move", "pts": pts([(180, 200), (200, 200)])])
            send(["type": "erase", "phase": "end"])
        }
        await step("纸上撤销", scratch: true) { send(["type": "undo"]) }
        // 平板擦除手势（`PadEraseGesture`，清理方案 66.9）：擦着的时候平板只信本地，全量欠着、抬笔补一份
        await step("纸上再写三笔", scratch: true) { write(300, scratch: true); write(340, scratch: true); write(380, scratch: true) }
        var c0 = pad.counts()
        send(["type": "erase", "phase": "move", "pts": pts([(150, 300), (160, 300)])])
        await x.sleep(0.05)
        send(["type": "erase", "phase": "move", "pts": pts([(150, 340), (160, 340)])])
        await x.sleep(0.35)   // 比节流的 0.2s 长、比「停了当抬笔」的 0.5s 短
        x.check(pad.counts().2 == c0.2, "纸上连擦两批、还没抬笔：不发全量（\(pad.counts().2 - c0.2) 份）")
        x.check(s.openPadID.map { s.strokes(pad: $0).count } != pad.scratch.count, "这时 Mac 已经擦了、平板那份还是擦之前的（平板自己本地擦）")
        send(["type": "erase", "phase": "end"])
        var ok = await x.wait(2) { pad.scratch == expectScratch() }
        x.check(ok && pad.counts().2 - c0.2 == 1, "抬笔：补一份全量（\(pad.counts().2 - c0.2) 份），平板那份与 Mac 一致")
        c0 = pad.counts()
        send(["type": "erase", "phase": "move", "pts": pts([(150, 380), (160, 380)])])
        await x.sleep(0.25)
        x.check(pad.counts().2 == c0.2, "又擦一批、没发抬笔：先不发")
        ok = await x.wait(2) { pad.scratch == expectScratch() }
        x.check(ok && pad.counts().2 - c0.2 == 1, "擦除点停了 0.5s：当它抬笔了，补一份（\(pad.counts().2 - c0.2) 份）")
        await step("关掉草稿纸", scratch: true) { send(["type": "scratchOpen", "index": -1]) }

        app.server.recorder = nil
        await x.removeInk(addedSince: inkBefore)
    }

    /// 平板上的习题（模式2，`PROTOCOL.md §4.9`）：平板开一组、翻题、作答、重做，Mac 那份题组跟着变；Mac 这边翻题、库里变了，
    /// 平板收到对应的帧。每一步核对发了几份全量（`exDeck`）/ 几条翻题（`exIndex`）——一次操作只推一份（清理方案 T13）。
    static func padExercise(_ x: SelfTestContext) async throws {
        let app = x.app
        let pinned0 = app.padSelectedSessionID
        var frames: [[String: Any]] = []
        app.padSelectedSessionID = x.pdfTab.id
        app.server.recorder = { frames.append($0) }
        let drafts = (0..<3).map { i in
            ExerciseDraft(page: 20 + i, seq: i, kind: .single, number: "P\(i + 1)", section: "平板自测",
                          payload: ExercisePayload(stem: "平板自测题 \(i + 1)",
                                                   options: [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")],
                                                   answer: ["A"], answerSource: "book"))
        }
        let writes = try x.ws.importExercises(documentId: x.docId, drafts, source: "selftest-pad")
        let ids = writes.map(\.id)
        defer {
            app.server.recorder = nil
            app.server.onMessage?(["type": "exOpen", "scope": ""])
            app.padSelectedSessionID = pinned0
            try? x.ws.trashExercises(ids: ids)
        }
        func send(_ o: [String: Any]) { app.server.onMessage?(o) }
        func count(_ type: String) -> Int { frames.filter { $0["type"] as? String == type }.count }
        /// 做一步，等落定，数这一步发了几份 `exDeck`、几条 `exIndex`。
        func step(_ what: String, deck want: Int, index wantIndex: Int? = nil, _ action: () throws -> Void) async rethrows {
            // 先让之前写库排着的「题组 0.3 秒里刷一次」落完，免得算到这一步头上（前面跑过别的写习题的用例时偶尔撞上）
            await x.sleep(0.35)
            let d0 = count("exDeck"), i0 = count("exIndex")
            try action()
            await x.sleep(0.5)   // 推送排在下一拍；库变了题组 0.3 秒里刷一次
            let d = count("exDeck") - d0, i = count("exIndex") - i0
            x.check(d == want && (wantIndex.map { $0 == i } ?? true),
                    "\(what)：全量 \(d) 份（应为 \(want)）、翻题 \(i) 条" + (wantIndex.map { "（应为 \($0)）" } ?? ""))
        }
        let scope = ExerciseScope.document(x.docId)
        await step("平板开这本书的习题", deck: 1) { send(["type": "exOpen", "scope": scope.key]) }
        let deck = ExerciseDeck.shared(scope: scope, workspace: x.ws)
        let last = frames.last { $0["type"] as? String == "exDeck" }
        let listed = (last?["list"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
        x.check(Set(ids).isSubset(of: Set(listed)), "全量里有刚导入的 3 道（\(listed.count) 道）")
        guard let i1 = deck.items.firstIndex(where: { $0.id == ids[0] }) else { x.check(false, "题组里找不到刚导入的题"); return }
        await step("平板翻到第二道自测题", deck: 0, index: 1) { send(["type": "exIndex", "scope": scope.key, "index": i1 + 1]) }
        x.check(deck.index == i1 + 1, "Mac 那份跟着翻（\(deck.index)，应为 \(i1 + 1)）")
        await step("Mac 这边翻回第一道", deck: 0, index: 1) { deck.go(to: i1) }
        await step("平板交卷（选 A）", deck: 1) {
            send(["type": "exAct", "scope": scope.key, "act": 0, "id": ids[1], "arg": "A", "num": 1200])
        }
        x.check(deck.items.first { $0.id == ids[1] }.flatMap { deck.answer(for: $0)?.correct } == true, "Mac 那份记下这道答对了")
        await step("平板重做这道、从第一道自测题练起（两步并成一次）", deck: 1) {
            send(["type": "exAct", "scope": scope.key, "act": 3, "ids": [ids[1]], "num": i1])
        }
        x.check(deck.index == i1 && deck.items.first { $0.id == ids[1] }.flatMap { deck.answer(for: $0) } == nil,
                "重做之后停在第一道自测题、那道的作答不显示了")
        await step("Mac 收藏一道（库变了，平板那份重发）", deck: 1) { x.ws.setExerciseStarred(id: ids[2], true) }
        let starred = (frames.last { $0["type"] as? String == "exDeck" }?["list"] as? [[String: Any]])?
            .first { $0["id"] as? String == ids[2] }?["flags"] as? Int
        x.check(starred.map { $0 & 1 == 1 } ?? false, "重发的全量里那道带上收藏")
    }

    /// 平板模式2 的筛选与「到原页」（`EXERCISE-PLAN.md` 清单 26、43、92，原写「待用户实测」；平板上真显示那一半是 D）：
    /// Mac 按下「只看没做过」→ 下发的全量带这个筛选、列表就是 Mac 那份；平板关掉筛选 → Mac 的开关一起关；
    /// 平板开筛选 → Mac 跟着开、两边同一份；平板点「到 PDF 原页」→ Mac 打开那篇停在那一页、平板锁到那个标签。
    static func padExerciseMode2(_ x: SelfTestContext) async throws {
        let app = x.app, pinned0 = app.padSelectedSessionID
        var frames: [[String: Any]] = []
        app.padSelectedSessionID = x.pdfTab.id
        app.server.recorder = { frames.append($0) }
        let drafts = (0..<3).map { i in
            ExerciseDraft(page: 40 + i, seq: i, kind: .single, number: "M\(i + 1)", section: "平板模式2自测",
                          payload: ExercisePayload(stem: "模式2 题 \(i + 1)", options: [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")],
                                                   answer: ["A"], answerSource: "book"))
        }
        let ids = try x.ws.importExercises(documentId: x.docId, drafts, source: "selftest-pad2").map(\.id)
        let initial = Set((AppDelegate.shared?.readerWindowControllers ?? []).map(ObjectIdentifier.init))
        let scope = ExerciseScope.document(x.docId)
        let deck = ExerciseDeck.shared(scope: scope, workspace: x.ws)
        defer {
            deck.setFilter(.all)
            app.server.recorder = nil
            app.server.onMessage?(["type": "exOpen", "scope": ""])
            app.padSelectedSessionID = pinned0
            try? x.ws.trashExercises(ids: ids)
            for c in AppDelegate.shared?.readerWindowControllers ?? [] where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            if x.c.tabs.tab.docID != x.docId { x.c.tabs.tab.select(x.docId) }
            x.c.tabs.focusWindow()
        }
        func send(_ o: [String: Any]) { app.server.onMessage?(o) }
        func lastDeck() -> [String: Any]? { frames.last { $0["type"] as? String == "exDeck" && $0["scope"] as? String == scope.key } }
        func listed() -> [String] { (lastDeck()?["list"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? [] }
        func settle() async { await x.sleep(0.5) }

        send(["type": "exOpen", "scope": scope.key])
        await settle()
        deck.setFilter(.all)
        await settle()
        guard let k = deck.items.firstIndex(where: { $0.id == ids[0] }) else { throw SelfTestFailure("题组里没有刚导入的题") }
        deck.go(to: k)
        _ = try deck.submit(["A"], elapsedMs: 300, id: ids[0], by: .mac)   // 做掉一道：「只看没做过」时它不在
        await settle()

        // 43：Mac 按下「只看没做过」→ 平板拿到同一份
        deck.setFilter(.unanswered)
        await settle()
        x.check(lastDeck()?["filter"] as? Int == ExerciseFilter.unanswered.rawValue, "Mac 按下「只看没做过」：下发的全量带这个筛选")
        x.check(listed() == deck.items.map(\.id) && !listed().contains(ids[0]), "下发的列表就是 Mac 那份（做过的那道不在）")
        // 43：平板关掉筛选 → Mac 的开关一起关
        send(["type": "exAct", "scope": scope.key, "act": 4, "num": ExerciseFilter.all.rawValue])
        await settle()
        x.check(deck.filter == .all && listed().contains(ids[0]), "平板关掉筛选：Mac 的开关一起关、两边又是全部")
        // 92：平板开筛选 → Mac 跟着开
        send(["type": "exAct", "scope": scope.key, "act": 4, "num": ExerciseFilter.unanswered.rawValue])
        await settle()
        x.check(deck.filter == .unanswered && lastDeck()?["filter"] as? Int == ExerciseFilter.unanswered.rawValue && listed() == deck.items.map(\.id),
                "平板开「只看没做过」：Mac 顶栏跟着开、两边同一份")
        deck.setFilter(.all)
        await settle()

        // 26：平板点「到 PDF 原页」
        send(["type": "exAct", "scope": scope.key, "act": 5, "id": ids[2]])
        let page = 42   // 草稿里的页码 0 起（`ExerciseDraft.page`）
        _ = await x.wait(4) { x.ws.readers.all.contains { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == page } }
        let shown = x.ws.readers.all.first { $0.tabs.tab.docID == x.docId && $0.tabs.tab.session.currentPageIndex == page }
        x.check(shown != nil, "平板点「到 PDF 原页」：Mac 打开那篇、停在第 \(page + 1) 页")
        x.check(shown.map { app.padSelectedSessionID == $0.tabs.tab.session.id } == true, "平板锁到那个标签")
    }
}
#endif
