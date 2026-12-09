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
        var page: [Sig] = [], scratch: [Sig] = []
        var pageFull = 0, pageAppend = 0, scratchFull = 0, scratchAppend = 0
        func receive(_ d: [String: Any]) {
            let list = ((d["list"] as? [[String: Any]]) ?? []).compactMap(Sig.init(dict:))
            switch d["type"] as? String {
            case "strokes": page = list; pageFull += 1
            case "strokesAppend": page += list; pageAppend += 1
            case "scratchStrokes": scratch = list.map { var s = $0; s.page = 0; return s }; scratchFull += 1
            case "scratchStrokesAppend": scratch += list.map { var s = $0; s.page = 0; return s }; scratchAppend += 1
            default: break
            }
        }
        func counts() -> (Int, Int, Int, Int) { (pageFull, pageAppend, scratchFull, scratchAppend) }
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
        /// 做一步，等镜像对上，核对并记下这一步发了几份全量 / 几帧追加。
        func step(_ what: String, scratch: Bool = false, _ action: () -> Void) async {
            let before = pad.counts()
            action()
            let want = scratch ? expectScratch : expectPage
            let ok = await x.wait(3) { (scratch ? pad.scratch : pad.page) == want() }
            await x.sleep(0.6)   // 节流 / 抬笔补发都落地之后再数
            let c = pad.counts()
            x.check(ok && (scratch ? pad.scratch : pad.page) == want(),
                    "\(what)：平板手上那份与 Mac 一致（平板 \((scratch ? pad.scratch : pad.page).count) 条，Mac \(want().count) 条）")
            x.metric(scratch ? "\(what)：草稿纸全量 \(c.2 - before.2) 份、追加 \(c.3 - before.3) 帧"
                             : "\(what)：页内全量 \(c.0 - before.0) 份、追加 \(c.1 - before.1) 帧")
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
        app.broadcastScratchStrokes()
        x.check(pad.page == expectPage(), "接入时的全量：平板手上那份与 Mac 一致（\(pad.page.count) 条）")

        // —— 页内笔迹 ——
        await step("平板写一笔") { write(0.30) }
        await step("再写一笔") { write(0.34) }
        await step("擦掉第一笔中间一段") {
            send(["type": "erase", "phase": "move", "page": page, "pts": pts([(0.38, 0.30), (0.40, 0.30)])])
        }
        await step("框选第二笔挪一下") {
            send(["type": "lassoMove", "page": page, "x0": 0.15, "y0": 0.33, "x1": 0.65, "y1": 0.35, "dx": 0.0, "dy": 0.05])
        }
        await step("撤销") { send(["type": "undo"]) }
        await step("关掉第一个图层") { send(["type": "layerVisible", "index": 0, "visible": false]) }
        await step("再打开") { send(["type": "layerVisible", "index": 0, "visible": true]) }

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
        await step("关掉草稿纸", scratch: true) { send(["type": "scratchOpen", "index": -1]) }

        app.server.recorder = nil
        await x.removeInk(addedSince: inkBefore)
    }
}
#endif
