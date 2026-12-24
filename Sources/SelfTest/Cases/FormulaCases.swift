#if DEBUG
import AppKit
import UniCore

/// 框选的笔迹识别成公式（`HANDWRITING-MATH-PLAN.md §9`）在阅读区这一侧：右键菜单什么时候有那两项、选中的笔迹画得出图、
/// 结果存成文字笔记落在笔迹旁边、要删笔迹时一起删、每一步都能撤销。识别本身（发请求、结果面板）在模块测试与界面测试里。
@MainActor
enum FormulaCases {
    static func formula(_ x: SelfTestContext) async throws {
        let app = x.app, s = x.s, rv = try x.rv()
        _ = await x.goto(page: 12)
        let page = s.currentPageIndex
        let notes0 = s.textNotes.count
        let had = x.inkSnapshot()
        defer { rv.clearLassoSelection() }

        let layer = s.activeLayerID ?? InkLayer.defaultID
        func line(_ y: Double) -> InkStroke {
            InkStroke(page: page, color: .defaultInk, width: 2, type: .ballpoint,
                      points: (0..<12).map { InkPoint(0.30 + Double($0) * 0.02, y + Double($0 % 3) * 0.004, 0.5) }, layerId: layer)
        }
        let a = line(0.40), b = line(0.44)
        s.inkEdit("Draw", kind: .draw) { s.strokes += [a, b] }

        // 没有选中集 / 选中集里没有笔迹：菜单里没有这两项
        rv.clearLassoSelection()
        x.check(rv.formulaMenuItems().isEmpty, "没框选：没有「识别为公式」")
        rv.lassoSelection = LassoSelection(page: page, strokeIDs: [], noteIDs: [], bounds: .zero)
        x.check(rv.formulaMenuItems().isEmpty && rv.lassoFormulaImage() == nil, "选中集里没有笔迹：没有这两项、也出不了图")

        // 框住两笔
        let box = InkEdit.bounds([a, b])
        rv.lassoSelection = LassoSelection(page: page, strokeIDs: [a.id, b.id], noteIDs: [], bounds: box)
        let items = rv.formulaMenuItems()
        x.check(items.first?.title == L("Recognize as Formula…"), "框住笔迹：第一项是「识别为公式…」（\(items.map(\.title))）")
        let menu = rv.readerContextMenu(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                           windowNumber: rv.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                                           clickCount: 1, pressure: 0)!)
        x.check(menu?.items.contains { $0.title == L("Recognize as Formula…") } ?? false, "右键菜单里有这一项")
        let png = rv.lassoFormulaImage()
        let rep = png.flatMap { NSBitmapImageRep(data: $0) }
        x.check(rep.map { max($0.pixelsWide, $0.pixelsHigh) == Int(FormulaInkImage.maxSide) } ?? false,
                "选中的笔迹画成了图，长边 \(Int(FormulaInkImage.maxSide)) 像素（\(rep.map { "\($0.pixelsWide)×\($0.pixelsHigh)" } ?? "没有")）")

        // 存成文字笔记：落在笔迹右上角，笔迹还在
        rv.insertFormulaNote("x^2+y^2", page: page, bounds: box, deleting: [])
        let n1 = s.textNotes.last
        x.check(s.textNotes.count == notes0 + 1 && n1?.text == "$$\nx^2+y^2\n$$", "多了一条文字笔记，正文是排成公式的一块")
        x.check(n1.map { abs($0.anchor.minX - box.maxX) < 1e-6 && abs($0.anchor.minY - box.minY) < 1e-6 && $0.page == page } ?? false,
                "落在那块笔迹的右上角")
        x.check(s.strokes.contains { $0.id == a.id } && s.strokes.contains { $0.id == b.id }, "没让删：笔迹还在")
        app.undoInk(in: s, redo: false)
        x.check(s.textNotes.count == notes0, "撤销一步：笔记没了")

        // 这次连笔迹一起删
        rv.lassoSelection = LassoSelection(page: page, strokeIDs: [a.id, b.id], noteIDs: [], bounds: box)
        rv.insertFormulaNote("\\int_0^1 x\\,dx", page: page, bounds: box, deleting: [a.id, b.id])
        x.check(s.textNotes.count == notes0 + 1, "又多了一条")
        x.check(!s.strokes.contains { $0.id == a.id || $0.id == b.id }, "让删：两笔都没了")
        x.check(rv.lassoSelection == nil, "选中集跟着清掉")
        app.undoInk(in: s, redo: false)
        x.check(s.strokes.contains { $0.id == a.id } && s.strokes.contains { $0.id == b.id }, "撤销一步：笔迹回来")
        app.undoInk(in: s, redo: false)
        x.check(s.textNotes.count == notes0, "再撤一步：笔记没了")

        // 收尾：把一开始加的两笔撤掉，库里回到原样
        app.undoInk(in: s, redo: false)
        try? await Task.sleep(for: .milliseconds(300))
        x.check(x.inkSnapshot() == had, "做完库里的笔迹回到原样")

        // 没配过接口：不开面板，先说去设置（这里只核对「没配好」的判断）
        let d = UserDefaults.standard
        let url0 = d.string(forKey: FormulaRecognitionSettings.urlKey), model0 = d.string(forKey: FormulaRecognitionSettings.modelKey)
        d.removeObject(forKey: FormulaRecognitionSettings.urlKey)
        d.removeObject(forKey: FormulaRecognitionSettings.modelKey)
        x.check(FormulaRecognitionSettings.client() == nil, "地址和模型名都没填：算没配好")
        d.set(url0, forKey: FormulaRecognitionSettings.urlKey)
        d.set(model0, forKey: FormulaRecognitionSettings.modelKey)
    }
}
#endif
