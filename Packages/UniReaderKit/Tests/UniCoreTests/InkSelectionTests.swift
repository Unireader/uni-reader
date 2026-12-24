import CoreGraphics
import Foundation
import Testing
@testable import UniCore

/// 清理方案 T7：框选几何（`LassoGeometry`）、选区（`LassoRegion`）、选中项改数据（`InkSelection`）、
/// 擦除（`InkEdit.erase`）、尺子落点、线宽、画板同步位置、图钉落点、线上笔迹解编。
/// 这些原来在 Mac 阅读区 / 草稿纸视图与平板两条路径里各写一份（四条路径），现在都调这一份。
@Suite struct InkSelectionTests {
    let color = InkColor(r: 0, g: 0, b: 0, a: 1)

    func stroke(_ pts: [(Double, Double)], page: Int = 0, layer: UUID = InkLayer.defaultID, pad: UUID? = nil,
                width: Double = 2) -> InkStroke {
        InkStroke(page: page, color: color, width: width, points: pts.map { InkPoint($0.0, $0.1, 0.5) },
                  layerId: layer, padId: pad)
    }

    func note(_ r: CGRect, page: Int = 0, rects: [CGRect] = [], pin: CGPoint? = nil) -> TextNote {
        TextNote(page: page, anchor: r, quote: "", text: "x", rects: rects, pin: pin)
    }

    // MARK: LassoGeometry

    @Test func displayBoxPadsAndKeepsMinimum() {
        let b = LassoGeometry.displayBox(content: CGRect(x: 100, y: 100, width: 50, height: 20))
        #expect(b == CGRect(x: 94, y: 94, width: 62, height: 32))
        // 零尺寸（点注解）撑到最小边长，围着中心
        let z = LassoGeometry.displayBox(content: CGRect(x: 10, y: 10, width: 0, height: 0))
        #expect(z == CGRect(x: 2, y: 2, width: 16, height: 16))
    }

