#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）；触摸在 `ios/Sources/Reader/ReaderView+Touch.swift`
#endif
import QuartzCore
import UniCore

/// 笔迹框选（`pointerTool == .lasso`，仅页内）：
///  · 拖空白 = 自由路径框选（松手命中同页笔迹 + 文字注解）；
///  · 拖选中框内 = 移动（拖动中只动预览，松手一次性刚性平移，页内夹取）；
///  · 拖手柄 = 缩放（角 = 等比、⇧ 临时自由两轴；边中点 = 单轴；anchor = 对侧手柄）；
///  · 点空白 / Esc / 切走工具 = 放弃；⌘X / ⌘C / ⌘V / ⌫。
/// 选中框、手柄、光晕在覆盖层里按**屏幕点**画，路径点存文档坐标（不怕滚动）。
extension ReaderView {

    // MARK: 几何（屏幕几何在 `LassoGeometry`，改数据在 `InkSelection`，与草稿纸视图、平板那两条路共用）

    /// 选中集显示框（屏幕点）。
    func lassoDisplayBox(_ sel: LassoSelection) -> CGRect? {
        guard let layout = pageLayout, layout.heights.indices.contains(sel.page), fitBasis > 0 else { return nil }
        return LassoGeometry.displayBox(content: displayRect(page: sel.page, norm: sel.bounds))
    }

    /// 选中项此刻的联合外框（页内归一化）；一样都不剩 → `.null`。
    private func lassoBounds(_ sel: LassoSelection) -> CGRect {
        let b = InkSelection.bounds(strokes: session.strokes, notes: session.textNotes, page: sel.page,
                                    strokeIDs: sel.strokeIDs, noteIDs: sel.noteIDs)
        return b.ink.union(b.notes)
    }

    // MARK: 拖动

    func lassoDragged(mode: LassoDragMode, doc p: CGPoint, display d: CGPoint, startDisplay: CGPoint, shift: Bool) {
        switch mode {
        case .select:
            if let last = lassoPath?.last, LassoGeometry.shouldAppend(d, after: displayPoint(ofDoc: last)) { lassoPath?.append(p) }
        case .move:
            lassoGhostOffset = CGSize(width: d.x - startDisplay.x, height: d.y - startDisplay.y)
        case .scale(let handle):
            if let sel = lassoSelection, let box = lassoDisplayBox(sel),
               let s = LassoGeometry.scale(handle: handle, box: box, current: d, freeAspect: shift) {
                lassoGhostScale = s
            }
        }
        updateLassoOverlay()
    }

    func finishLassoDrag(mode: LassoDragMode) {
        let path = lassoPath
        lassoPath = nil
        let ghost = lassoGhostOffset
        lassoGhostOffset = .zero
        let gscale = lassoGhostScale
        lassoGhostScale = nil
        switch mode {
        case .select: if let path { finishLassoSelect(path: path) }
        case .move: commitLassoMove(translation: ghost)
        case .scale: if let gscale { commitLassoScale(gscale) }
        }
        updateLassoOverlay()
    }

    // MARK: 命中

    /// 自由路径 → 不规则多边形（页内归一化），锚定起点所在页；跨页的点贴到该页上下边。
    private func finishLassoSelect(path: [CGPoint]) {
        guard path.count >= 3, let first = path.first,
              let anchorPage = pageNorm(atDoc: first, xRange: inkXRange)?.page else { return }
        var poly: [SIMD2<Double>] = []
        for p in path {
            guard let n = pageNorm(atDoc: p, xRange: inkXRange) else { continue }
            let ny = n.page == anchorPage ? n.ny : (n.page > anchorPage ? 1 : 0)
            poly.append(SIMD2(Double(n.nx), Double(ny)))
        }
        guard poly.count >= 3 else { return }
        let hit = session.inkHits(LassoRegion(polygon: poly), page: anchorPage)
        guard !hit.strokes.isEmpty || !hit.notes.isEmpty else { return }
        var sel = LassoSelection(page: anchorPage, strokeIDs: hit.strokes, noteIDs: hit.notes, bounds: .null)
        sel.bounds = lassoBounds(sel)
        lassoSelection = sel
    }

    // MARK: 提交（页边软边界跟着 `session.$strokes` 的订阅走，这里不用补）

