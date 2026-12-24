#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）：那边的视图是 `ScratchPadView`，用别名对上
#endif
import Combine
import PDFKit
import UniCore
import UniStore

// MARK: - 框选（画布坐标、不夹；屏幕几何在 `LassoGeometry`，改数据走 `DocSession.moveScratch` 一族，与平板纸上框选同一份）

extension ScratchPadNSView {
    /// 选中集显示框（视图坐标）：画布外框映到视口再交给 `LassoGeometry`。
    private func displayBox(_ b: CGRect) -> CGRect {
        let z = vp.zoom
        return LassoGeometry.displayBox(content: CGRect(x: (b.minX - vp.origin.x) * z, y: (b.minY - vp.origin.y) * z,
                                                        width: b.width * z, height: b.height * z))
    }

    private func ghostPoint(_ p: CGPoint, in box: CGRect) -> CGPoint {
        LassoGeometry.ghostPoint(p, box: box, offset: lassoGhost, scale: lassoScale)
    }

    /// 选中的笔迹与图此刻的画布外框（一样不剩 → `.null`）。
    private func selectionBounds(_ ids: Set<UUID>) -> CGRect {
        images.filter { ids.contains($0.id) }.reduce(InkEdit.bounds(strokes.filter { ids.contains($0.id) })) { $0.union($1.rect) }
    }

    /// 起点一次性判定：手柄 = 缩放；框内（含余量）= 移动；点在一张图上 = 选中它并移动；否则 = 重新框选（顺带清掉旧选中）。
    func lassoBeginMode(at p: CGPoint) -> LassoDragMode {
#if os(macOS)
        let begin = LassoGeometry.beginMode
#else
        let begin = LassoGeometry.beginModeTouch
#endif
        if let sel = lassoSel, let m = begin(p, displayBox(sel.bounds)) { return m }
        // 点在一张图上 = 直接选中它并拖动（不必先圈一圈）
        if let im = image(atView: p) {
            lassoSel = ([im.id], im.rect)
            refreshLasso()
            return .move
        }
        lassoSel = nil
        lassoPath = [p]
        refreshLasso()
        return .select
    }

    func lassoDragged(_ mode: LassoDragMode, to p: CGPoint, shift: Bool) {
        switch mode {
        case .select:
            if let last = lassoPath?.last, LassoGeometry.shouldAppend(p, after: last) { lassoPath?.append(p) }
        case .move:
            lassoGhost = CGSize(width: p.x - dragStartView.x, height: p.y - dragStartView.y)
        case .scale(let handle):
            if let sel = lassoSel,
               let s = LassoGeometry.scale(handle: handle, box: displayBox(sel.bounds), current: p, freeAspect: shift) {
                lassoScale = s
            }
        }
        refreshLasso()
    }

    /// 松手一次性提交（移动 / 缩放）或结算选中（框选）：数据在拖动全程不动。
    func lassoEnded(_ mode: LassoDragMode) {
        let path = lassoPath, ghost = lassoGhost, gs = lassoScale
        lassoPath = nil
        lassoGhost = .zero
        lassoScale = nil
        switch mode {
        case .select: if let path { finishLassoSelect(path: path) }
        case .move: commitLassoMove(ghost)
        case .scale: if let gs { commitLassoScale(gs) }
        }
        refreshLasso()
    }

