import Foundation
import PDFKit
import Combine
import UniCore

/// 平板发来的输入：手写路由、框选移动 / 缩放、撤销 / 重做与剪贴板、自由文字笔记（清理方案 T18 / AS C 从 AppModel 拆出）。
extension AppModel {
    // MARK: - 手写路由

    func handleInk(_ obj: [String: Any]) {
        // 设备级状态（平板几何、笔宽 / 橡皮、锁定）：与文档会话无关，放在 padSession 判空之前。
        if handleDeviceMessage(obj) { return }
        // 习题（`AppModel+Exercise`）：只认工作区，不挂被跟随会话的文档；也别让草稿纸那道拦截碰到它们
        if handleExerciseMessage(obj) { return }
        // 平板在习题页上：纸上的东西只落到眼前这道题的草稿纸（`EXERCISE-PLAN.md §29`）；那道题的纸还没就位就丢
        if padExercise != nil, let type = obj["type"] as? String, AppModel.exerciseScratchTypes.contains(type) {
            if let xs = padExerciseScratchSession { applyExerciseScratchInput(obj, type: type, to: xs) }
            return
        }
        guard let s = padSession else { return }
        // 草稿纸打开时，笔只能落在草稿纸上（功能定义，用户要求）：`ink`/`erase`/`probe` 整条拦下改走
        // 画布坐标那套（见 `AppModel+Scratch`）。线格式没改——Mac 是「哪张纸开着」的唯一真源。
        if handleScratchInput(obj, to: s) { return }
        let type = obj["type"] as? String ?? ""
        if handleStream(type, obj, to: s) || handleLayerRequest(type, obj, to: s) { return }
        routePadRequest(type, obj, to: s)
    }

    /// 平板几何上报（环形盘的像素判定要用）、改笔宽 / 橡皮尺寸、锁定 / 相对粗细：设备级状态，不挂文档会话。
    private func handleDeviceMessage(_ obj: [String: Any]) -> Bool {
        switch obj["type"] as? String {
        case "padGeom":
            padPageWidth = max(0, (obj["pageW"] as? NSNumber)?.doubleValue ?? 0)
        case "penset":
            applyPenSet(obj)
        case "eraser", "lock", "relInk":
            applyPadTools(obj)
        default:
            return false
        }
        return true
    }

    /// 实时流：落墨、擦除、探针（擦除 / 翻页模式下只驱动长按与环形盘）、悬停。
    private func handleStream(_ type: String, _ obj: [String: Any], to s: DocSession) -> Bool {
        switch type {
        case "ink":
            let phase = obj["phase"] as? String ?? ""
            if phase == "begin" {
                let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
                let pen = obj["pen"] as? [String: Any]
                let color = InkColor.parse(pen?["color"] as? String)
                let w = (pen?["w"] as? NSNumber)?.doubleValue ?? 8
                let type = PenBrushType(rawValue: pen?["t"] as? String ?? "") ?? .ballpoint
                let pts = InkWire.points(obj["pts"])
                // 直线（尺子）笔：整笔只有「起点 + 当前终点」两点，move 来的点是**替换终点**而不是追加
                // （吸附在平板侧做完，Mac 收到的已是吸附后的终点）。见 PROTOCOL.md §4.3 ink begin flags。
                padInkLine = (obj["line"] as? Bool) ?? false
                // 相对粗细模式：pad 已按它自己的缩放折算好 `w`（PROTOCOL.md `relInk`），这里原样用。
                inkBegin(page: page, color: color, width: w, type: type, points: pts)
                beginLongPressWatch(page: page, first: pts.first)
            } else if phase == "move" {
                let pts = InkWire.points(obj["pts"])
                if inRadial { updateRadial(pts.last) }
                else if padInkLine { inkLineTo(pts.last); checkLongPressMovement(pts.last) }
                else { inkAppend(pts); checkLongPressMovement(pts.last) }
            } else if phase == "end" {
                endInkOrRadial()
            }
        case "erase":
            if obj["phase"] as? String == "move" {
                let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
                inkErase(InkWire.points(obj["pts"]), page: page)
            }
        case "probe":
            // 擦除/翻页模式下的平行探针流：不落墨，只驱动长按检测/环形盘（pad 本地擦除/平移照跑）。
            let phase = obj["phase"] as? String ?? ""
            if phase == "begin" {
                let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
                beginLongPressWatch(page: page, first: InkWire.points(obj["pts"]).first)
            } else if phase == "move" {
                let pts = InkWire.points(obj["pts"])
                if inRadial { updateRadial(pts.last) } else { checkLongPressMovement(pts.last) }
            } else if phase == "end" {
                endInkOrRadial()
            }
        case "hover":
            if (obj["phase"] as? String) == "end" {
                s.hover = nil
            } else {
                let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
                let nx = (obj["nx"] as? NSNumber)?.doubleValue ?? 0
                let ny = (obj["ny"] as? NSNumber)?.doubleValue ?? 0
                s.hover = HoverPoint(page: page, nx: nx, ny: ny)
            }
        default:
            return false
        }
        return true
    }

