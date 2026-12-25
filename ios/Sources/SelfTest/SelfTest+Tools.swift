#if DEBUG
import SwiftUI
import UIKit
import UniCore
import UniStore

/// 选字手柄、框选、图层。都在样书第 10 页上做；做完页面上的笔迹数和做之前一样（后面的「重开后都在」要数）。
extension SelfTest {
    /// 平板上书库和内容并排，26 的书库栏是浮在内容上面的：内容要从它右边开始，不然左边一截被盖住。手机上（一层层推入）不用查。
    func besideLibrary(_ v: UIView, _ what: String) {
        guard let split = v.window?.rootViewController as? UISplitViewController, !split.isCollapsed, split.displayMode != .secondaryOnly,
              let library = split.viewController(for: .primary)?.view else { return }
        let edge = library.convert(library.bounds, to: nil).maxX, left = v.convert(v.bounds, to: nil).minX
        check(edge > 100 && left >= edge - 0.5, "\(what)没被书库盖住", "书库到 \(edge)，内容从 \(left) 起")
    }

    /// 拖选区两端的手柄。
    func handles(_ r: ReaderView) async {
        let h = r.overlay.selectionHandles
        func at(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint { r.displayPoint(ofDoc: r.docPoint(page: 9, nx: nx / 595, ny: ny / 842)) }
        // 页面靠下的行也要选中手指底下的那个词（iOS 版 PDFKit 的下标不数换行符，不换算的话越往下错得越多）
        for l in [2, 15, 29] {
            r.pickWord(atDoc: r.docPoint(page: 9, nx: 75 / 595, ny: CGFloat(118 + l * 22) / 842))
            let word = r.selection?.text ?? "没选中", at = r.selection?.rects[9]?.first?.midY ?? 0
            check(word == "Line" && abs(at * 842 - CGFloat(118 + l * 22)) < 8, "长按第 \(l) 行的词，选中的就是它", "\(word)，在 y=\(at * 842)")
        }
        r.pickWord(atDoc: r.docPoint(page: 9, nx: 0.9, ny: 0.97))
        check(r.selection == nil, "长按空白处不选字", r.selection?.text ?? "")
        r.pickWord(atDoc: r.docPoint(page: 9, nx: 75 / 595, ny: 162 / 842))   // 第 2 行的「Line」
        check(h.lines.isEmpty, "长按没松手时不出手柄")
        r.selectedWord = nil
        check(h.lines.count == 1, "松手后出手柄", "\(h.lines.count) 行")
        await pause(0.3)
        shot("5b-选字手柄")
        guard let word = h.lines.first else { return }
        let end = CGPoint(x: word.maxX, y: word.maxY + 4), start = CGPoint(x: word.minX, y: word.minY - 4)
        check(h.handle(at: end)?.start == false && h.handle(at: start)?.start == true, "两头各自认得出")
        check(h.hitTest(CGPoint(x: word.maxX + 120, y: word.maxY + 120), with: nil) == nil, "手柄以外的触摸透给页面")

        // 终点往下拖两行
        r.handleDragged(.began, start: false, at: end)
        r.handleDragged(.changed, start: false, at: at(300, 162 + 44 + 8))
        let down = r.selection?.text ?? ""
        check(down.hasPrefix("Line 2") && down.contains("Line 4"), "终点往下拖：起点不动、选到落点那行", down)
        // 接着拖过起点到上面去：两头对调，原来的起点变成终点
        r.handleDragged(.changed, start: false, at: at(100, 118 + 8))
        let up = r.selection?.text ?? ""
        check(up.contains("Line 1 of") && !up.contains("Line 3"), "拖过起点：两头对调", up)
        r.handleDragged(.ended, start: false, at: at(100, 126))
        check(r.handleDrag == nil && r.selection != nil, "松手后选区留着")

        // 起点拖到屏幕下边：页面自己往下滚，选区跟着长
        r.pickWord(atDoc: r.docPoint(page: 9, nx: 75 / 595, ny: 162 / 842))
        r.selectedWord = nil
        let y = r.scrollView.contentOffset.y, before = r.selection?.text.count ?? 0
        if let w = h.lines.first {
            r.handleDragged(.began, start: false, at: CGPoint(x: w.maxX, y: w.maxY))
            r.handleDragged(.changed, start: false, at: CGPoint(x: r.bounds.midX, y: r.bounds.height - r.scrollView.adjustedContentInset.bottom - 5))
            await pause(0.5)
            check(r.scrollView.contentOffset.y > y + 30, "停在下边：页面跟着滚", "滚了 \(r.scrollView.contentOffset.y - y)")
            check((r.selection?.text.count ?? 0) > before + 200, "选区跟着长", "\(r.selection?.text.count ?? 0) 字")
            r.handleDragged(.ended, start: false, at: .zero)
        }
        await pause(0.2)
        check(r.frameLink == nil || r.follower.isActive, "松手后不再每帧刷新")
        r.editMenu?.dismissMenu()
        r.clearSelection()
        check(h.lines.isEmpty, "清掉选区后手柄收起")
        r.scrollView.contentOffset.y = y
        r.maybeEmit(final: true)
        await pause(0.2)
    }

    /// 圈选 → 移动 → 缩放 → 复制粘贴 → 删除，每步都能撤销。
    func lasso(_ r: ReaderView, ws: WorkspaceManager, doc: String) async {
        let s = r.session, count = s.strokes.count
        func p(_ nx: CGFloat, _ ny: CGFloat) -> ReaderView.InkSample { .init(at: r.docPoint(page: 9, nx: nx, ny: ny), pressure: 0.5, isPencil: false) }
        func drag(_ pts: [CGPoint], cancelled: Bool = false) {   // 屏幕点
            let s = pts.map { ReaderView.InkSample(at: r.docPoint(ofDisplay: $0), pressure: 0.5, isPencil: false) }
            _ = r.beginStroke([s[0]])
            for x in s.dropFirst() { r.moveStroke([x]) }
            r.endStroke(cancelled: cancelled)
        }
        r.tool = .lasso
        // 圈住 y≈0.6 那一笔（0.65 / 0.7 的在圈外）
        _ = r.beginStroke([p(0.1, 0.57)])
        for q in [(0.85, 0.57), (0.85, 0.625), (0.1, 0.625), (0.1, 0.58)] { r.moveStroke([p(q.0, q.1)]) }
        r.endStroke(cancelled: false)
        guard let sel = r.lassoSelection, let box = r.lassoDisplayBox(sel) else { check(false, "圈中一笔"); return }
        check(sel.strokeIDs.count == 1 && !r.overlay.lassoBox.isHidden, "圈中一笔", "\(sel.strokeIDs.count) 笔")
        r.editMenu?.dismissMenu()
        await pause(0.3)
        shot("6a-框选")
        let id = sel.strokeIDs.first
        func y0() -> Double { Double(s.strokes.first { $0.id == id }?.points.first?.y ?? -1) }
        func w() -> Double {
            let xs = s.strokes.first { $0.id == id }?.points.map { Double($0.x) } ?? []
            return (xs.max() ?? 0) - (xs.min() ?? 0)
        }
        let y = y0(), wide = w(), mid = CGPoint(x: box.midX, y: box.midY), page = r.displayPageRect(9)
        drag([mid, CGPoint(x: mid.x, y: mid.y + 10), CGPoint(x: mid.x, y: mid.y + page.height * 0.1)])
        check(abs(y0() - y - 0.1) < 0.002, "按住框里拖：移动", "\(y) → \(y0())")
        if let b = r.lassoSelection.flatMap(r.lassoDisplayBox) {
            drag([CGPoint(x: b.maxX + 12, y: b.midY), CGPoint(x: b.maxX, y: b.midY), CGPoint(x: b.midX, y: b.midY)])
            check(abs(w() / wide - 0.5) < 0.03, "手指落在手柄旁边也抓得住：缩到一半宽", "\(w() / wide)")
        }
        drag([CGPoint(x: mid.x, y: mid.y + page.height * 0.1), CGPoint(x: mid.x, y: mid.y - 40)], cancelled: true)
        check(abs(y0() - y - 0.1) < 0.002 && r.lassoGhostOffset == .zero, "第二根手指落下：这次移动作废")
        r.performUndo(redo: false)
        r.performUndo(redo: false)
        check(abs(y0() - y) < 0.0001 && abs(w() - wide) < 0.0001 && r.lassoSelection == nil, "撤销两步：回到原位原大小")

        _ = r.beginStroke([p(0.1, 0.57)])
        for q in [(0.85, 0.57), (0.85, 0.625), (0.1, 0.625), (0.1, 0.58)] { r.moveStroke([p(q.0, q.1)]) }
        r.endStroke(cancelled: false)
        check(r.copyLassoSelection() && InkClipboard.hasInk(), "拷贝选中的笔迹")
        r.cursorDoc = r.docPoint(page: 9, nx: 0.5, ny: 0.85)
        r.pasteInk()
        check(s.strokes.count == count + 1 && r.lassoSelection?.strokeIDs.count == 1, "粘贴出一份并选中", "\(s.strokes.count) 笔")
        r.deleteLassoSelection()
        check(s.strokes.count == count && r.lassoSelection == nil, "删掉选中的")
        r.editMenu?.dismissMenu()
        r.tool = .read
        check(r.overlay.lassoBox.isHidden, "切走工具后选中框收起")
        check(await wait { ((try? ws.store?.inkRows(documentId: doc, kind: InkStroke.noteKind)) ?? []).count == count }, "框选改动落库")
    }

    /// 几个面板弹得出来、收得回去（样子看截图）。
    func panels(_ vc: ReaderViewController) async {
        vc.ink.setTool(.lasso)
        await pause(0.4)
        shot("6b-工具条")
        let open: [(String, () -> Void)] = [
            ("6c-图层", { vc.ink.presentTool(LayersViewController(session: vc.session), from: nil) }),
            ("6d-笔", { vc.ink.editPen(from: nil) }),
            ("6e-橡皮", { vc.ink.presentTool(EraserEditorViewController(), from: nil) }),
            ("6f-设置", { vc.present(UIHostingController(rootView: SettingsView()), animated: true) }),
        ]
        for (name, show) in open {
            show()
            check(await wait { vc.presentedViewController?.isBeingPresented == false && vc.presentedViewController != nil }, "弹出面板：\(name)")
            await pause(0.3)
            shot(name)
            await withCheckedContinuation { c in vc.dismiss(animated: false) { c.resume() } }
        }
        vc.ink.setTool(.read)
        await pause(0.3)
    }

    /// 新建 / 隐藏 / 排序 / 删除（删之前先进回收站）。
    func layers(_ r: ReaderView, ws: WorkspaceManager, doc: String) async throws {
        let s = r.session, count = s.strokes.count, first = s.activeLayerID
        s.addInkLayer()
        guard let new = s.inkLayers.last else { return }
        check(s.inkLayers.count == 2 && s.activeLayerID == new.id, "新建图层并设为当前")
        r.tool = .write
        _ = r.beginStroke([.init(at: r.docPoint(page: 9, nx: 0.3, ny: 0.9), pressure: 0.5, isPencil: false)])
        r.moveStroke([.init(at: r.docPoint(page: 9, nx: 0.6, ny: 0.9), pressure: 0.5, isPencil: false)])
        r.endStroke(cancelled: false)
        r.tool = .read
        check(s.strokes.last?.layerId == new.id, "写的字落在当前图层")
        check(await wait { r.groups[9]?.ink.strokes.count == count + 1 }, "新图层的笔迹画出来")
        s.toggleInkLayer(new.id)
        check(await wait { r.groups[9]?.ink.strokes.count == count }, "隐藏图层：它的笔迹不画", "\(r.groups[9]?.ink.strokes.count ?? -1)")
        s.toggleInkLayer(new.id)
        s.moveInkLayer(from: 1, toOffset: 0)
        check(s.inkLayers.first?.id == new.id && s.inkLayers.map(\.sortOrder) == [0, 1], "拖动排序", "\(s.inkLayers.map(\.sortOrder))")
        s.updateInkLayer(new.id, name: "  ", colorKey: "red")
        check(s.inkLayers.first?.name == new.name, "名字留空不改")
        _ = await wait { ((try? ws.store?.inkRows(documentId: doc, kind: InkStroke.noteKind)) ?? []).count == count + 1 }
        let trash = ws.folder.map { Trash.scan(in: $0).count } ?? -1
        if let l = s.inkLayers.first { try s.removeInkLayer(l) }
        check(s.inkLayers.count == 1 && s.strokes.count == count && s.activeLayerID == first, "删除图层，连同它的笔迹")
        check((ws.folder.map { Trash.scan(in: $0).count } ?? -1) == trash + 1, "删之前进了回收站")
        if let l = s.inkLayers.first { try s.removeInkLayer(l) }
        check(s.inkLayers.count == 1, "只剩一层时不删")
    }
}
#endif
