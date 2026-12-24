#if DEBUG
import UIKit
import UniCore
import UniStore

/// 草稿纸：新建、垫着的页面、写 / 擦 / 撤销、平移缩放与惯性、框选、纸样、返回再开。
extension SelfTest {
    func scratch(_ vc: ReaderViewController, ws: WorkspaceManager, doc: String) async {
        let s = vc.session, inPage = s.strokes.count
        guard let r = vc.reader else { return }
        r.onNewPad(9, 0.3, 0.4)
        func top() -> ScratchPadViewController? { vc.navigationController?.topViewController as? ScratchPadViewController }
        guard await wait(5, { top()?.canvas.didPlace == true && top()?.canvas.window != nil }), let pad = top() else { check(false, "新建草稿纸并打开"); return }
        let c = pad.canvas, id = pad.padID
        check(s.openPadID == id && s.scratchPads.count == 1, "新建草稿纸并打开")
        await pause(0.6)
        let mid = CGPoint(x: c.bounds.midX, y: c.bounds.midY)
        check(abs(c.vp.toCanvas(mid).x) < 1 && abs(c.vp.toCanvas(mid).y) < 1, "打开时画布原点在正中")
        c.tool = .write
        func draw(_ pts: [CGPoint], cancelled: Bool = false) {
            _ = c.beginStroke([(pts[0], 0.5, false)])
            for p in pts.dropFirst() { c.moveStroke([(p, 0.5, false)]) }
            c.endStroke(cancelled: cancelled)
        }
        func line(_ y: CGFloat) -> [CGPoint] { (0...40).map { CGPoint(x: mid.x - 80 + CGFloat($0) * 4, y: mid.y + y + sin(CGFloat($0) / 4) * 6) } }
        draw(line(-60)); draw(line(0)); draw(line(60))
        check(c.strokes.count == 3 && c.strokes.allSatisfy { $0.padId == id && $0.points.count == 41 }, "写了三笔", "\(c.strokes.map(\.points.count))")
        check(s.strokes.count == inPage, "纸上的笔迹不算到书页上")
        draw(line(100), cancelled: true)
        check(c.strokes.count == 3 && s.scratchLive == nil, "第二根手指落下：这一笔作废")
        func rows() -> Int { ((try? ws.store?.inkRows(documentId: doc, kind: InkStroke.scratchNoteKind)) ?? []).count }
        check(await wait { rows() == 3 }, "笔迹落库", "\(rows()) 行")
        await pause(0.5)
        shot("10a-草稿纸")

        // 平移 / 缩放：手指下的内容不跑
        let hold = c.vp.toCanvas(CGPoint(x: 100, y: 200))
        c.zoomBy(2, at: CGPoint(x: 100, y: 200))
        let now = c.vp.toCanvas(CGPoint(x: 100, y: 200))
        check(abs(c.vp.zoom - 2) < 0.001 && hypot(now.x - hold.x, now.y - hold.y) < 0.01, "缩放以手指处为中心")
        c.moveBy(CGPoint(x: 30, y: -40))
        check(abs(c.vp.toCanvas(CGPoint(x: 130, y: 160)).x - hold.x) < 0.01, "平移跟手")
        c.moveBy(CGPoint(x: 1e6, y: 1e6))
        check(c.vp.origin.x > -1e4 && c.vp.origin.y > -1e4, "滑不丢：不会一路滑到找不回来的地方", "\(c.vp.origin)")
        c.recenter()
        check(await wait { !c.isMoving && abs(c.vp.toCanvas(mid).x) < 1 && c.vp.zoom == 1 }, "回中")

        // 擦与撤销
        c.tool = .erase
        _ = c.beginStroke([(line(0)[20], 0.5, false)])
        c.endStroke(cancelled: false)
        check(c.strokes.count == 4, "从中间擦断一笔", "\(c.strokes.count) 条")
        c.undoStep(redo: false)
        check(c.strokes.count == 3 && s.strokes.count == inPage, "撤销擦除（只动纸上的）")

        // 框选：圈中一笔、挪走、撤销
        c.tool = .lasso
        draw([CGPoint(x: mid.x - 100, y: mid.y - 80), CGPoint(x: mid.x + 100, y: mid.y - 80), CGPoint(x: mid.x + 100, y: mid.y - 35),
              CGPoint(x: mid.x - 100, y: mid.y - 35), CGPoint(x: mid.x - 100, y: mid.y - 70)])
        check(c.lassoSel?.ids.count == 1, "圈中一笔", "\(c.lassoSel?.ids.count ?? 0)")
        let picked = c.lassoSel?.ids.first
        func y0() -> Double { Double(c.strokes.first { $0.id == picked }?.points.first?.y ?? 0) }
        let y = y0()
        draw([CGPoint(x: mid.x, y: mid.y - 60), CGPoint(x: mid.x, y: mid.y - 80), CGPoint(x: mid.x, y: mid.y - 110)])
        check(abs(y0() - y + 50) < 0.5, "按住框里拖：移动", "\(y) → \(y0())")
        c.undoStep(redo: false)
        check(abs(y0() - y) < 0.01 && c.lassoSel == nil, "撤销移动")

        // 纸样
        if let i = s.scratchPads.firstIndex(where: { $0.id == id }) { s.scratchPads[i].bg = ScratchPad.paperPalette[1].color; s.scratchPads[i].pattern = .grid }
        check(await wait { c.backgroundColor == ScratchPad.paperPalette[1].color.nsColor }, "换纸色当场生效")

        // 返回：书还开着，页面上有图钉；再开笔迹都在
        vc.navigationController?.popViewController(animated: false)
        check(await wait { s.openPadID == nil && r.pins[id] != nil && !vc.docTab.closed }, "返回：书还开着，页面上有草稿纸的图钉")
        await pause(0.3)
        vc.openPad(id)
        check(await wait { top()?.canvas.strokes.count == 3 }, "再打开：笔迹都在")
        await pause(0.6)
        s.removeScratchPad(id: id)
        check(await wait { top() == nil && s.scratchPads.isEmpty && s.scratchStrokes.isEmpty }, "删掉这张纸：界面退回书上，笔迹一起删")
        check(await wait { rows() == 0 }, "库里也删干净", "\(rows()) 行")
        await pause(0.4)
    }
}
#endif