    private func finishLassoSelect(path: [CGPoint]) {
        guard path.count >= 3 else { return }
        let poly = path.map { p -> SIMD2<Double> in let c = vp.toCanvas(p); return SIMD2(Double(c.x), Double(c.y)) }
        let region = LassoRegion(polygon: poly)
        var ids = session.scratchHits(region, pad: padID)
        // 图：四角或中心有一个落在圈里，或圈的某一点落在图里，就算选中
        for im in images {
            let r = im.rect
            let probes = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY),
                          CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.midY)]
            let hit = probes.contains { region.contains(SIMD2(Double($0.x), Double($0.y))) }
                || poly.contains { r.contains(CGPoint(x: $0.x, y: $0.y)) }
            if hit { ids.insert(im.id) }
        }
        guard !ids.isEmpty else { return }
        lassoSel = (ids, selectionBounds(ids))
    }

    /// 视图坐标下最上面那张图（后加的叠在上面，所以倒着找）。
    func image(atView p: CGPoint) -> BoardImage? {
        let c = vp.toCanvas(p)
        return images.last { $0.rect.contains(c) }
    }

    private func commitLassoMove(_ t: CGSize) {
        guard let sel = lassoSel else { return }
        session.moveScratch(ids: sel.ids, dx: Double(t.width / vp.zoom), dy: Double(t.height / vp.zoom))
        settleSelection(sel.ids)
    }

    private func commitLassoScale(_ gs: LassoScale) {
        guard let sel = lassoSel else { return }
        let ac = vp.toCanvas(gs.handle.opposite.point(in: displayBox(sel.bounds)))
        session.scaleScratch(ids: sel.ids, anchor: SIMD2(Double(ac.x), Double(ac.y)), sx: Double(gs.sx), sy: Double(gs.sy))
        settleSelection(sel.ids)
    }

    /// 提交后选中框换成选中项此刻的外框；一样都不剩了就放弃选中。
    private func settleSelection(_ ids: Set<UUID>) {
        let b = selectionBounds(ids)
        lassoSel = b.isNull ? nil : (ids, b)
    }

    // MARK: 剪切 / 复制 / 粘贴 / 删除 / 撤销（与阅读区共用 `InkClipboard`，跨空间由它折算坐标）

    @discardableResult
    func copyLassoSelection() -> Bool {
        guard let sel = lassoSel else { return false }
        let picked = strokes.filter { sel.ids.contains($0.id) }
        if !picked.isEmpty {
            InkClipboard.write(strokes: picked, space: .canvas)
            return true
        }
        // 只选中了图：把（最上面那张）图的原文件放进系统剪贴板，别的 App 也能粘
        guard let im = images.last(where: { sel.ids.contains($0.id) }),
              let url = workspace?.imageInfo(sha256: im.image)?.url else { return false }
#if os(macOS)
        guard let img = NSImage(contentsOf: url) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
#else
        guard let img = UIImage(contentsOfFile: url.path) else { return false }
        UIPasteboard.general.image = img
#endif
        return true
    }

    func cutLassoSelection() {
        guard copyLassoSelection() else { return }
        deleteLassoSelection()
    }

    /// 粘贴到纸上：落点 = 指针处（没有指针就落视口正中）；从页里抄来的先按源页纵横比折成画布点。粘完即选中 + 切到框选。
    /// 摆放数学与平板纸上粘贴同一份（`InkPaste.placeOnCanvas`）。
    func pasteInk() {
        guard let clip = InkClipboard.read(), !clip.strokes.isEmpty else {
#if os(macOS)
            if standalone { pasteImage() }   // 画板上 ⌘V 一张图 = 放一张图
#endif
            return
        }
        let out = InkPaste.placeOnCanvas(strokes: clip.strokes, space: clip.space, sourceAspect: clip.aspect, pad: padID,
                                         center: vp.toCanvas(cursor ?? CGPoint(x: bounds.midX, y: bounds.midY)))
        guard !out.isEmpty else { return }
        session.scratchEdit("Paste", kind: .paste) { session.scratchStrokes.append(contentsOf: out) }
#if os(macOS)
        app.pointerTool = .lasso
#else
        tool = .lasso
#endif
        let ids = Set(out.map(\.id))
        lassoSel = (ids, selectionBounds(ids))
        refreshLasso()
    }

    func deleteLassoSelection() {
        guard let sel = lassoSel else { return }
        session.deleteScratch(ids: sel.ids)
        clearLassoSelection()
    }
    func undoStep(redo: Bool) {
        clearLassoSelection()
        app.undoScratch(in: session, redo: redo)
    }

    @discardableResult
    func clearLassoSelection() -> Bool {
        let had = lassoSel != nil || lassoPath != nil
        lassoSel = nil
        lassoPath = nil
        lassoGhost = .zero
        lassoScale = nil
        refreshLasso()
        return had
    }

    /// 选中光晕（随 ghost 变换 = 预览即提交结果）+ 高亮框 / 手柄 + 进行中的虚线路径。
    func refreshLasso() {
        if let sel = lassoSel {
            let box = displayBox(sel.bounds)
            let z = vp.zoom, o = vp.origin
            lassoLayer.halo = strokes.filter { sel.ids.contains($0.id) }.map { st in
                let pts = st.points.map { ghostPoint(CGPoint(x: (CGFloat($0.x) - o.x) * z, y: (CGFloat($0.y) - o.y) * z), in: box) }
                return (pts, LassoGeometry.haloWidth(st, inkScale: z))
            } + images.filter { sel.ids.contains($0.id) }.map { im in
                // 图的光晕 = 沿图边的一圈（同样跟着 ghost 变换）
                let r = im.rect
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                               CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)]
                return (corners.map { ghostPoint(CGPoint(x: ($0.x - o.x) * z, y: ($0.y - o.y) * z), in: box) }, CGFloat(4))
            }
            let g = LassoGeometry.ghostHandles(box: box, offset: lassoGhost, scale: lassoScale)
            lassoLayer.box = g.frame
            lassoLayer.handles = g.handles
        } else {
            lassoLayer.halo = []
            lassoLayer.box = nil
            lassoLayer.handles = []
        }
        lassoLayer.path = lassoPath ?? []
        redraw(lassoLayer, empty: lassoLayer.isEmpty)
    }

    /// 全屏的几张图层：有内容才重画，空的直接清掉（原来每次视口变化都整屏重画一遍，空的也画，清理方案 P0-31，自测 `scratchPanEmpty`）。
    func redraw(_ layer: CALayer, empty: Bool) {
        if empty {
            if layer.contents != nil { layer.contents = nil }
        } else {
            layer.setNeedsDisplay()
        }
    }
}

#if os(macOS)
// MARK: - 编辑菜单与单键（`EditSurface`：纸开着时窗格把落点给纸，清理方案第 67 项）

extension ScratchPadNSView: EditSurface {
    var undoStack: InkUndoStack { session.scratchUndo }
    func editUndo(redo: Bool) { undoStep(redo: redo) }
    func editCut() { cutLassoSelection() }
    func editCopy() { copyLassoSelection() }
    func editPaste() { pasteInk() }
    func editDelete() { deleteLassoSelection() }
    func editSelectAll() {}

    /// Esc = 先清框选选中，没有选中就关纸；⌫ / ⌦ = 删掉框选选中的笔迹（没选中就放行）。
    func handleKey(_ event: NSEvent) -> Bool {
        guard !bar.renaming else { return false }
        switch event.keyCode {
        case 53:
            if clearLassoSelection() { return true }
            if standalone && onRequestClose == nil { return false }   // 画板不能「关」（关 = 关标签，走 ⌘W）
            close()
            return true
        case 51, 117:
            guard lassoSel != nil else { return false }
            deleteLassoSelection()
            return true
        default:
            return false
        }
    }

    /// 窗格挑落点用：这张纸是会话眼下开着的那张（原来的 `claims` 去掉了「是不是 key 窗口」那半——按键只发给 key 窗口）。
    var isOpenPad: Bool { session.openPadID == padID }
}
#endif