    private func commitLassoMove(translation t: CGSize) {
        guard let sel = lassoSelection, fitBasis > 0 else { return }
        let f = pageFrame(sel.page)
        let dx = Double(t.width / (f.width * zoom)), dy = Double(t.height / (f.height * zoom))
        guard dx != 0 || dy != 0 else { return }
        let moved = session.moveInk(page: sel.page, strokeIDs: sel.strokeIDs, noteIDs: sel.noteIDs, dx: dx, dy: dy)
        settleSelection(sel, moved: moved != nil)
    }

    private func commitLassoScale(_ gs: LassoScale) {
        guard let sel = lassoSelection, let box = lassoDisplayBox(sel) else { return }
        // 锚点（对侧手柄，屏幕点）→ 页内归一化（按轴线性缩放，两坐标系换算下 sx / sy 不变）
        let ac = docPoint(ofDisplay: gs.handle.opposite.point(in: box))
        let f = pageFrame(sel.page)
        let a = SIMD2(Double((ac.x - f.minX) / f.width), Double((ac.y - f.minY) / f.height))
        let changed = session.scaleInk(page: sel.page, strokeIDs: sel.strokeIDs, noteIDs: sel.noteIDs,
                                       anchor: a, sx: Double(gs.sx), sy: Double(gs.sy))
        settleSelection(sel, moved: changed)
    }

    /// 提交后：选中项一样不剩了（被撤销 / 别处删掉）就放弃选中；否则选中框换成它们此刻的外框。
    private func settleSelection(_ sel: LassoSelection, moved: Bool) {
        let box = lassoBounds(sel)
        if box.isNull { lassoSelection = nil; return }
        guard moved else { return }
        var s = sel
        s.bounds = box
        lassoSelection = s
    }

    func clearLassoSelection() {
        if lassoSelection != nil { lassoSelection = nil }
        lassoPath = nil
        lassoGhostOffset = .zero
        lassoGhostScale = nil
        updateLassoOverlay()
    }

    // MARK: 覆盖层

    /// 四层的样式（Mac / iOS 的 `ReaderOverlayView` 建好图层后各调一次）。
    static func styleLasso(path: CAShapeLayer, halo: CAShapeLayer, box: CAShapeLayer, handles: CAShapeLayer) {
        let accent = NSColor.controlAccentColor
        path.fillColor = accent.withAlphaComponent(0.06).cgColor
        path.strokeColor = accent.cgColor
        path.lineWidth = 1
        path.lineDashPattern = [5, 4]
        halo.fillColor = nil
        halo.strokeColor = accent.withAlphaComponent(0.35).cgColor
        halo.lineCap = .round
        halo.lineJoin = .round
        box.fillColor = accent.withAlphaComponent(0.08).cgColor
        box.strokeColor = accent.cgColor
        box.lineWidth = 1.5
        box.lineDashPattern = [6, 4]
        handles.fillColor = accent.withAlphaComponent(0.25).cgColor
        handles.strokeColor = accent.cgColor
        handles.lineWidth = 1.5
    }

