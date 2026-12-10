import CoreGraphics
import Foundation

/// 框选选中的东西**怎么改数据**：命中 / 平移 / 缩放 / 删除，两种坐标空间各一套。
/// Mac 本机（阅读区、草稿纸视图）与平板（`AppModel` 收到的 `lassoMove` / `lassoScale` / `clip`）四条路都调这里——
/// 原来四份各写一遍，改一份漏一份就是「平板上还有这个 bug」（清理方案 T7）。
///
/// - 页内：坐标是页内归一化，笔迹 x 夹在 `xRange`（画板模式放宽到页边）、y 与文字注解夹在页内；
///   平移先经 `InkEdit.fitTranslation` 整体夹位移 = 刚性，撞边只停住、不压扁。
/// - 画布（草稿纸 / 画板）：画布点，无界不夹。
///
/// 只碰数组；撤销记账（`inkEdit` / `scratchEdit`）、软边界、镜像由调用方在外面包。
public enum InkSelection {

    // MARK: 页内

    /// 选区在某页上命中的笔迹（只认可见图层）与文字注解。
    public static func hits(_ region: LassoRegion, strokes: [InkStroke], notes: [TextNote], page: Int,
                            visibleLayers: Set<UUID>) -> (strokes: Set<UUID>, notes: Set<UUID>) {
        var s = Set<UUID>(), n = Set<UUID>()
        for st in strokes where st.page == page && visibleLayers.contains(st.layerId) && region.hits(st) { s.insert(st.id) }
        for note in notes where note.page == page && region.hits(note) { n.insert(note.id) }
        return (s, n)
    }

    /// 选中项的外框（页内归一化）：笔迹与注解分开给（平移夹取两者的边界不同），`.null` = 没有这一类。
    public static func bounds(strokes: [InkStroke], notes: [TextNote], page: Int,
                              strokeIDs: Set<UUID>, noteIDs: Set<UUID>) -> (ink: CGRect, notes: CGRect) {
        var ink = CGRect.null, nb = CGRect.null
        for st in strokes where st.page == page && strokeIDs.contains(st.id) { ink = ink.union(st.bounds() ?? .null) }
        for n in notes where n.page == page && noteIDs.contains(n.id) { nb = nb.union(n.anchor) }
        return (ink, nb)
    }

    /// 一次页内编辑的结果：改过的那一类给出新数组，没动的为 nil——调用方只写回非 nil 的那份
    /// （`@Published` 数组哪怕原样写回也会通知一轮：整页重画 + 落库对账 + 平板镜像比对）。
    public struct PageEdit {
        public var strokes: [InkStroke]?
        public var notes: [TextNote]?
        public var isEmpty: Bool { strokes == nil && notes == nil }
    }

    /// 刚性平移选中项。返回结果与夹过之后实际用的位移；什么都没动（没选中、位移夹成 0）返回 nil。
    public static func translate(strokes: [InkStroke], notes: [TextNote], page: Int,
                                 strokeIDs: Set<UUID>, noteIDs: Set<UUID>,
                                 dx rawDx: Double, dy rawDy: Double,
                                 xRange: ClosedRange<Double>) -> (edit: PageEdit, dx: Double, dy: Double)? {
        let b = bounds(strokes: strokes, notes: notes, page: page, strokeIDs: strokeIDs, noteIDs: noteIDs)
        guard !b.ink.isNull || !b.notes.isNull else { return nil }
        let (dx, dy) = InkEdit.fitTranslation(dx: rawDx, dy: rawDy, inkBounds: b.ink, xRange: xRange, noteBounds: b.notes)
        guard dx != 0 || dy != 0 else { return nil }
        let e = PageEdit(
            strokes: b.ink.isNull ? nil : map(strokes, page, strokeIDs) { InkEdit.translated($0, dx: dx, dy: dy, xRange: xRange) },
            notes: b.notes.isNull ? nil : map(notes, page, noteIDs) { InkEdit.translated($0, dx: dx, dy: dy) })
        return (e, dx, dy)
    }

