import Foundation
import PDFKit
import Combine
import UniCore

/// 撤销 / 重做：页内笔迹 + 文字注解 / 草稿纸笔迹（清理方案 T18 / AS C 从 AppModel 拆出）。
extension AppModel {
    // MARK: - 撤销 / 重做（页内笔迹 + 文字注解 / 草稿纸笔迹）

    /// 撤销或重做一步**页内**编辑。落库、平板镜像、页边软边界都跟着数组的订阅走。
    func undoInk(in s: DocSession, redo: Bool) {
        s.applyInkUndo(redo: redo)
    }

    /// 撤销或重做一步**草稿纸**编辑（同上，镜像走草稿纸那条）。
    func undoScratch(in s: DocSession, redo: Bool) {
        guard s.applyScratchUndo(redo: redo) else { return }
        if s.id == padScratchSession?.id { broadcastScratchStrokes() }
    }

    /// 把平板当前会话**内存里的笔迹**（= Mac 当前装载窗口，`InkWindow`；不保证全篇，PROTOCOL.md §4.2）
    /// 推给平板（平板据此显示 + 刷新/重连后恢复）。窗口随滚动长了/变了，`DocTabModel.applyInkBatch` 再整替一次。
    /// 平板本地不落库、只即时回显正在写的这一笔；已成形/已存的笔迹以 Mac 为唯一真源，靠这里回传。
    func broadcastStrokes() {
        guard server.hasClients, let s = padSession else { padStrokesSent = nil; return }
        let t0 = CFAbsoluteTimeGetCurrent()
        let visible = padVisibleStrokes(s)
        let list = InkWire.dicts(visible, withPage: true)
        server.broadcast(["type": "strokes", "list": list])
        padStrokesSent = MirrorSent(session: s.id, value: visible)
        // 全量镜像的建帧成本（`DiagLog.pad`，默认关）：擦除时每收一批点就走一遍这里，
        // 每个点都要装箱成 `[NSNumber]`——这是「已知 Bug」里那条尾巴的现场读数。
        DiagLog.pad("全量镜像 \(list.count)条：建 \(DiagLog.ms(CFAbsoluteTimeGetCurrent() - t0))")
    }

    private func padVisibleStrokes(_ s: DocSession) -> [InkStroke] {
        let vis = s.visibleLayerIDs
        return s.strokes.filter { vis.contains($0.layerId) }
    }

    /// 平板跟随的会话里页内笔迹 / 图层 / 文字笔记 / 类型 / 高亮变了（`DocTabModel` 的订阅；别的会话的变化不理）：
    /// 和平板手上那份比——一样不发；原有的一条没动、只在末尾多了几条 → 只发新增的（`strokesAppend`）；否则发全量。
    /// 🔴 镜像只由这里驱动（清理方案 66.8）：改笔迹 / 笔记的地方一律不直接发；平板自己发起的编辑要「回一份」的走
    /// `replyPadMirror`，服务刚起 / 新平板 / 换文档 / 发送队列作废这些要全发的直接调 `broadcastStrokes` / `broadcastNotes`。
    /// 同一拍里几条订阅各调一次也没关系：第二次比出来一样就不发。
    ///
    /// 追加帧为什么非有不可：全量的体积是全文档可见图层的所有点（`pt3` 12 字节 → 一页密字 ≈ 720KB），每写一笔都发全量
    /// 「写第 N 笔」的开销就正比于 N，整篇 **O(n²)**，大帧还会在 WS 上把后面几十字节的控制帧（`radial` / `pressRing` /
    /// `inkCancel`）一起压住。追加帧的体积与文档大小无关。
    func syncPadMirror(_ s: DocSession) {
        guard s.id == padSession?.id else { return }
        guard server.hasClients else { padStrokesSent = nil; padNotesSent = nil; padMarksSent = nil; return }
        let now = padVisibleStrokes(s)
        if let m = padStrokesSent, m.session == s.id, now.count >= m.value.count,
           now.prefix(m.value.count).elementsEqual(m.value) {
            if now.count > m.value.count {
                server.broadcast(["type": "strokesAppend", "list": InkWire.dicts(Array(now[m.value.count...]), withPage: true)])
                padStrokesSent = MirrorSent(session: s.id, value: now)
            }
        } else {
            broadcastStrokes()
        }
        if padNotesSent != MirrorSent(session: s.id, value: PadNotesState(s)) { broadcastNotes() }
        else if padMarksSent != MirrorSent(session: s.id, value: PadMarksState(s)) { broadcastMarks() }
    }

    /// 平板发起的页内编辑（框选挪动 / 缩放 / 剪切 / 粘贴、撤销）做完：笔迹与笔记两份镜像当场各回一份全量——
    /// 平板提交后进入乐观预览，两份都到了才清预览（web / 安卓同口径），没动的那份、零命中也得回，不然它等 1 秒超时弹回。
    /// 随后的变化订阅比出来一样，不发第二遍。
    func replyPadMirror(_ s: DocSession) {
        guard s.id == padSession?.id else { return }
        broadcastStrokes()
        broadcastNotes()
    }

    /// 把平板当前会话的图层表（名字/颜色/可见性）+ 当前作画图层推给平板（同 `broadcastPens` 套路）。
    func broadcastLayers() {
        guard server.hasClients, let s = padSession else { return }
        let active = s.inkLayers.firstIndex(where: { $0.id == s.activeLayerID }) ?? 0
        let list: [[String: Any]] = s.inkLayers.map { l in
            let rgb = NoteType.paletteRGB(l.colorKey)
            return ["r": rgb.r, "g": rgb.g, "b": rgb.b, "visible": l.visible, "name": l.name]
        }
        server.broadcast(["type": "layers", "active": active, "list": list])
    }