    /// 进行中的自由路径（虚线闭合）+ 选中框 / 手柄 / 光晕（随移动 / 缩放预览变换）。
    func updateLassoOverlay() {
        guard didSetup else { return }
        if let path = lassoPath, path.count >= 2 {
            let p = CGMutablePath()
            p.addLines(between: path.map { displayPoint(ofDoc: $0) })
            p.closeSubpath()
            ReaderOverlayView.set(overlay.lassoPath, p)
        } else {
            ReaderOverlayView.set(overlay.lassoPath, nil)
        }
        guard let sel = lassoSelection, let box = lassoDisplayBox(sel) else {
            for l in [overlay.lassoBox, overlay.lassoHandles, overlay.lassoHalo] { ReaderOverlayView.set(l, nil) }
            return
        }
        let g = LassoGeometry.ghostHandles(box: box, offset: lassoGhostOffset, scale: lassoGhostScale)
        ReaderOverlayView.set(overlay.lassoBox, CGPath(roundedRect: g.frame, cornerWidth: 4, cornerHeight: 4, transform: nil))
        let handles = CGMutablePath()
        for p in g.handles { handles.addEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)) }
        ReaderOverlayView.set(overlay.lassoHandles, handles)
        // 光晕：每笔描边轮廓（笔宽随缩放 + 5pt 余量）合成一块填充——重叠处不叠深
        let pr = displayPageRect(sel.page)
        let halo = CGMutablePath()
        let inkScale = pr.width / max(1, fitBasis)
        for st in session.strokes where st.page == sel.page && sel.strokeIDs.contains(st.id) {
            let mapped = st.points.map {
                LassoGeometry.ghostPoint(CGPoint(x: pr.minX + CGFloat($0.x) * pr.width, y: pr.minY + CGFloat($0.y) * pr.height),
                                         box: box, offset: lassoGhostOffset, scale: lassoGhostScale)
            }
            let w = LassoGeometry.haloWidth(st, inkScale: inkScale)
            if mapped.count == 1 {
                halo.addEllipse(in: CGRect(x: mapped[0].x - w / 2, y: mapped[0].y - w / 2, width: w, height: w))
            } else {
                let line = CGMutablePath()
                line.addLines(between: mapped)
                halo.addPath(line.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10))
            }
        }
        overlay.lassoHalo.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
        overlay.lassoHalo.strokeColor = nil
        ReaderOverlayView.set(overlay.lassoHalo, halo.isEmpty ? nil : halo)
    }

    // MARK: 撤销 / 剪贴板（Edit 菜单与右键菜单共用）

    func performUndo(redo: Bool) {
        clearLassoSelection()   // 选中集指向的 id 可能整批被撤没了
        app.undoInk(in: session, redo: redo)
    }

    @discardableResult
    func copyLassoSelection() -> Bool {
        guard session.openPadID == nil, let sel = lassoSelection else { return false }
        let strokes = session.strokes.filter { $0.page == sel.page && sel.strokeIDs.contains($0.id) }
        let notes = session.textNotes.filter { $0.page == sel.page && sel.noteIDs.contains($0.id) }
        guard !strokes.isEmpty || !notes.isEmpty else { return false }
        InkClipboard.write(strokes: strokes, notes: notes, space: .page, aspect: pageAspect(page: sel.page))
        return true
    }

    @discardableResult
    func cutLassoSelection() -> Bool {
        guard copyLassoSelection() else { return false }
        deleteLassoSelection()
        return true
    }

    func deleteLassoSelection() {
        guard session.openPadID == nil, let sel = lassoSelection else { return }
        session.deleteInk(page: sel.page, strokeIDs: sel.strokeIDs, noteIDs: sel.noteIDs)
        clearLassoSelection()
    }

    /// 粘贴笔迹：落在指针所在页（以指针为中心）；指针不在页上就落当前页原位错开一点。
    /// 粘完即选中并切到框选工具，接着拖就能摆位置。摆放数学在 `InkPaste.place`（与平板那条路径共用）。
    func pasteInk() {
        guard session.openPadID == nil, session.pdf != nil, let clip = InkClipboard.read() else { return }
        var page = session.currentPageIndex
        var center: CGPoint?
        if let p = cursorDoc, let n = pageNorm(atDoc: p, xRange: session.inkEditXRange) {
            page = n.page
            center = CGPoint(x: n.nx, y: n.ny)
        }
        let out = InkPaste.place(
            strokes: clip.strokes, notes: clip.notes, space: clip.space,
            page: page, center: center, targetAspect: pageAspect(page: page), xRange: session.inkEditXRange,
            layers: Set(session.inkLayers.map(\.id)), fallbackLayer: session.activeLayerID ?? InkLayer.defaultID,
            types: Set(session.noteTypes.map(\.id)))
        guard !out.strokes.isEmpty || !out.notes.isEmpty else { return }
        session.inkEdit("Paste", kind: .paste) {
            session.strokes.append(contentsOf: out.strokes)
            session.textNotes.append(contentsOf: out.notes)
        }
#if os(macOS)
        app.pointerTool = .lasso
#else
        tool = .lasso
#endif
        var sel = LassoSelection(page: page, strokeIDs: Set(out.strokes.map(\.id)), noteIDs: Set(out.notes.map(\.id)),
                                 bounds: .null)
        sel.bounds = lassoBounds(sel)
        lassoSelection = sel
    }
}