    /// 绕锚点（页内归一化）按轴缩放选中项。比例为 1 或什么都没选中返回 nil。
    public static func scale(strokes: [InkStroke], notes: [TextNote], page: Int,
                             strokeIDs: Set<UUID>, noteIDs: Set<UUID>,
                             anchor a: SIMD2<Double>, sx: Double, sy: Double,
                             xRange: ClosedRange<Double>) -> PageEdit? {
        guard sx > 0, sy > 0, sx != 1 || sy != 1 else { return nil }
        let e = PageEdit(strokes: map(strokes, page, strokeIDs) { InkEdit.scaled($0, anchor: a, sx: sx, sy: sy, xRange: xRange) },
                         notes: map(notes, page, noteIDs) { InkEdit.scaled($0, anchor: a, sx: sx, sy: sy) })
        return e.isEmpty ? nil : e
    }

    /// 删掉选中项。一条都没有返回 nil。
    public static func remove(strokes: [InkStroke], notes: [TextNote], page: Int,
                              strokeIDs: Set<UUID>, noteIDs: Set<UUID>) -> PageEdit? {
        let hitS = strokes.contains { $0.page == page && strokeIDs.contains($0.id) }
        let hitN = notes.contains { $0.page == page && noteIDs.contains($0.id) }
        let e = PageEdit(strokes: hitS ? strokes.filter { !($0.page == page && strokeIDs.contains($0.id)) } : nil,
                         notes: hitN ? notes.filter { !($0.page == page && noteIDs.contains($0.id)) } : nil)
        return e.isEmpty ? nil : e
    }

    /// 把这一页上 id 在集合里的项各换成 `f` 的结果；一项都没换 → nil。
    private static func map<T: OnPage>(_ items: [T], _ page: Int, _ ids: Set<UUID>, _ f: (T) -> T) -> [T]? {
        guard !ids.isEmpty else { return nil }
        var arr = items, any = false
        for i in arr.indices where arr[i].page == page && ids.contains(arr[i].id) {
            arr[i] = f(arr[i])
            any = true
        }
        return any ? arr : nil
    }

    // MARK: 画布（草稿纸 / 画板）

    /// 选区命中的、属于这张纸的笔迹。
    public static func canvasHits(_ region: LassoRegion, strokes: [InkStroke], pad: UUID) -> Set<UUID> {
        Set(strokes.lazy.filter { $0.padId == pad && region.hits($0) }.map(\.id))
    }

    /// 画布上平移选中笔迹（不夹）。位移为 0 或一条都没动返回 nil。
    public static func canvasTranslate(_ strokes: [InkStroke], ids: Set<UUID>, dx: Double, dy: Double) -> [InkStroke]? {
        guard dx != 0 || dy != 0 else { return nil }
        return mapCanvas(strokes, ids: ids) { InkEdit.canvasTranslated($0, dx: dx, dy: dy) }
    }

    /// 画布上绕锚点缩放选中笔迹（不夹，线宽同 `InkEdit.scaledWidth`）。
    public static func canvasScale(_ strokes: [InkStroke], ids: Set<UUID>,
                                   anchor a: SIMD2<Double>, sx: Double, sy: Double) -> [InkStroke]? {
        guard sx > 0, sy > 0, sx != 1 || sy != 1 else { return nil }
        return mapCanvas(strokes, ids: ids) { InkEdit.canvasScaled($0, anchor: a, sx: sx, sy: sy) }
    }

    /// 画布上的矩形（图片）按同一个缩放变换：两个对角各自变换再取外框。
    public static func canvasScaledRect(_ r: CGRect, anchor a: SIMD2<Double>, sx: Double, sy: Double) -> CGRect {
        let x1 = a.x + (Double(r.minX) - a.x) * sx, x2 = a.x + (Double(r.maxX) - a.x) * sx
        let y1 = a.y + (Double(r.minY) - a.y) * sy, y2 = a.y + (Double(r.maxY) - a.y) * sy
        return CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
    }

    private static func mapCanvas(_ strokes: [InkStroke], ids: Set<UUID>, _ f: (InkStroke) -> InkStroke) -> [InkStroke]? {
        guard !ids.isEmpty else { return nil }
        var arr = strokes, any = false
        for i in arr.indices where ids.contains(arr[i].id) { arr[i] = f(arr[i]); any = true }
        return any ? arr : nil
    }
}

/// 落在某一页上、按 id 认的东西（页内笔迹、文字注解）。
protocol OnPage {
    var id: UUID { get }
    var page: Int { get }
}
extension InkStroke: OnPage {}
extension TextNote: OnPage {}