    @Test func handleHitAndBeginMode() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 60)
        #expect(LassoGeometry.handle(at: CGPoint(x: 103, y: 4), box: box) == .tr)
        #expect(LassoGeometry.handle(at: CGPoint(x: 50, y: 61), box: box) == .b)
        #expect(LassoGeometry.handle(at: CGPoint(x: 50, y: 30), box: box) == nil)
        #expect(LassoGeometry.beginMode(at: CGPoint(x: 0, y: 0), box: box) == .scale(.tl))
        #expect(LassoGeometry.beginMode(at: CGPoint(x: 50, y: 30), box: box) == .move)
        #expect(LassoGeometry.beginMode(at: CGPoint(x: -7, y: 45), box: box) == .move)    // 框外 8 点内也算拖框
        #expect(LassoGeometry.beginMode(at: CGPoint(x: -9, y: 45), box: box) == nil)
        #expect(LassoGeometry.shouldAppend(CGPoint(x: 3, y: 0), after: .zero))
        #expect(!LassoGeometry.shouldAppend(CGPoint(x: 2, y: 2), after: .zero))
    }

    /// iOS：手指按不准小圆点，手柄命中放大；按在框内时又不能让手柄占满整个小框。
    @Test func touchBeginMode() {
        let box = CGRect(x: 0, y: 0, width: 200, height: 160)
        func mode(_ x: CGFloat, _ y: CGFloat, _ b: CGRect) -> LassoDragMode? { LassoGeometry.beginModeTouch(at: CGPoint(x: x, y: y), box: b) }
        #expect(mode(-14, -14, box) == .scale(.tl))     // 框外 20 点
        #expect(mode(220, 80, box) == .scale(.r))
        #expect(mode(-30, 80, box) == nil)
        #expect(mode(100, 80, box) == .move)
        // 细长的一行字：框内离上下边都近，照样能拖着移动
        let thin = CGRect(x: 0, y: 0, width: 200, height: 24)
        #expect(mode(60, 12, thin) == .move)
        #expect(mode(100, 12, thin) == .move)
        #expect(mode(100, 40, thin) == .scale(.b))
        // 两个手柄都够得着时取近的（Mac 那条取排在前面的）
        #expect(mode(200, -5, CGRect(x: 180, y: 0, width: 22, height: 22)) == .scale(.tr))
    }

    @Test func scaleRatios() throws {
        let box = CGRect(x: 0, y: 0, width: 100, height: 50)
        // 角默认等比：取变化幅度更大的一轴
        let c = try #require(LassoGeometry.scale(handle: .br, box: box, current: CGPoint(x: 150, y: 60), freeAspect: false))
        #expect(c.sx == 1.5 && c.sy == 1.5)
        // ⇧ 两轴各自
        let f = try #require(LassoGeometry.scale(handle: .br, box: box, current: CGPoint(x: 150, y: 60), freeAspect: true))
        #expect(f.sx == 1.5 && abs(f.sy - 1.2) < 1e-9)
        // 边中点单轴
        let e = try #require(LassoGeometry.scale(handle: .r, box: box, current: CGPoint(x: 50, y: 999), freeAspect: false))
        #expect(e.sx == 0.5 && e.sy == 1)
        let t = try #require(LassoGeometry.scale(handle: .t, box: box, current: CGPoint(x: 999, y: -50), freeAspect: false))
        #expect(t.sx == 1 && t.sy == 2)   // 锚点在底边 y = 50，拖到 -50 = 两倍高
        // 夹 0.05…20
        let big = try #require(LassoGeometry.scale(handle: .r, box: box, current: CGPoint(x: 1e6, y: 0), freeAspect: false))
        #expect(big.sx == 20)
        let neg = try #require(LassoGeometry.scale(handle: .r, box: box, current: CGPoint(x: -500, y: 0), freeAspect: false))
        #expect(neg.sx == 0.05)
        // 分母 ≤ 1 算不出比例
        #expect(LassoGeometry.scale(handle: .b, box: CGRect(x: 0, y: 0, width: 100, height: 1), current: CGPoint(x: 0, y: 9),
                                    freeAspect: false) == nil)
    }

    @Test func ghostTransform() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 50)
        let s = LassoScale(sx: 2, sy: 2, handle: .br)   // 锚点 = 左上角
        #expect(LassoGeometry.ghostPoint(CGPoint(x: 10, y: 10), box: box, offset: .zero, scale: s) == CGPoint(x: 20, y: 20))
        #expect(LassoGeometry.ghostPoint(CGPoint(x: 10, y: 10), box: box, offset: CGSize(width: 5, height: -3), scale: nil)
                == CGPoint(x: 15, y: 7))
        let g = LassoGeometry.ghostHandles(box: box, offset: .zero, scale: s)
        #expect(g.frame == CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(g.handles.count == 8)
        // 左手柄往右拖过锚点 = 镜像，外框仍是正的
        let m = LassoGeometry.ghostHandles(box: box, offset: .zero, scale: LassoScale(sx: 0.05, sy: 1, handle: .l))
        #expect(m.frame.minX >= 0 && m.frame.width > 0)
    }

    // MARK: LassoRegion

    @Test func regionParsesPolygonOrRect() {
        let poly = LassoRegion(["poly": [0, 0, 1, 0, 1, 1, 0, 1].map { NSNumber(value: $0) }])
        #expect(poly.polygon?.count == 4)
        #expect(poly.contains(SIMD2(0.5, 0.5)))
        // 奇数个数丢掉尾巴；少于 3 点退回矩形
        let rect = LassoRegion(["poly": [NSNumber(value: 0), NSNumber(value: 0)],
                                "x0": NSNumber(value: 0.6), "y0": NSNumber(value: 0.6),
                                "x1": NSNumber(value: 0.2), "y1": NSNumber(value: 0.2)])
        #expect(rect.polygon == nil)
        #expect(rect.rect.minX == 0.2 && abs(rect.rect.width - 0.4) < 1e-12)
        // 注解：矩形按相交，多边形按锚点中心
        let n = note(CGRect(x: 0.55, y: 0.55, width: 0.2, height: 0.2))
        #expect(rect.hits(n))
        let tri = LassoRegion(polygon: [SIMD2(0, 0), SIMD2(0.6, 0), SIMD2(0, 0.6)])
        #expect(!tri.hits(n))
    }

    // MARK: InkSelection 页内

    @Test func pageHitsRespectPageAndLayer() {
        let hidden = UUID()
        let a = stroke([(0.1, 0.1), (0.2, 0.2)])
        let b = stroke([(0.1, 0.1)], page: 1)
        let c = stroke([(0.15, 0.15)], layer: hidden)
        let n = note(CGRect(x: 0.1, y: 0.1, width: 0, height: 0))
        let r = LassoRegion(polygon: [SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(0.5, 0.5), SIMD2(0, 0.5)])
        let h = InkSelection.hits(r, strokes: [a, b, c], notes: [n], page: 0, visibleLayers: [InkLayer.defaultID])
        #expect(h.strokes == [a.id])
        #expect(h.notes == [n.id])
    }

    @Test func translateIsRigidAtEdge() throws {
        let strokes = [stroke([(0.8, 0.5), (0.9, 0.6)])]
        let notes = [note(CGRect(x: 0.7, y: 0.5, width: 0.05, height: 0.05))]
        let ids = Set(strokes.map(\.id)), nids = Set(notes.map(\.id))
        let r = try #require(InkSelection.translate(strokes: strokes, notes: notes, page: 0, strokeIDs: ids, noteIDs: nids,
                                                    dx: 0.5, dy: 0, xRange: 0...1))
        #expect(abs(r.dx - 0.1) < 1e-6)   // 撞右边停住
        let xs = try #require(r.edit.strokes)[0].points.map(\.x)
        #expect(abs(Double(xs[1] - xs[0]) - 0.1) < 1e-6)   // 形状不变（没被逐点摁扁）
        #expect(abs(Double(try #require(r.edit.notes)[0].anchor.minX) - 0.8) < 1e-6)
        // 只选了笔迹：注解那份是 nil（调用方不写回）
        let onlyInk = try #require(InkSelection.translate(strokes: strokes, notes: notes, page: 0, strokeIDs: ids, noteIDs: [],
                                                          dx: -0.1, dy: 0, xRange: 0...1))
        #expect(onlyInk.edit.notes == nil && onlyInk.edit.strokes != nil)
        // 放宽的 x 区间（画板模式）能挪出页
        let r2 = try #require(InkSelection.translate(strokes: strokes, notes: [], page: 0, strokeIDs: ids, noteIDs: [],
                                                     dx: 0.5, dy: 0, xRange: -1...2))
        #expect(abs(r2.dx - 0.5) < 1e-9)
        // 没选中 / 夹成 0 → nil
        #expect(InkSelection.translate(strokes: strokes, notes: notes, page: 0, strokeIDs: [], noteIDs: [],
                                       dx: 0.1, dy: 0, xRange: 0...1) == nil)
        let atEdge = try #require(r.edit.strokes)
        #expect(InkSelection.translate(strokes: atEdge, notes: [], page: 0, strokeIDs: ids, noteIDs: [],
                                       dx: 0.3, dy: 0, xRange: 0...1) == nil)
        // 别的页上同 id 不会被动
        let other = [stroke([(0.1, 0.1)], page: 1)]
        #expect(InkSelection.translate(strokes: other, notes: [], page: 0, strokeIDs: [other[0].id], noteIDs: [],
                                       dx: 0.1, dy: 0, xRange: 0...1) == nil)
    }

    @Test func scaleAndRemove() throws {
        let strokes = [stroke([(0.2, 0.2), (0.4, 0.4)], width: 4), stroke([(0.9, 0.9)])]
        let notes = [note(CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1))]
        let ids: Set = [strokes[0].id], nids = Set(notes.map(\.id))
        #expect(InkSelection.scale(strokes: strokes, notes: notes, page: 0, strokeIDs: ids, noteIDs: nids,
                                   anchor: SIMD2(0.2, 0.2), sx: 1, sy: 1, xRange: 0...1) == nil)
        let e = try #require(InkSelection.scale(strokes: strokes, notes: notes, page: 0, strokeIDs: ids, noteIDs: nids,
                                                anchor: SIMD2(0.2, 0.2), sx: 2, sy: 2, xRange: 0...1))
        let s2 = try #require(e.strokes), n2 = try #require(e.notes)
        #expect(abs(s2[0].points[1].x - 0.6) < 1e-6)
        #expect(s2[0].width == 8)
        #expect(s2[1].points[0].x == 0.9)   // 没选中的不动
        #expect(abs(Double(n2[0].anchor.minX) - 0.4) < 1e-9)
        let r = try #require(InkSelection.remove(strokes: s2, notes: n2, page: 0, strokeIDs: ids, noteIDs: nids))
        #expect(r.strokes?.count == 1 && r.notes?.isEmpty == true)
        #expect(InkSelection.remove(strokes: [strokes[1]], notes: [], page: 0, strokeIDs: ids, noteIDs: nids) == nil)
        // 只删笔迹：注解那份是 nil
        #expect(InkSelection.remove(strokes: strokes, notes: notes, page: 0, strokeIDs: ids, noteIDs: [])?.notes == nil)
    }

    // MARK: InkSelection 画布

    @Test func canvasOpsDoNotClamp() throws {
        let pad = UUID(), other = UUID()
        var strokes = [stroke([(10, 10), (20, 20)], pad: pad), stroke([(15, 15)], pad: other)]
        let r = LassoRegion(polygon: [SIMD2(0, 0), SIMD2(30, 0), SIMD2(30, 30), SIMD2(0, 30)])
        let ids = InkSelection.canvasHits(r, strokes: strokes, pad: pad)
        #expect(ids == [strokes[0].id])
        strokes = try #require(InkSelection.canvasTranslate(strokes, ids: ids, dx: -100, dy: 0))
        #expect(strokes[0].points[0].x == -90)
        #expect(InkSelection.canvasTranslate(strokes, ids: ids, dx: 0, dy: 0) == nil)
        #expect(InkSelection.canvasTranslate(strokes, ids: [UUID()], dx: 1, dy: 0) == nil)
        strokes = try #require(InkSelection.canvasScale(strokes, ids: ids, anchor: SIMD2(-90, 10), sx: 3, sy: 1))
        #expect(strokes[0].points[1].x == -60)
        #expect(strokes[1].points[0].x == 15)
        #expect(InkSelection.canvasScaledRect(CGRect(x: 0, y: 0, width: 10, height: 10), anchor: SIMD2(10, 10), sx: -1, sy: 2)
                == CGRect(x: 10, y: -10, width: 10, height: 20))
    }

    // MARK: 擦除

    @Test func eraseBothModes() throws {
        let hidden = UUID()
        let a = stroke([(0.1, 0.5), (0.2, 0.5), (0.3, 0.5)])
        let b = stroke([(0.2, 0.52)], layer: hidden)
        let c = stroke([(0.2, 0.5)], page: 1)
        let all = [a, b, c]
        let es = [InkPoint(0.2, 0.5, 0)]   // z = 页号 0
        func include(_ s: InkStroke) -> Bool { s.page == 0 && s.layerId == InkLayer.defaultID }
        let whole = try #require(InkEdit.erase(all, points: es, radius: 0.03, wholeStroke: true, include: include))
        #expect(whole.map(\.id) == [b.id, c.id])   // 隐藏图层、别的页不被擦
        let part = try #require(InkEdit.erase(all, points: es, radius: 0.03, wholeStroke: false, include: include))
        #expect(part.count == 4)   // a 切成两段 + b + c
        #expect(part.filter { $0.page == 0 && $0.layerId == InkLayer.defaultID }.map { $0.points.count } == [1, 1])
        // 擦不到返回 nil
        #expect(InkEdit.erase(all, points: [InkPoint(0.9, 0.9, 0)], radius: 0.03, wholeStroke: true, include: include) == nil)
        #expect(InkEdit.erase(all, points: [InkPoint(0.9, 0.9, 0)], radius: 0.03, wholeStroke: false, include: include) == nil)
        #expect(InkEdit.erase(all, points: [], radius: 0.03, wholeStroke: false, include: include) == nil)
    }

    /// 外框预筛只是省算：与逐条逐点算距离的结果完全相同（随机 200 组）。
    @Test func erasePrefilterMatchesBruteForce() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let strokes = (0..<12).map { _ in
                stroke((0..<Int.random(in: 1...6, using: &rng)).map { _ in
                    (Double.random(in: 0...1, using: &rng), Double.random(in: 0...1, using: &rng))
                })
            }
            let es = (0..<Int.random(in: 1...4, using: &rng)).map { _ in
                InkPoint(Double.random(in: 0...1, using: &rng), Double.random(in: 0...1, using: &rng), 0)
            }
            let r = Double.random(in: 0.01...0.2, using: &rng)
            // 不预筛的整笔擦：任一点命中删整条
            let r2 = Float(r * r)
            let brute = strokes.filter { st in
                !st.points.contains { p in es.contains { e in (p.x - e.x) * (p.x - e.x) + (p.y - e.y) * (p.y - e.y) <= r2 } }
            }
            let got = InkEdit.erase(strokes, points: es, radius: r, wholeStroke: true) { _ in true } ?? strokes
            #expect(got.map(\.id) == brute.map(\.id))
            // 局部擦：逐条 splitStroke 的点集与预筛后的一致
            let bruteParts = strokes.flatMap { InkEdit.splitStroke($0, erasePts: es, r: r) }.map(\.points)
            let gotParts = (InkEdit.erase(strokes, points: es, radius: r, wholeStroke: false) { _ in true } ?? strokes).map(\.points)
            #expect(gotParts == bruteParts)
        }
    }

    // MARK: 尺子 / 线宽 / 外框

    @Test func lineToKeepsPeakPressure() throws {
        let pts = [InkPoint(0, 0, 0.8), InkPoint(1, 1, 0.3)]
        let next = try #require(InkEdit.lineTo(pts, InkPoint(2, 2, 0.05)))
        #expect(next == [InkPoint(0, 0, 0.8), InkPoint(2, 2, 0.8)])
        #expect(InkEdit.lineTo([], InkPoint(1, 1, 1)) == nil)
        #expect(InkEdit.scaledWidth(4, sx: 4, sy: 1) == 8)
        #expect(InkEdit.scaledWidth(4, sx: 0.0001, sy: 0.0001) == 0.5)
        #expect(InkEdit.scaledWidth(30, sx: 4, sy: 4) == 40)
    }

    @Test func strokeBoundsPadding() throws {
        let s = stroke([(1, 2), (5, 3)])
        #expect(s.bounds() == CGRect(x: 1, y: 2, width: 4, height: 1))
        #expect(s.bounds(padding: 2) == CGRect(x: -1, y: 0, width: 8, height: 5))
        #expect(stroke([]).bounds() == nil)
        #expect(stroke([]).normalizedBounds == .zero)
        #expect(InkEdit.bounds([stroke([]), s]) == CGRect(x: 1, y: 2, width: 4, height: 1))
        #expect(InkEdit.bounds([]).isNull)
    }

    // MARK: 画板同步位置

    @Test func boardAnchorRoundTrip() throws {
        let l = BoardLayout(width: 595, height: 842, count: 5)
        for y in stride(from: -300.0, through: 5000, by: 137) {
            for z in [0.5, 1, 2.25] {
                let a = try #require(l.anchor(viewportY: y, zoom: z, anchorLine: 84))
                #expect((0..<5).contains(a.page))
                let back = l.viewportY(page: a.page, frac: a.frac, zoom: z, anchorLine: 84)
                #expect(abs(back - y) < 1e-9)
            }
        }
        // 首页之上夹到第 0 页（比例为负）、末页之下夹到最后一页
        #expect(l.anchor(viewportY: -1000, zoom: 1, anchorLine: 0)?.page == 0)
        #expect(l.anchor(viewportY: 1e6, zoom: 1, anchorLine: 0)?.page == 4)
        #expect(BoardLayout(width: 1, height: 1, count: 0).anchor(viewportY: 0, zoom: 1, anchorLine: 0) == nil)
        #expect(l.anchor(viewportY: 0, zoom: 0, anchorLine: 0) == nil)
    }

    // MARK: 图钉

    @Test func pinPlacement() {
        let size = CGSize(width: 200, height: 300)
        // 选区批注：末端右侧
        let sel = note(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05), rects: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)])
        #expect(PinGeometry.note(sel, size: size) == CGPoint(x: 0.3 * 200 + 9, y: 0.1 * 300 + 7))
        // 拖过的用 pin
        var pinned = sel
        pinned.pin = CGPoint(x: 0.5, y: 0.5)
        #expect(PinGeometry.note(pinned, size: size) == CGPoint(x: 100, y: 150))
        // 点批注落在锚点，夹在 12 / 10 边距里
        let pt = note(CGRect(x: 0, y: 1, width: 0, height: 0))
        #expect(PinGeometry.note(pt, size: size) == CGPoint(x: 12, y: 290))
        // 拖动夹取
        #expect(PinGeometry.clampDrag(CGSize(width: -500, height: 500), center: CGPoint(x: 50, y: 50), size: size)
                == CGSize(width: -38, height: 240))
        // 回顾点同一处往下错开
        let p0 = PinGeometry.review(frac: 0.5, slot: 0, pin: CGSize(width: 10, height: 10), size: size)
        let p1 = PinGeometry.review(frac: 0.5, slot: 1, pin: CGSize(width: 10, height: 10), size: size)
        #expect(p1.y - p0.y == 12 && p0.x == 9)
        #expect(PinGeometry.reviewSlotKey(page: 3, frac: 0.5) == PinGeometry.reviewSlotKey(page: 3, frac: 0.502))
        #expect(PageAspect.of(CGSize(width: 0, height: 5)) == PageAspect.fallback)
        #expect(PageAspect.of(CGSize(width: 2, height: 3)) == 1.5)
    }

    // MARK: 线上

    @Test func wireRoundTrip() {
        let s = stroke([(0.25, 0.5)])
        let d = InkWire.dicts([s], withPage: true)
        #expect(d[0]["page"] as? Int == 0)
        #expect(InkWire.dicts([s], withPage: false)[0]["page"] == nil)
        let pts = (d[0]["pts"] as? [[Float]])?.map { $0.map { NSNumber(value: $0) } }
        #expect(InkWire.points(pts) == s.points)
        #expect(InkWire.points([[NSNumber(value: 1)]]) == [InkPoint(1, 0, 0.5)])
        #expect(InkWire.points("x").isEmpty)
        #expect(InkWire.flag(["redo": true], "redo"))
        #expect(InkWire.flag(["redo": NSNumber(value: 1)], "redo"))
        #expect(!InkWire.flag([:], "redo"))
    }
}