    /// 多层笔迹：平板只发「请求」，图层的增删改全部由 Mac 判定；应用后 s.inkLayers/activeLayerID
    /// 的 @Published 变化被订阅捕获→落库+broadcastLayers，权威状态自动回推。
    private func handleLayerRequest(_ type: String, _ obj: [String: Any], to s: DocSession) -> Bool {
        switch type {
        case "layerSelect":
            if let i = (obj["index"] as? NSNumber)?.intValue, s.inkLayers.indices.contains(i) {
                s.activeLayerID = s.inkLayers[i].id
            }
        case "layerVisible":
            if let i = (obj["index"] as? NSNumber)?.intValue, s.inkLayers.indices.contains(i) {
                s.inkLayers[i].visible = (obj["visible"] as? Bool) ?? false
            }
        case "layerAdd":
            let layer = InkLayer.next(after: s.inkLayers)
            s.inkLayers.append(layer)
            s.activeLayerID = layer.id
        default:
            return false
        }
        return true
    }

    /// 其余请求：模式 / 画板模式 / 选笔、文字笔记、书签、框选、撤销与剪贴板、草稿纸、画板笔记——各交给对应的 `apply…`。
    private func routePadRequest(_ type: String, _ obj: [String: Any], to s: DocSession) {
        switch type {
        case "mode":
            if let m = obj["mode"] as? String { padMode = m }
        // 平板请求切画板模式（C→S 只有 on 有意义）：交给那个标签，与工具栏按钮同一条路径（改会话 + 逐文档落库）
        case "canvas":
            if let on = obj["on"] as? Bool { applyPadCanvas(on, session: s) }
        case "pen":
            if let i = (obj["index"] as? NSNumber)?.intValue { padPenIndex = i }
        case "textNote":
            applyTextNote(obj, to: s)
        case "bookmarkEdit":
            applyBookmarkEdit(obj, to: s)
        case "lassoMove":
            applyLassoMove(obj, to: s)
        case "lassoScale":
            applyLassoScale(obj, to: s)
        case "undo":
            applyUndo(obj, to: s)
        case "clip":
            applyClip(obj, to: s)
        // 草稿纸：平板只发「请求」，开哪张/新建全部由 Mac 判定（同多层笔迹的 layerSelect 一族）。
        case "scratchOpen":
            applyScratchOpen(obj, to: s)
        case "scratchAdd":
            applyScratchAdd(obj, to: s)
        case "scratchPaper":
            applyScratchPaper(obj, to: s)
        case "scratchMove":
            applyScratchMove(obj, to: s)
        case "scratchPageShow":
            applyScratchPageShow(obj, to: s)
        case "scratchDelete":
            applyScratchDelete(obj, to: s)
        case "scratchRename":
            applyScratchRename(obj, to: s)
        // 画板笔记（`BOARD-NOTE-PLAN.md §4.2`）：请 Mac 在跟随的那扇窗口里开 / 新建。
        case "boardOpen":
            applyBoardOpen(obj)
        case "boardAdd":
            applyBoardAdd(obj)
        case "boardPageAdd":
            applyBoardPageAdd(obj, to: s)
        case "boardPageTemplate":
            applyBoardPageTemplate(obj, to: s)
        case "boardViewport":
            applyBoardViewport(obj, to: s)
        case "boardScroll":
            applyBoardScroll(obj, to: s)
        default:
            break
        }
    }

    // MARK: - 平板发起的框选移动/缩放（0x47 lassoMove / 0x4A lassoScale）

