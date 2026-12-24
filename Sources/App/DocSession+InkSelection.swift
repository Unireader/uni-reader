import CoreGraphics
import Foundation
import UniCore

/// 框选选中项的改动，**四条路径共用**（Mac 阅读区 / 草稿纸视图、平板页内 / 纸上，清理方案 T7）：
/// 算法在 `InkSelection`（纯函数），这里只包撤销记账，并且只把真改了的那份数组写回
/// （`@Published` 原样写回也会通知一轮）。页边软边界、平板镜像都跟着数组的订阅走，调用方不用补。
extension DocSession {

    /// 真源在别处时，改动要发出去的数是单精度的：本机也按同一个数算，两边结果才一模一样。
    private func wired(_ v: Double) -> Double { remoteEdits == nil ? v : Double(Float(v)) }

    /// 框选编辑（移动 / 缩放 / 粘贴）的合法 x 区间：画板模式取硬上限（软边界提交后会自己长上来），否则页内。
    var inkEditXRange: ClosedRange<Double> {
        CanvasMargin.xRange(margin: canvasMode ? CanvasMargin.limit : 0)
    }

    // MARK: 页内

    /// 选区在某页命中的笔迹（可见图层）与文字注解。
    func inkHits(_ region: LassoRegion, page: Int) -> (strokes: Set<UUID>, notes: Set<UUID>) {
        InkSelection.hits(region, strokes: strokes, notes: textNotes, page: page, visibleLayers: visibleLayerIDs)
    }

    /// 刚性平移（进撤销栈）。返回实际用的位移；没动返回 nil。
    @discardableResult
    func moveInk(page: Int, strokeIDs: Set<UUID>, noteIDs: Set<UUID>, dx: Double, dy: Double) -> (dx: Double, dy: Double)? {
        let dx = wired(dx), dy = wired(dy)
        remoteEdits?.willEdit(.move(dx: dx, dy: dy), page: page, strokes: strokeIDs, notes: noteIDs)
        defer { remoteEdits?.didEdit() }
        guard let r = InkSelection.translate(strokes: strokes, notes: textNotes, page: page,
                                             strokeIDs: strokeIDs, noteIDs: noteIDs, dx: dx, dy: dy,
                                             xRange: inkEditXRange) else { return nil }
        inkEdit("Move", kind: .move) { apply(r.edit) }
        return (r.dx, r.dy)
    }

    /// 绕锚点（页内归一化）缩放（进撤销栈）。返回是否动了。
    @discardableResult
    func scaleInk(page: Int, strokeIDs: Set<UUID>, noteIDs: Set<UUID>, anchor: SIMD2<Double>, sx: Double, sy: Double) -> Bool {
        let anchor = SIMD2(wired(anchor.x), wired(anchor.y)), sx = wired(sx), sy = wired(sy)
        remoteEdits?.willEdit(.scale(anchor: anchor, sx: sx, sy: sy), page: page, strokes: strokeIDs, notes: noteIDs)
        defer { remoteEdits?.didEdit() }
        guard let e = InkSelection.scale(strokes: strokes, notes: textNotes, page: page, strokeIDs: strokeIDs,
                                         noteIDs: noteIDs, anchor: anchor, sx: sx, sy: sy, xRange: inkEditXRange)
        else { return false }
        inkEdit("Resize", kind: .scale) { apply(e) }
        return true
    }

    /// 删除（进撤销栈）。返回是否删了东西。
    @discardableResult
    func deleteInk(page: Int, strokeIDs: Set<UUID>, noteIDs: Set<UUID>) -> Bool {
        guard let e = InkSelection.remove(strokes: strokes, notes: textNotes, page: page,
                                          strokeIDs: strokeIDs, noteIDs: noteIDs) else { return false }
        inkEdit("Delete", kind: .delete) { apply(e) }
        return true
    }

    private func apply(_ e: InkSelection.PageEdit) {
        if let s = e.strokes { strokes = s }
        if let n = e.notes { textNotes = n }
    }

    // MARK: 画布（草稿纸 / 画板）：id 可以是笔迹，也可以是画板上的图

    /// 选区命中的、这张纸上的笔迹（平板与 Mac 共用；图的命中规则只在 Mac 视图里，平板框选不碰图）。
    func scratchHits(_ region: LassoRegion, pad: UUID) -> Set<UUID> {
        InkSelection.canvasHits(region, strokes: scratchStrokes, pad: pad)
    }

    /// 平移选中的笔迹 / 图（画布点，不夹；进撤销栈）。返回是否动了。
    @discardableResult
    func moveScratch(ids: Set<UUID>, dx: Double, dy: Double) -> Bool {
        guard dx != 0 || dy != 0 else { return false }
        let dx = wired(dx), dy = wired(dy)
        remoteEdits?.willEdit(.move(dx: dx, dy: dy), page: 0, strokes: ids, notes: [])
        defer { remoteEdits?.didEdit() }
        return editScratch("Move", kind: .move, ids: ids,
                           strokes: { InkSelection.canvasTranslate($0, ids: ids, dx: dx, dy: dy) },
                           rect: { $0.offsetBy(dx: dx, dy: dy) })
    }

    /// 绕锚点缩放选中的笔迹 / 图（画布点；进撤销栈）。返回是否动了。
    @discardableResult
    func scaleScratch(ids: Set<UUID>, anchor a: SIMD2<Double>, sx: Double, sy: Double) -> Bool {
        guard sx > 0, sy > 0, sx != 1 || sy != 1 else { return false }
        let a = SIMD2(wired(a.x), wired(a.y)), sx = wired(sx), sy = wired(sy)
        remoteEdits?.willEdit(.scale(anchor: a, sx: sx, sy: sy), page: 0, strokes: ids, notes: [])
        defer { remoteEdits?.didEdit() }
        return editScratch("Resize", kind: .scale, ids: ids,
                           strokes: { InkSelection.canvasScale($0, ids: ids, anchor: a, sx: sx, sy: sy) },
                           rect: { InkSelection.canvasScaledRect($0, anchor: a, sx: sx, sy: sy) })
    }

    /// 删除选中的笔迹 / 图（进撤销栈）。返回是否删了东西。
    @discardableResult
    func deleteScratch(ids: Set<UUID>) -> Bool {
        let hitS = scratchStrokes.contains { ids.contains($0.id) }
        let hitI = boardImages.contains { ids.contains($0.id) }
        guard hitS || hitI else { return false }
        scratchEdit("Delete", kind: .delete) {
            if hitS { scratchStrokes.removeAll { ids.contains($0.id) } }
            if hitI { boardImages.removeAll { ids.contains($0.id) } }
        }
        return true
    }

    private func editScratch(_ label: String, kind: InkPatch.Kind, ids: Set<UUID>,
                             strokes f: ([InkStroke]) -> [InkStroke]?, rect g: (CGRect) -> CGRect) -> Bool {
        let newStrokes = f(scratchStrokes)
        var images = boardImages, movedImage = false
        for i in images.indices where ids.contains(images[i].id) {
            images[i].rect = g(images[i].rect)
            images[i].updatedAt = .now
            movedImage = true
        }
        guard newStrokes != nil || movedImage else { return false }
        scratchEdit(label, kind: kind) {
            if let newStrokes { scratchStrokes = newStrokes }
            if movedImage { boardImages = images }
        }
        return true
    }
}
