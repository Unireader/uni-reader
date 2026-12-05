import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// InkEdit 纯函数测试：rulerSnap（45° 吸附）/ splitStroke（局部擦除切段）/ translated（clamp 平移）。
/// 覆盖：split（全擦/擦中段分两段/擦端点截断/单点段/跨页不串/未命中原样）、
/// rulerSnap（0°/45°/90° 阈值内外、长度保持）、translated（笔迹/文字注解/rect：clamp 0...1、压感与 id 不变）。
/// （由 `spike/ink-edit-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
@Suite struct InkEditTests {
    @Test func inkEdit() throws {

        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }

        /// 笔迹点是 Float（`InkPoint`），包围盒/位移这些 Double 结果也都是从 Float 点算出来的：
        /// 容差一律 1e-6（Float 在 0~2 这段的分辨率 ~1e-7）。纯 Double 的 rulerSnap 那组另传更严的 eps。
        func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }
        func near(_ a: Float, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(Double(a) - b) < eps }
        func ptNear(_ p: SIMD2<Double>, _ x: Double, _ y: Double, _ eps: Double = 1e-9) -> Bool { near(p.x, x, eps) && near(p.y, y, eps) }   // rulerSnap 纯 Double，仍按 1e-9

        let color = InkColor(r: 24, g: 90, b: 210, a: 0.95)

        // ---- rulerSnap ----
        print("rulerSnap（45° 倍数吸附，阈值 7°）")
        let origin = SIMD2<Double>(0.2, 0.5)
        // 恰在 0°：原样（贴合后位置不变）
        check(ptNear(InkEdit.rulerSnap(start: origin, current: SIMD2(0.6, 0.5)), 0.6, 0.5), "0° 恰在线上 → 不动")
        // 0° 阈值内（≈3°）：贴合水平，长度保持（0.3）
        let in0 = InkEdit.rulerSnap(start: origin, current: SIMD2(origin.x + 0.3 * cos(3 * .pi / 180), origin.y + 0.3 * sin(3 * .pi / 180)))
        check(ptNear(in0, origin.x + 0.3, origin.y), "0° 阈值内（3°）→ 贴合水平且长度保持")
        // 0° 阈值外（20°）：原样返回
        let out20 = SIMD2(origin.x + 0.3 * cos(20 * .pi / 180), origin.y + 0.3 * sin(20 * .pi / 180))
        check(ptNear(InkEdit.rulerSnap(start: origin, current: out20), out20.x, out20.y), "0° 阈值外（20°）→ 原样返回")
        // 45° 阈值内（42°）：贴合 45°，长度保持
        let len45 = 0.4
        let in45 = InkEdit.rulerSnap(start: origin, current: SIMD2(origin.x + len45 * cos(42 * .pi / 180), origin.y + len45 * sin(42 * .pi / 180)))
        check(ptNear(in45, origin.x + len45 * cos(.pi / 4), origin.y + len45 * sin(.pi / 4)), "45° 阈值内（42°）→ 贴合 45° 且长度保持")
        // 45° 阈值外（37°，差 8°）：原样返回
        let out37 = SIMD2(origin.x + len45 * cos(37 * .pi / 180), origin.y + len45 * sin(37 * .pi / 180))
        check(ptNear(InkEdit.rulerSnap(start: origin, current: out37), out37.x, out37.y), "45° 阈值外（37°）→ 原样返回")
        // 90° 阈值内（87°）：贴合竖直（向下，y 增）
        let len90 = 0.25
        let in90 = InkEdit.rulerSnap(start: origin, current: SIMD2(origin.x + len90 * cos(87 * .pi / 180), origin.y + len90 * sin(87 * .pi / 180)))
        check(ptNear(in90, origin.x, origin.y + len90), "90° 阈值内（87°）→ 贴合竖直且长度保持")
        // 90° 阈值外（80°）：原样返回
        let out80 = SIMD2(origin.x + len90 * cos(80 * .pi / 180), origin.y + len90 * sin(80 * .pi / 180))
        check(ptNear(InkEdit.rulerSnap(start: origin, current: out80), out80.x, out80.y), "90° 阈值外（80°）→ 原样返回")
        // 自定义阈值：thresholdDeg=10 时 8° 偏差也贴合
        let custom = InkEdit.rulerSnap(start: origin, current: out37, thresholdDeg: 10)
        check(ptNear(custom, origin.x + len45 * cos(.pi / 4), origin.y + len45 * sin(.pi / 4)), "thresholdDeg=10 → 37°(差8°) 贴合 45°")
        // 起点即终点：不崩，原样返回
        check(ptNear(InkEdit.rulerSnap(start: origin, current: origin), origin.x, origin.y), "起点即终点 → 原样返回（不崩）")

        // ---- rulerSnap · aspect（页高/页宽）：吸附的是**看上去**的角度 ----
        // A4 竖版：aspect = √2。页内归一化的「视觉 45°」= (d, d/aspect)，此时应恰好吸附且原样不动。
        let asp = 2.0.squareRoot()
        let d45 = 0.3
        let vis45 = SIMD2(origin.x + d45, origin.y + d45 / asp)
        check(ptNear(InkEdit.rulerSnap(start: origin, current: vis45, aspect: asp), vis45.x, vis45.y, 1e-12),
              "aspect=√2：视觉 45° 恰在线上 → 不动")
        // 视觉 42°（阈值内）→ 贴合视觉 45°，且**视觉长度**保持
        let visLen = 0.3
        func visPt(_ deg: Double, _ len: Double) -> SIMD2<Double> {
            SIMD2(origin.x + len * cos(deg * .pi / 180), origin.y + len * sin(deg * .pi / 180) / asp)
        }
        let snapped42 = InkEdit.rulerSnap(start: origin, current: visPt(42, visLen), aspect: asp)
        check(ptNear(snapped42, visPt(45, visLen).x, visPt(45, visLen).y, 1e-12),
              "aspect=√2：视觉 42° → 贴合视觉 45° 且视觉长度保持")
        // 视觉 30°（差 15°，阈值外）→ 原样返回（不吸附也不改长度）
        let out30 = visPt(30, visLen)
        check(ptNear(InkEdit.rulerSnap(start: origin, current: out30, aspect: asp), out30.x, out30.y),
              "aspect=√2：视觉 30° → 原样返回")
        // 竖直：aspect 不影响 0°/90°（x 或 y 分量为 0），贴合后长度仍是原长
        let vert = InkEdit.rulerSnap(start: origin, current: SIMD2(origin.x + 0.01, origin.y + 0.25), aspect: asp)
        check(ptNear(vert, origin.x, origin.y + 0.25, 1e-3), "aspect=√2：近竖直 → 贴合竖直")
        // aspect ≤ 0（取不到布局的回退）等价 aspect=1
        check(ptNear(InkEdit.rulerSnap(start: origin, current: out20, aspect: 0), out20.x, out20.y),
              "aspect=0 → 回退成 1（同无 aspect 行为）")

        // ---- splitStroke ----
        print("splitStroke（局部擦除切段，擦除点 z 分量 = 页号）")
        // 基准笔画：页 1，x = 0.1...0.9 共 9 点（y=0.5）
        let basePts: [InkPoint] = (1...9).map { InkPoint(Double($0) * 0.1, 0.5, 0.5) }
        let baseLayerID = UUID()   // 非默认图层 id：验证切段不会把笔画悄悄归还给默认图层
        let base = InkStroke(page: 1, color: color, width: 8.5, type: .fountain, points: basePts, layerId: baseLayerID)

        // 1) 全擦：一个半径盖满全笔画的擦除点 → 空
        let allGone = InkEdit.splitStroke(base, erasePts: [SIMD3(0.5, 0.5, 1)], r: 0.5)
        check(allGone.isEmpty, "全命中 → 返回空（整笔消除）")

        // 2) 擦中段：只命中 x=0.5 一点 → 分两段，各 4 点，新 id，字段保留
        let mid = InkEdit.splitStroke(base, erasePts: [SIMD3(0.5, 0.5, 1)], r: 0.06)
        check(mid.count == 2, "擦中段 → 两段")
        check(mid[0].points.count == 4 && mid[1].points.count == 4, "两段各 4 点")
        check(near(mid[0].points.first!.x, 0.1) && near(mid[0].points.last!.x, 0.4)
              && near(mid[1].points.first!.x, 0.6) && near(mid[1].points.last!.x, 0.9), "两段端点正确（0.1-0.4 / 0.6-0.9）")
        check(mid[0].id != base.id && mid[1].id != base.id && mid[0].id != mid[1].id, "切段全部换新 UUID")
        check(mid.allSatisfy { $0.page == 1 && $0.color == color && $0.width == 8.5 && $0.type == .fountain && $0.layerId == baseLayerID }, "切段保留 page/color/width/type/layerId")

        // 3) 擦端点：命中 x=0.1 → 截断为一段（0.2-0.9，8 点）
        let head = InkEdit.splitStroke(base, erasePts: [SIMD3(0.1, 0.5, 1)], r: 0.06)
        check(head.count == 1 && head[0].points.count == 8 && near(head[0].points.first!.x, 0.2), "擦端点 → 截断为一段 8 点")
        let tail = InkEdit.splitStroke(base, erasePts: [SIMD3(0.9, 0.5, 1)], r: 0.06)
        check(tail.count == 1 && tail[0].points.count == 8 && near(tail[0].points.last!.x, 0.8), "擦尾点 → 截断为一段 8 点")

        // 4) 单点段：两端擦除只剩 x=0.5 一个孤立点 → 保留为单点（圆点）笔划
        let single = InkEdit.splitStroke(base, erasePts: [SIMD3(0.25, 0.5, 1), SIMD3(0.75, 0.5, 1)], r: 0.16)
        check(single.count == 1 && single[0].points.count == 1 && near(single[0].points[0].x, 0.5), "孤立单点段保留为圆点笔划")

        // 5) 跨页不串：擦除点在页 2，笔画在页 1 → 原样返回（同 id，对账零变化）
        let cross = InkEdit.splitStroke(base, erasePts: [SIMD3(0.5, 0.5, 2)], r: 0.5)
        check(cross.count == 1 && cross[0].id == base.id && cross[0] == base, "跨页擦除点不命中 → 原样返回（id 不变）")

        // 6) 同页但未命中：距离 > r → 原样返回（同 id）
        let miss = InkEdit.splitStroke(base, erasePts: [SIMD3(0.5, 0.9, 1)], r: 0.06)
        check(miss.count == 1 && miss[0].id == base.id, "同页未命中 → 原样返回（id 不变）")

        // ---- translated ----
        print("translated（平移 + clamp 0...1）")
        let mv = InkStroke(id: base.id, page: 1, color: color, width: 4, type: .ballpoint,
                           points: [SIMD3(0.05, 0.5, 0.3), SIMD3(0.95, 0.9, 0.8)])
        let t1 = InkEdit.translated(mv, dx: 0.2, dy: -0.2)
        check(near(t1.points[0].x, 0.25) && near(t1.points[0].y, 0.3), "正常平移 (0.05,0.5)+ (0.2,-0.2) → (0.25,0.3)")
        check(near(t1.points[1].x, 1.0) && near(t1.points[1].y, 0.7), "x 越上界 clamp 到 1.0")
        let t2 = InkEdit.translated(mv, dx: -0.2, dy: 0.2)
        check(near(t2.points[0].x, 0.0), "x 越下界 clamp 到 0.0")
        check(near(t2.points[1].y, 1.0), "y 越上界 clamp 到 1.0")
        check(near(t1.points[0].z, 0.3) && near(t1.points[1].z, 0.8), "压感 z 不动")
        check(t1.id == mv.id && t1.page == mv.page && t1.width == mv.width && t1.type == mv.type, "id/page/width/type 不变")

        // ---- translated（TextNote：anchor + rects 一起平移，页内 clamp）----
        print("translated（TextNote 平移 + clamp 0...1）")
        let note = TextNote(id: UUID(), page: 2,
                            anchor: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1),
                            quote: "q", text: "t",
                            rects: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
                                    CGRect(x: 0.1, y: 0.26, width: 0.2, height: 0.04)])
        let nt = InkEdit.translated(note, dx: 0.8, dy: -0.15)
        check(near(nt.anchor.minX, 0.9) && near(nt.anchor.maxX, 1.0), "anchor x：0.1+0.8=0.9，maxX clamp 到 1.0（宽度收缩不越界）")
        check(near(nt.anchor.minY, 0.05) && near(nt.anchor.maxY, 0.15), "anchor y：正常平移")
        check(nt.rects.count == 2 && near(nt.rects[0].minY, 0.05) && near(nt.rects[1].maxX, 1.0), "每个 rect 连同平移并 clamp")
        check(nt.id == note.id && nt.page == note.page && nt.quote == note.quote && nt.text == note.text, "id/page/quote/text 不动")
        check(nt.updatedAt > note.updatedAt, "updatedAt bump（对账识别为变更）")
        // 点注解：零尺寸 anchor 平移 + 下界 clamp
        let pin = TextNote(id: UUID(), page: 0, anchor: CGRect(x: 0.05, y: 0.05, width: 0, height: 0), quote: "", text: "p", rects: [])
        let pt0 = InkEdit.translated(pin, dx: -0.2, dy: 0.3)
        check(near(pt0.anchor.minX, 0.0) && near(pt0.anchor.minY, 0.35) && pt0.anchor.width == 0, "点注解零尺寸 anchor 平移 + x clamp 到 0")
        // translatedRect：双向 clamp
        let rr = InkEdit.translatedRect(CGRect(x: 0.9, y: 0.05, width: 0.2, height: 0.1), dx: 0.2, dy: -0.1)
        check(near(rr.minX, 1.0) && rr.width == 0 && near(rr.minY, 0.0), "rect 双向 clamp（贴角收缩为零宽）")

        // ---- scaled（InkStroke：绕 anchor 按轴缩放 + clamp + 线宽几何平均）----
        print("scaled（InkStroke 绕 anchor 缩放 + clamp 0...1）")
        let sc = InkStroke(id: base.id, page: 1, color: color, width: 4, type: .ballpoint,
                           points: [SIMD3(0.2, 0.2, 0.3), SIMD3(0.4, 0.6, 0.8)])
        let anchor = SIMD2<Double>(0.2, 0.2)
        // 绕 anchor 放大 2 倍：anchor 点不动，(0.4,0.6) → (0.2+0.2×2, 0.2+0.4×2) = (0.6,1.0)
        let s2 = InkEdit.scaled(sc, anchor: anchor, sx: 2, sy: 2)
        check(near(s2.points[0].x, 0.2) && near(s2.points[0].y, 0.2), "anchor 上的点缩放后不动")
        check(near(s2.points[1].x, 0.6) && near(s2.points[1].y, 1.0), "(0.4,0.6) 放大 2× → (0.6,1.0)，y 恰贴上界")
        check(near(s2.width, 8.0), "等比 2× → 线宽 ×2（4→8）")
        check(near(s2.points[0].z, 0.3) && near(s2.points[1].z, 0.8), "压感 z 不动")
        check(s2.id == sc.id && s2.page == sc.page && s2.type == sc.type, "id/page/type 不变")
        // 非等比：sx=2, sy=0.5 → 线宽 ×√(2×0.5)=×1 不变
        let sAniso = InkEdit.scaled(sc, anchor: anchor, sx: 2, sy: 0.5)
        check(near(sAniso.points[1].x, 0.6) && near(sAniso.points[1].y, 0.4), "非等比 (sx2,sy0.5)：(0.4,0.6) → (0.6,0.4)")
        check(near(sAniso.width, 4.0), "非等比 (2,0.5) → 线宽 ×√1 不变")
        // clamp：缩小成负数不越下界；放大越 1 clamp
        let sClamp = InkEdit.scaled(sc, anchor: SIMD2(0.8, 0.8), sx: 4, sy: 4)
        check(near(sClamp.points[0].x, 0.0) && near(sClamp.points[0].y, 0.0), "绕 (0.8,0.8) 放大 4× → 双轴 clamp 到 0")
        // 线宽 clamp：极大放大 capped 40，极小 floored 0.5
        check(InkEdit.scaled(sc, anchor: anchor, sx: 20, sy: 20).width == 40, "线宽上界 clamp 40")
        check(InkEdit.scaled(sc, anchor: anchor, sx: 0.05, sy: 0.05).width == 0.5, "线宽下界 clamp 0.5")

        // ---- scaled（TextNote：anchor + rects 一起缩放，页内 clamp）----
        print("scaled（TextNote 缩放 + clamp 0...1）")
        let sNote = TextNote(id: UUID(), page: 2,
                             anchor: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.1),
                             quote: "q", text: "t",
                             rects: [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.04)])
        let sn = InkEdit.scaled(sNote, anchor: SIMD2(0.4, 0.4), sx: 2, sy: 2)
        check(near(sn.anchor.minX, 0.4) && near(sn.anchor.maxX, 0.8) && near(sn.anchor.maxY, 0.6), "anchor 绕自身左上角放大 2×")
        check(sn.rects.count == 1 && near(sn.rects[0].width, 0.4) && near(sn.rects[0].height, 0.08), "rect 同缩放")
        check(sn.id == sNote.id && sn.page == sNote.page && sn.quote == sNote.quote && sn.text == sNote.text, "id/page/quote/text 不动")
        check(sn.updatedAt > sNote.updatedAt, "updatedAt bump（对账识别为变更）")
        let snClamp = InkEdit.scaled(sNote, anchor: SIMD2(0.0, 0.0), sx: 4, sy: 4)
        check(near(snClamp.anchor.maxX, 1.0) && near(snClamp.anchor.maxY, 1.0), "绕原点放大 → maxX/maxY clamp 到 1")
        // scaledRect：绕 anchor 缩放 + clamp
        let sr = InkEdit.scaledRect(CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), anchor: SIMD2(0.5, 0.5), sx: 3, sy: 0.5)
        check(near(sr.minX, 0.5) && near(sr.maxX, 1.0) && near(sr.height, 0.1), "scaledRect：x 放大 3× clamp、y 缩 0.5×")

        // ---- pointInPolygon（射线法；边界算内）----
        print("pointInPolygon（自由框选命中）")
        let quad = [SIMD2(0.1, 0.1), SIMD2(0.5, 0.1), SIMD2(0.5, 0.5), SIMD2(0.1, 0.5)]
        check(InkEdit.pointInPolygon(SIMD2(0.3, 0.3), polygon: quad), "方形：内部点 → true")
        check(!InkEdit.pointInPolygon(SIMD2(0.6, 0.3), polygon: quad), "方形：右侧外部点 → false")
        check(!InkEdit.pointInPolygon(SIMD2(0.3, 0.6), polygon: quad), "方形：下方外部点 → false")
        check(InkEdit.pointInPolygon(SIMD2(0.5, 0.3), polygon: quad), "边界上的点 → true（框线擦到算选中）")
        // 凹多边形（U 形）：凹槽内的点不在多边形内
        let concave = [SIMD2(0.0, 0.0), SIMD2(0.6, 0.0), SIMD2(0.6, 0.6), SIMD2(0.4, 0.6),
                       SIMD2(0.4, 0.2), SIMD2(0.2, 0.2), SIMD2(0.2, 0.6), SIMD2(0.0, 0.6)]
        check(InkEdit.pointInPolygon(SIMD2(0.1, 0.4), polygon: concave), "凹多边形：实体内点 → true")
        check(!InkEdit.pointInPolygon(SIMD2(0.3, 0.4), polygon: concave), "凹多边形：凹槽内点 → false")
        check(InkEdit.pointInPolygon(SIMD2(0.3, 0.1), polygon: concave), "凹多边形：顶部横梁内点 → true")
        // 退化：< 3 点恒 false
        check(!InkEdit.pointInPolygon(SIMD2(0.3, 0.3), polygon: [SIMD2(0.1, 0.1), SIMD2(0.5, 0.5)]), "两点多边形 → false")

        // ---- bounds / fitTranslation（刚性平移：整团位移先夹再平移，撞边界只停不变形）----
        // 🔴 这一块钉的是用户 2026-08-30 报的「画板模式下框选移动把笔迹压缩了」：
        // 逐点 clamp 的 translated 单独用时，越界那一头会被摁成一条线；fitTranslation 先夹位移就不会。
        print("bounds / fitTranslation（框选整团平移不变形）")
        func stroke(_ pts: [InkPoint]) -> InkStroke {
            InkStroke(page: 1, color: color, width: 4, type: .ballpoint, points: pts)
        }
        check(InkEdit.bounds([]).isNull, "空集 → .null（union 时是中性元）")
        check(InkEdit.bounds([stroke([])]).isNull, "无点的笔画 → .null")
        let bb = InkEdit.bounds([stroke([SIMD3(1.2, 0.3, 1), SIMD3(1.8, 0.5, 1)]), stroke([SIMD3(1.4, 0.2, 1)])])
        check(near(bb.minX, 1.2) && near(bb.maxX, 1.8) && near(bb.minY, 0.2) && near(bb.maxY, 0.5),
              "整团都在页外（x>1）时包围盒按点算，不被页角撑大")
        // 画板模式：一团位于页边 1.2...1.8 的笔迹想右移 0.5，但 x 上限只有 2.0 → 位移夹到 0.2
        let canvasRange = -8.0...9.0
        let far = InkEdit.bounds([stroke([SIMD3(1.2, 0.3, 1), SIMD3(1.8, 0.5, 1)])])
        let f1 = InkEdit.fitTranslation(dx: 0.5, dy: 0, inkBounds: far, xRange: -2.0...2.0)
        check(near(f1.dx, 0.2) && near(f1.dy, 0), "撞上界：位移被夹成 0.2（不是把 1.8 那头摁在 2.0）")
        let moved = InkEdit.translated(stroke([SIMD3(1.2, 0.3, 1), SIMD3(1.8, 0.5, 1)]),
                                       dx: f1.dx, dy: f1.dy, xRange: -2.0...2.0)
        check(near(moved.points[1].x - moved.points[0].x, 0.6), "夹过位移再平移：两点间距仍是 0.6（形状不变）")
        // 反例存档：不夹位移直接平移 = 压扁（这就是那个 bug）
        let squashed = InkEdit.translated(stroke([SIMD3(1.2, 0.3, 1), SIMD3(1.8, 0.5, 1)]),
                                          dx: 0.5, dy: 0, xRange: -2.0...2.0)
        check(near(squashed.points[1].x - squashed.points[0].x, 0.3), "反例：不夹位移直接平移，间距 0.6 → 0.3（被压扁）")
        // 画板区间够宽时原样通过
        let f2 = InkEdit.fitTranslation(dx: 0.5, dy: 0, inkBounds: far, xRange: canvasRange)
        check(near(f2.dx, 0.5), "区间够宽 → 位移原样通过")
        // y 恒按页内 0...1 夹（页边只横向延伸）
        let f3 = InkEdit.fitTranslation(dx: 0, dy: 0.8, inkBounds: far, xRange: canvasRange)
        check(near(f3.dy, 0.5), "y 上界：0.5 的 maxY 最多再走 0.5")
        let f4 = InkEdit.fitTranslation(dx: 0, dy: -0.9, inkBounds: far, xRange: canvasRange)
        check(near(f4.dy, -0.3), "y 下界：0.3 的 minY 最多再走 -0.3")
        // 注解与笔迹同选：注解按页内 0...1 定界，取交集（注解不能被拖出页）
        let f5 = InkEdit.fitTranslation(dx: 0.5, dy: 0, inkBounds: InkEdit.bounds([stroke([SIMD3(0.1, 0.5, 1)])]),
                                        xRange: canvasRange,
                                        noteBounds: CGRect(x: 0.7, y: 0.5, width: 0.2, height: 0.05))
        check(near(f5.dx, 0.1), "同选注解时取交集：注解 maxX 0.9 只能再走 0.1")
        // 只有注解（无笔迹）
        let f6 = InkEdit.fitTranslation(dx: -0.5, dy: 0, inkBounds: .null, xRange: canvasRange,
                                        noteBounds: CGRect(x: 0.2, y: 0.5, width: 0.2, height: 0.05))
        check(near(f6.dx, -0.2), "只选中注解：按注解自己的页内界夹")
        // 两类都没有 → 原样返回（调用方自己 guard）
        let f7 = InkEdit.fitTranslation(dx: 0.3, dy: 0.3, inkBounds: .null, xRange: canvasRange)
        check(near(f7.dx, 0.3) && near(f7.dy, 0.3), "无选中项 → 位移原样返回")
        // 退化：选中集比可写区间还宽 → 不夹（保形优先，逐点 clamp 兜底）
        let wide = InkEdit.bounds([stroke([SIMD3(-3, 0.3, 1), SIMD3(3, 0.5, 1)])])
        let f8 = InkEdit.fitTranslation(dx: 0.5, dy: 0, inkBounds: wide, xRange: -1.0...1.0)
        check(near(f8.dx, 0.5), "选中集比区间还宽 → 不夹，原样返回")

        print("\n\(pass) passed, \(fail) failed")
    }
}
