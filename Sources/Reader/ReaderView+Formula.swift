import AppKit
import UniCore

/// 框选的笔迹识别成公式（`HANDWRITING-MATH-PLAN.md §9`）：两条路——用户自己填的视觉接口（结果进面板，可改、可插成文字笔记；
/// 请求里带上这一页的文字帮着辨认，§9.5），或把图交给这扇窗的 Agent（回答在 Agent 面板里）。入口在阅读区右键菜单，选中集里有笔迹才出现。
extension ReaderView {
    /// 框选选中集里的笔迹（只算笔迹，不算一起选中的文字笔记）。
    var lassoStrokes: [InkStroke] {
        guard session.openPadID == nil, let sel = lassoSelection else { return [] }
        return session.strokes.filter { $0.page == sel.page && sel.strokeIDs.contains($0.id) }
    }

    /// 选中的笔迹画成给模型看的图；没有笔迹 / 页还没装好 = nil。
    func lassoFormulaImage() -> Data? {
        guard let sel = lassoSelection, let size = session.pageSize(sel.page) else { return nil }
        return FormulaInkImage.png(strokes: lassoStrokes, pageSize: size)
    }

    /// 带给模型帮着辨认的上下文：框选所在那一页的文字（`FormulaContext`，§9.5）。来源与拖选文字是同一份——
    /// 有 OCR 文本层用它，没有用 PDF 自带的文字；整页放不下时只带离框选最近的那一段。这一页没有文字 = nil。
    func lassoFormulaHint() -> String? {
        guard let sel = lassoSelection else { return nil }
        let runs = pageBoxHits(page: sel.page, box: CGRect(x: 0, y: 0, width: 1, height: 1)).map {
            TextRun(text: $0.text, x: $0.rect.minX, y: $0.rect.minY, w: $0.rect.width, h: $0.rect.height)
        }
        let text = FormulaContext.pageText(runs, near: sel.bounds)
        return text.isEmpty ? nil : text
    }

    /// 右键菜单里的两项（选中集里没有笔迹 = 空）。
    func formulaMenuItems() -> [NSMenuItem] {
        guard !lassoStrokes.isEmpty else { return [] }
        var items: [NSMenuItem] = [ClosureMenuItem(L("Recognize as Formula…")) { [weak self] in self?.recognizeLassoFormula() }]
        if AgentPanelModel.shared.canAttach(from: session.id) {
            let name = AgentPanelModel.shared.agentName(for: session.id)
            items.append(ClosureMenuItem(String(format: L("Ask %@ to Recognize the Formula"), name)) { [weak self] in self?.askAgentToRecognizeLassoFormula() })
        }
        return items
    }

    /// 走视觉接口：没配过先问要不要去设置；配好了开结果面板，面板自己去识别。
    func recognizeLassoFormula() {
        guard let sel = lassoSelection, let png = lassoFormulaImage() else { return }
        guard let client = FormulaRecognitionSettings.client() else {
            Alerts.confirm(L("Set up a vision model first"),
                           message: L("Formula recognition sends the handwriting to a model that accepts images. Fill in its address and model name in Settings › Agent."),
                           confirm: L("Open Settings…"), in: window) { SettingsWindowController.show(tab: .agent) }
            return
        }
        let page = sel.page, bounds = sel.bounds, ids = sel.strokeIDs
        let hint = lassoFormulaHint()
        presentSheet(FormulaSheetController(.init(
            image: png,
            recognize: { try await client.recognize(png: png, hint: hint) },
            onInsert: { [weak self] latex, deleteInk in
                self?.dismissSheet()
                self?.insertFormulaNote(latex, page: page, bounds: bounds, deleting: deleteInk ? ids : [])
            },
            onCancel: { [weak self] in self?.dismissSheet() })))
    }

    /// 识别结果存成一条文字笔记，落在那块笔迹的右上角；`deleting` 非空 = 连带删掉这些笔迹（各是一步撤销）。
    func insertFormulaNote(_ latex: String, page: Int, bounds: CGRect, deleting ids: Set<UUID>) {
        let anchor = CGRect(x: min(max(bounds.maxX, 0), 1), y: min(max(bounds.minY, 0), 1), width: 0, height: 0)
        session.inkEdit("Note", kind: .note) {
            session.textNotes.append(TextNote(page: page, anchor: anchor, quote: "", text: "$$\n" + latex + "\n$$", rects: []))
        }
        if !ids.isEmpty {
            session.deleteInk(page: page, strokeIDs: ids, noteIDs: [])
            clearLassoSelection()
        }
    }

    /// 交给 Agent：图 + 一句话放进这扇窗的 Agent 输入框，用户看一眼再发。
    func askAgentToRecognizeLassoFormula() {
        guard let sel = lassoSelection, let png = lassoFormulaImage() else { return }
        var from = "handwriting the user selected"
        if !session.title.isEmpty { from += " in \"\(session.title)\"" }
        from += ", page \(PageNo.external(sel.page))"
        let image = AgentImage(data: png, mimeType: "image/png", caption: L("Selected handwriting"), note: from + ".")
        let note = "The attached image is " + from + ". Transcribe it into LaTeX and answer with the formula in a $$ … $$ block; "
            + "mention anything you could not read. Use the unireader MCP tools only if you need the page for context."
        let name = AgentPanelModel.shared.agentName(for: session.id)
        if !AgentPanelModel.shared.prepare(text: L("Please turn this handwriting into LaTeX."), note: note, images: [image], from: session.id) {
            let alert = NSAlert()
            alert.messageText = String(format: L("%@ is not available."), name)
            Alerts.present(alert, in: window)
        }
    }
}