    /// 平板本地的框选 / 拖动 / 缩放只是乐观预览；真正的命中与改数据在这里用真源重做一遍，
    /// 与 Mac 本机框选调的是同一份（`LassoRegion` 判命中、`DocSession.moveInk` / `scaleInk` 改数据，清理方案 T7）。
    /// 这里没有预览阶段：选区与位移 / 缩放一起送达，一次性判定 + 改动 + 回一份镜像。
    /// 🔴 x 区间按画板模式放宽、位移先整体夹住（2026-08-30 用户报「平板上框选移动把笔迹压缩了」）——都在 `moveInk` 里。
    private func applyLassoMove(_ obj: [String: Any], to s: DocSession) {
        let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
        let dx = (obj["dx"] as? NSNumber)?.doubleValue ?? 0
        let dy = (obj["dy"] as? NSNumber)?.doubleValue ?? 0
        guard dx != 0 || dy != 0 else { return }
        let hit = padLassoHits(obj, in: s, page: page)
        let moved = s.moveInk(page: page, strokeIDs: hit.strokes, noteIDs: hit.notes, dx: dx, dy: dy)
        // 打点（touch ~/Library/Logs/UniReader-pad.log 开）：夹后位移与原始位移差很多 = 撞了边界；x 区间是 0...1 = 画板没开到 Mac 这边。
        DiagLog.pad("框选移动 page=\(page) 命中 笔迹=\(hit.strokes.count) 注解=\(hit.notes.count) "
                   + "d=(\(String(format: "%.4f", dx)),\(String(format: "%.4f", dy)))"
                   + "→(\(String(format: "%.4f", moved?.dx ?? 0)),\(String(format: "%.4f", moved?.dy ?? 0))) "
                   + "canvas=\(s.canvasMode) x区间=\(String(format: "%.1f…%.1f", s.inkEditXRange.lowerBound, s.inkEditXRange.upperBound))")
        // 零命中 / 没动也要回传：平板提交后进入乐观预览、等两份镜像到齐才清，不回它只能等 1 秒超时弹回（2026-08-18 用户报闪）
        replyPadMirror(s)
    }

    /// 框选缩放提交（0x4A）：复判命中后绕锚点按轴缩放（`DocSession.scaleInk`），与 move 同一套。
    private func applyLassoScale(_ obj: [String: Any], to s: DocSession) {
        let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
        let a = SIMD2((obj["ax"] as? NSNumber)?.doubleValue ?? 0, (obj["ay"] as? NSNumber)?.doubleValue ?? 0)
        let sx = (obj["sx"] as? NSNumber)?.doubleValue ?? 1
        let sy = (obj["sy"] as? NSNumber)?.doubleValue ?? 1
        guard sx > 0, sy > 0, sx != 1 || sy != 1 else { return }
        let hit = padLassoHits(obj, in: s, page: page)
        s.scaleInk(page: page, strokeIDs: hit.strokes, noteIDs: hit.notes, anchor: a, sx: sx, sy: sy)
        replyPadMirror(s)
    }

    /// 按消息里的选区（`LassoRegion`：多边形尾部优先，否则 `x0..y1` 矩形）在**真源**上复判命中，不信任平板的本地判定。
    /// 框选移动 / 缩放与剪贴板 copy / cut 共用。
    private func padLassoHits(_ obj: [String: Any], in s: DocSession, page: Int) -> (strokes: Set<UUID>, notes: Set<UUID>) {
        s.inkEnsureLoaded?(page)   // 笔迹按页窗口装载：这一页不在内存里就先同步补读，否则命中的是空集
        return s.inkHits(LassoRegion(obj), page: page)
    }

    // MARK: - 平板发起的撤销/重做（0x4F undo）与剪贴板（0x51 clip）

    /// 平板按了撤销/重做。**栈只有 Mac 一份**，平板不做乐观预览（`PROTOCOL.md §4.1`）：
    /// 撤/重做哪一条栈按「此刻开着哪张画布」选，与 Mac 上 ⌘Z 的语义逐字一致。
    private func applyUndo(_ obj: [String: Any], to s: DocSession) {
        let redo = InkWire.flag(obj, "redo")
        if s.openPadID != nil { undoScratch(in: s, redo: redo) } else { undoInk(in: s, redo: redo); replyPadMirror(s) }
        DiagLog.pad("平板\(redo ? "重做" : "撤销")：\(s.openPadID != nil ? "草稿纸" : "页内")")
    }

    /// 平板发起的剪切/复制/粘贴。剪贴板是 **Mac 的系统剪贴板**，线上不传数据（`PROTOCOL.md §4.1`）
    /// —— 于是平板复制的东西能在 Mac 上粘、也能粘进另一篇文档。
    ///
    /// copy/cut 的命中同样**用真源复判**（`padLassoHits`，与 `lassoMove` 同一套），不信任平板的本地判定。
    private func applyClip(_ obj: [String: Any], to s: DocSession) {
        let op = obj["op"] as? String ?? "copy"
        let page = (obj["page"] as? NSNumber)?.intValue ?? s.currentPageIndex
        if op == "paste" { applyClipPaste(obj, to: s, page: page); return }

        // 草稿纸开着时到不了这里：`handleScratchInput` 先把 clip 截走，按画布坐标处理（`applyScratchClip`）。
        let hit = padLassoHits(obj, in: s, page: page)
        let strokes = s.strokes.filter { hit.strokes.contains($0.id) }
        let notes = s.textNotes.filter { hit.notes.contains($0.id) }
        guard !strokes.isEmpty || !notes.isEmpty else { DiagLog.pad("平板 clip \(op)：零命中"); return }
        InkClipboard.write(strokes: strokes, notes: notes, space: .page, aspect: s.pageAspect(page))
        DiagLog.pad("平板 clip \(op)：笔迹 \(strokes.count) 注解 \(notes.count)")
        guard op == "cut" else { return }
        s.deleteInk(page: page, strokeIDs: hit.strokes, noteIDs: hit.notes)
        replyPadMirror(s)
    }