    /// 把平板当前会话的**全部文字笔记**推给平板（平板画圆形标记；Mac 为唯一真源，类比 strokes 镜像）。
    /// 对选区锚定的注解用 anchor 原点作标记位置。
    func broadcastNotes() {
        guard server.hasClients, let s = padSession else { padNotesSent = nil; return }
        // 尾部字段（`PROTOCOL.md §4.2`，2026-12-01）：锚点宽高让平板分出选区注解、把图钉挪到行末右侧；
        // 类型色 / 图标照 Mac 图钉的规则选好（`ReaderView+Overlay`：设了类型 = 类型的，类型找不到 = 通用灰；没设 = 不发、平板画暖黄）。
        let types = s.noteTypes
        let list: [[String: Any]] = s.textNotes.map { n in
            var o: [String: Any] = ["id": n.id.uuidString, "page": n.page,
                                    "nx": n.anchor.minX, "ny": n.anchor.minY, "text": n.text,
                                    "display": Int(n.display.wire),
                                    "aw": n.anchor.width, "ah": n.anchor.height]
            if let tid = n.typeId {
                let t = NoteType.resolve(tid, in: types)
                let c = NoteType.paletteRGB(t.colorKey)
                o["typeId"] = tid.uuidString
                o["r"] = Int(c.r); o["g"] = Int(c.g); o["b"] = Int(c.b)
                o["icon"] = t.icon
            }
            // 第二段尾部（2026-12-24）：手动拖过的图钉、摆过的卡片（位置 / 大小），平板照着画（原先模式2 一律按自动位置）
            if let p = n.pin { o["pin"] = [Double(p.x), Double(p.y)] }
            if let c = n.card {
                var d: [String: Any] = ["dx": c.dx, "dy": c.dy]
                if let w = c.w { d["w"] = w }
                if let h = c.h { d["h"] = h }
                o["card"] = d
            }
            return o
        }
        server.broadcast(["type": "notes", "list": list])
        padNotesSent = MirrorSent(session: s.id, value: PadNotesState(s))
        broadcastMarks()   // 选区批注的底色跟着笔记走：凡是重发 notes 的地方顺带重发标记
    }

    /// 高亮与选区批注的标记全量镜像（`marks` 0x64，`PROTOCOL.md §4.11`）：页图是纯 PDF，平板自己画这一层。
    /// 颜色规则同 `ReaderView.refreshMarks`：高亮按自身颜色；批注显式颜色优先，其次类型色，再次通用暖黄。
    /// 透明度不上线，平板按 kind + 画法自己取（与模式1 同口径）。
    func broadcastMarks() {
        guard server.hasClients, let s = padSession else { padMarksSent = nil; return }
        func rgb(_ c: NSColor) -> [Int] {
            let x = c.usingColorSpace(.sRGB) ?? c
            return [x.redComponent, x.greenComponent, x.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        func rects(_ rs: [CGRect]) -> [[Double]] { rs.map { [$0.minX, $0.minY, $0.width, $0.height] } }
        func style(_ st: HighlightStyle) -> Int {
            switch st { case .fill: 0; case .underline: 1; case .box: 2; case .strike: 3 }
        }
        var list: [[String: Any]] = []
        for h in s.highlights where !h.rects.isEmpty {
            let c = rgb(h.color.nsColor)
            list.append(["id": h.id.uuidString, "kind": 0, "page": h.page, "r": c[0], "g": c[1], "b": c[2],
                         "style": style(h.style), "rects": rects(h.rects)])
        }
        let types = s.noteTypes
        for n in s.textNotes where !n.rects.isEmpty {
            let base = n.color?.nsColor
                ?? (n.typeId == nil ? ReaderMarkColors.noteBase : NoteType.resolve(n.typeId, in: types).nsColor)
            let c = rgb(base)
            list.append(["id": n.id.uuidString, "kind": 1, "page": n.page, "r": c[0], "g": c[1], "b": c[2],
                         "style": style(n.style), "rects": rects(n.rects)])
        }
        server.broadcast(["type": "marks", "list": list])
        padMarksSent = MirrorSent(session: s.id, value: PadMarksState(s))
    }

    /// 页内擦除（半径 `eraserRadius`，页内归一化；整笔 / 局部两种模式与草稿纸同一份 `InkEdit.erase`）：
    /// 只擦这一页、可见图层（隐藏的图层不该被误擦）；擦除点的 z 槽位按 `splitStroke` 约定改装页号（跨页不串）。
    /// 返回**这一批到底擦掉了东西没有**。没擦到就一个字节都不写回 `s.strokes`——那次赋值本身
    /// （`@Published`）就是一次全窗视图树重算 + 一次全表对账，调用方还会据此决定发不发全量镜像。
    @discardableResult
    func eraseNear(_ s: DocSession, _ es: [InkPoint], page: Int) -> Bool {
        let vis = s.visibleLayerIDs
        let eps = es.map { InkPoint($0.x, $0.y, Float(page)) }
        guard let out = InkEdit.erase(s.strokes, points: eps, radius: eraserRadius, wholeStroke: eraserMode == .stroke,
                                      include: { $0.page == page && vis.contains($0.layerId) }) else { return false }
        s.strokes = out
        return true
    }

    /// 当前应显示到平板的会话。
    var padSession: DocSession? {
        let id = padSelectedSessionID ?? activeSessionID
        return sessions.first { $0.id == id }
    }

    /// 平板手上那张草稿纸属于哪个会话：开着习题页 = 眼前那道题的草稿纸（还没就位 = nil），否则 = 被跟随的会话。
    var padScratchSession: DocSession? {
        padExercise != nil ? padExerciseScratchSession : padSession
    }
}