    /// 粘贴：落点 = 平板给的页内归一化点（内容包围盒中心对齐到它）。摆放数学走 `InkPaste`
    /// （与 Mac 本机 ⌘V 同一份纯函数）。只管页内；纸开着时走 `AppModel+Scratch.applyScratchClip`。
    private func applyClipPaste(_ obj: [String: Any], to s: DocSession, page: Int) {
        guard let clip = InkClipboard.read() else { DiagLog.pad("平板 clip paste：剪贴板空"); return }
        s.inkEnsureLoaded?(page)   // 粘贴进未装载的页：先把那页读进来，新笔迹才按「后画在上」排在库批之后
        let nx = (obj["nx"] as? NSNumber)?.doubleValue ?? 0.5
        let ny = (obj["ny"] as? NSNumber)?.doubleValue ?? 0.5
        // 纸上的粘贴不走这里（`applyScratchClip`，落点是平板视口正中的画布坐标）
        let out = InkPaste.place(
            strokes: clip.strokes, notes: clip.notes, space: clip.space,
            page: page, center: CGPoint(x: nx, y: ny), targetAspect: s.pageAspect(page),
            xRange: s.inkEditXRange, layers: Set(s.inkLayers.map(\.id)),
            fallbackLayer: s.activeLayerID ?? InkLayer.defaultID,
            types: Set(s.noteTypes.map(\.id)))
        guard !out.strokes.isEmpty || !out.notes.isEmpty else { return }
        s.inkEdit("Paste", kind: .paste) {
            s.strokes.append(contentsOf: out.strokes)
            s.textNotes.append(contentsOf: out.notes)
        }
        DiagLog.pad("平板 clip paste：页 \(page) 落 \(out.strokes.count) 笔 \(out.notes.count) 注解")
        replyPadMirror(s)
    }

    // MARK: - 平板自由文字笔记（kind=0 点注解）

    /// 平板放置/编辑/删除一条自由文字笔记：upsert 按 id 更新或新建（零尺寸 anchor=落点、无 quote/rects
    /// 的点注解）；delete 或空文本 upsert 按 id 删除（对齐 Mac 端丢弃空点注解的语义）。
    /// 落进 `padSession.textNotes` 后由 ContentView 的对账机制自动落库 + 回传 notes 镜像，无需显式调用。
    private func applyTextNote(_ obj: [String: Any], to s: DocSession) {
        guard let idStr = obj["id"] as? String, let uuid = UUID(uuidString: idStr) else { return }
        let text = obj["text"] as? String ?? ""
        let isDelete = (obj["op"] as? String) == "delete" || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isDelete {
            s.inkEdit("Delete", kind: .delete) { s.textNotes.removeAll { $0.id == uuid } }
            return
        }
        let maxPage = max(0, (s.pdf?.pageCount ?? 1) - 1)
        let page = min(max(0, (obj["page"] as? NSNumber)?.intValue ?? 0), maxPage)
        let nx = (obj["nx"] as? NSNumber)?.doubleValue ?? 0
        let ny = (obj["ny"] as? NSNumber)?.doubleValue ?? 0
        // 展开方式随正文一起改（平板编辑器里也能选）：线上没带这个字节的老客户端解码出 0 = tap。
        let display = NoteDisplay.fromWire(UInt8(clamping: (obj["display"] as? NSNumber)?.intValue ?? 0))
        s.inkEdit("Note", kind: .note) {
            if let i = s.textNotes.firstIndex(where: { $0.id == uuid }) {
                s.textNotes[i].text = text
                s.textNotes[i].display = display
                s.textNotes[i].updatedAt = .now
            } else {
                s.textNotes.append(TextNote(id: uuid, page: page,
                                            anchor: CGRect(x: nx, y: ny, width: 0, height: 0),
                                            quote: "", text: text, rects: [], display: display))
            }
        }
    }
}
