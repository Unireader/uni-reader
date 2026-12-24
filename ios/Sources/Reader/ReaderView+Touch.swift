import PDFKit
import UIKit
import UniCore

/// 眼下的工具。
enum ReaderTool: Equatable {
    /// 看：手指滚动 / 缩放，长按选字，点高亮 / 图钉。
    case read
    /// 写。
    case write
    /// 擦。
    case erase
}

/// 触摸：滚动与缩放归滚动视图；写 / 擦归 `InkGestureRecognizer`；看的时候长按选字、轻点。
/// 落库、撤销、同步都不在这里：改会话（`session.strokes` / `highlights` …），`DocTabModel` 的订阅会落库（和 Mac 同一条路）。
extension ReaderView: UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {

    func installGestures() {
        inkGesture.onBegin = { [weak self] t in self.map { $0.beginStroke($0.samples(t)) } ?? false }
        inkGesture.onMove = { [weak self] t in self.map { $0.moveStroke($0.samples(t)) } }
        inkGesture.onEnd = { [weak self] cancelled in self?.endStroke(cancelled: cancelled) }
        inkGesture.delegate = self
        inkGesture.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(inkGesture)

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: double)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed))
        press.minimumPressDuration = 0.35
        for g in [double, tap, press] as [UIGestureRecognizer] {
            g.name = Self.readGestureName
            g.delegate = self
            scrollView.addGestureRecognizer(g)
        }
        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu
        toolChanged()
    }

    private static let readGestureName = "read"

    /// 工具换了：谁能写、几根手指滚动。
    func toolChanged() {
        let drawing = tool != .read
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue), direct = NSNumber(value: UITouch.TouchType.direct.rawValue)
        inkGesture.isEnabled = drawing
        inkGesture.allowedTouchTypes = fingerDraws ? [pencil, direct] : [pencil]
        // 写的时候笔不许带着页面滚；手指也写的话，滚动要两根手指
        scrollView.panGestureRecognizer.allowedTouchTypes = drawing ? [direct] : [pencil, direct]
        scrollView.panGestureRecognizer.minimumNumberOfTouches = drawing && fingerDraws ? 2 : 1
        if drawing { clearSelection() }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { g.name == Self.readGestureName ? tool == .read : true }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g === inkGesture   // 写字和滚动视图自己的手势互不等待（第二根手指落下时写字那边会作废）
    }

    // MARK: 写 / 擦

    /// 一个采样点（文档坐标 + 压感）。手势只负责把触点换成它，自测也直接喂它（系统不让造 `UITouch`）。
    struct InkSample {
        var at: CGPoint
        var pressure: Double
        var isPencil: Bool
    }

    private func samples(_ touches: [UITouch]) -> [InkSample] {
        touches.map { InkSample(at: $0.preciseLocation(in: docView), pressure: Self.pressure($0), isPencil: $0.type == .pencil) }
    }

    /// 采样点 → 某页内的归一化点 + 压感。[page] 给了就按那页算（一笔写出页外时仍归起笔那页，夹在页边）。
    private func inkPoint(_ t: InkSample, page: Int?) -> (page: Int, point: InkPoint)? {
        let p = t.at
        let x = session.canvasMode ? CanvasMargin.xRange(margin: canvasMargin) : 0...1
        if let page {
            let f = pageFrame(page)
            guard f.width > 0, f.height > 0 else { return nil }
            let nx = min(max(Double((p.x - f.minX) / f.width), x.lowerBound), x.upperBound)
            let ny = min(max(Double((p.y - f.minY) / f.height), 0), 1)
            return (page, InkPoint(nx, ny, t.pressure))
        }
        guard let n = pageNorm(atDoc: p, xRange: x) else { return nil }
        return (n.page, InkPoint(Double(n.nx), Double(n.ny), t.pressure))
    }

    /// 压感 0~1。Apple Pencil 正常写字的力度大约只有满量程的四分之一，直接按比例用线会很细，用幂次抬起来；
    /// 手指没有压感，给个固定值。指数是估的，等有 iPad 时按手感调（`MANUAL-CHECKS.md`）。
    static func pressure(_ t: UITouch) -> Double {
        guard t.type == .pencil, t.maximumPossibleForce > 0 else { return 0.5 }
        return min(1, max(0.02, pow(Double(t.force / t.maximumPossibleForce), 0.6)))
    }

    func beginStroke(_ touches: [InkSample]) -> Bool {
        guard didSetup, tool != .read, let first = touches.first, let a = inkPoint(first, page: nil) else { return false }
        // 笔写着的时候手掌蹭到屏幕不许滚动
        if first.isPencil { scrollView.panGestureRecognizer.isEnabled = false }
        let pts = touches.compactMap { inkPoint($0, page: a.page)?.point }
        if tool == .erase {
            erase(pts, page: a.page)
        } else {
            session.liveStroke = InkStroke(page: a.page, color: pen.color, width: pen.width, type: pen.type, points: pts,
                                           layerId: session.activeLayerID ?? InkLayer.defaultID)
        }
        return true
    }

    func moveStroke(_ touches: [InkSample]) {
        if tool == .erase {
            for t in touches { if let p = inkPoint(t, page: nil) { erase([p.point], page: p.page) } }
        } else if var st = session.liveStroke {
            var pts = touches.compactMap { inkPoint($0, page: st.page)?.point }
            if let last = st.points.last { pts.removeAll { $0.x == last.x && $0.y == last.y } }
            guard !pts.isEmpty else { return }
            st.points.append(contentsOf: pts)
            session.liveStroke = st
        }
    }

    /// 收笔。作废（第二根手指落下 / 系统打断）的手指笔画丢掉。
    func endStroke(cancelled: Bool) {
        if !scrollView.panGestureRecognizer.isEnabled { scrollView.panGestureRecognizer.isEnabled = true }
        if let st = session.liveStroke {
            if !cancelled {
                session.strokes.append(st)
                session.inkUndo.recordAdded(label: "Draw", kind: .draw, strokes: [st])
            }
            session.liveStroke = nil
        }
        session.inkUndo.seal()   // 一次拖动里的擦除并成一步撤销
    }

    /// 橡皮半径（页宽归一化）：同 Mac 默认 0.02，手机上至少 10 个屏幕点，不然手指盖住都看不见。
    private var eraserRadius: Double { max(0.02, Double(10 / max(1, pageW))) }

    private func erase(_ pts: [InkPoint], page: Int) {
        session.inkEnsureLoaded?(page)   // 笔迹按页装载：这一页还没在内存里就先补读
        let before = session.strokes, vis = session.visibleLayerIDs
        let at = pts.map { InkPoint($0.x, $0.y, Float(page)) }   // 擦除点的第三个数是页号（`InkEdit.erase`）
        guard let out = InkEdit.erase(before, points: at, radius: eraserRadius, wholeStroke: false,
                                      include: { $0.page == page && vis.contains($0.layerId) }) else { return }
        session.strokes = out
        session.inkUndo.record(label: "Erase", kind: .erase, strokesBefore: before, strokesAfter: out)
    }

    // MARK: 看：双击、轻点、长按选字

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) { toggleZoom(at: g.location(in: docView)) }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: docView)
        if let h = highlightHit(atDoc: p)?.highlight {
            clearSelection()
            present(menu: .highlight(h.id), at: g.location(in: self))
        } else if selection != nil {
            clearSelection()
        } else {
            onTap()
        }
    }

    /// 长按选中一个词，不松手接着拖就从那里连着选过去；松手弹菜单。
    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: docView)
        switch g.state {
        case .began:
            pickWord(atDoc: p)
            if selection != nil { UISelectionFeedbackGenerator().selectionChanged() }
        case .changed:
            extendSelection(toDoc: p)
        case .ended:
            selectedWord = nil
            present(menu: selection == nil ? .page : .selection, at: g.location(in: self))
        default:
            selectedWord = nil
        }
    }

    func pickWord(atDoc p: CGPoint) {
        clearSelection()
        selectWord(atDoc: p)
        selectedWord = selection.flatMap { s in s.rects.first.flatMap { page, rects in rects.first.map { (page, $0) } } }
    }

    /// 从长按选中的那个词拖到 `p`：往后拖从词头选起，往前拖从词尾选起；还在这个词上就不变。
    func extendSelection(toDoc p: CGPoint) {
        guard let w = selectedWord, let f = pageNorm(atDoc: p) else { return }
        if f.page == w.page, w.rect.insetBy(dx: -0.005, dy: -0.005).contains(CGPoint(x: f.nx, y: f.ny)) { return }
        let sameLine = f.page == w.page && f.ny >= w.rect.minY && f.ny <= w.rect.maxY
        let forward = f.page != w.page ? f.page > w.page : sameLine ? f.nx > w.rect.midX : f.ny > w.rect.midY
        let inset = min(w.rect.width * 0.1, 0.002)   // 往词里收一点，免得落到隔壁的空格上
        flowSelect(anchor: (w.page, forward ? w.rect.minX + inset : w.rect.maxX - inset, w.rect.midY), focusDoc: p)
    }

    // MARK: 菜单

    enum MenuTarget: Equatable { case selection, page, highlight(UUID) }

    private func present(menu: MenuTarget, at p: CGPoint) {
        let id: String
        switch menu {
        case .selection: id = "selection"
        case .page: id = "page"
        case .highlight(let h): id = h.uuidString
        }
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: id as NSString, sourcePoint: p))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let id = configuration.identifier as? String ?? ""
        let docPoint = docView.convert(configuration.sourcePoint, from: self)
        if let hid = UUID(uuidString: id) { return highlightMenu(hid) }
        if id == "page" {
            return UIMenu(children: [
                UIAction(title: L("Add Note Here")) { [weak self] _ in self?.addNote(atDoc: docPoint) },
            ])
        }
        return UIMenu(children: [
            UIAction(title: L("Copy")) { [weak self] _ in
                UIPasteboard.general.string = self?.selection?.text
                self?.clearSelection()
            },
            UIMenu(title: L("Highlight"), children: Highlight.palette.map { item in
                UIAction(title: L(item.name), image: Self.swatch(item.color)) { [weak self] _ in self?.highlightSelection(item.color) }
            }),
            UIAction(title: L("Add Note")) { [weak self] _ in self?.addNoteToSelection() },
        ])
    }

    private func highlightMenu(_ id: UUID) -> UIMenu? {
        guard let h = session.highlights.first(where: { $0.id == id }) else { return nil }
        return UIMenu(children: [
            UIMenu(title: L("Color"), children: Highlight.palette.map { item in
                UIAction(title: L(item.name), image: Self.swatch(item.color),
                         state: item.color == h.color ? .on : .off) { [weak self] _ in
                    self?.session.recolorHighlight(id, color: item.color)
                }
            }),
            UIAction(title: L("Copy")) { _ in UIPasteboard.general.string = h.quote },
            UIAction(title: L("Add Note")) { [weak self] _ in
                self?.onAddNote(PendingNote(page: h.page, anchor: h.anchor, rects: h.rects, quote: h.quote,
                                            color: h.color, style: h.style, replacesHighlight: h.id))
            },
            UIAction(title: L("Delete"), attributes: .destructive) { [weak self] _ in self?.session.deleteHighlight(id) },
        ])
    }

    static func swatch(_ c: InkColor) -> UIImage? {
        UIImage(systemName: "circle.fill")?.withTintColor(c.nsColor.withAlphaComponent(1), renderingMode: .alwaysOriginal)
    }

    /// 选区铺高亮：跨页的每页一条（同 Mac）。
    func highlightSelection(_ color: InkColor) {
        guard let sel = selection, !sel.text.isEmpty else { return }
        session.addHighlights(sel.rects.keys.sorted().compactMap { page in
            guard let rects = sel.rects[page], !rects.isEmpty else { return nil }
            return Highlight(page: page, anchor: rects.reduce(.null) { $0.union($1) }, quote: sel.text, rects: rects, color: color)
        })
        clearSelection()
    }

    private func addNoteToSelection() {
        guard let sel = selection, !sel.text.isEmpty, let page = sel.rects.keys.min() else { return }
        let rects = sel.rects[page] ?? [], box = rects.reduce(CGRect.null) { $0.union($1) }
        onAddNote(PendingNote(page: page, anchor: box.isNull ? .zero : box, rects: rects, quote: sel.text))
        clearSelection()
    }

    private func addNote(atDoc p: CGPoint) {
        guard let n = pageNorm(atDoc: p) else { return }
        onAddNote(PendingNote(page: n.page, anchor: CGRect(x: n.nx, y: n.ny, width: 0, height: 0), rects: [], quote: ""))
    }
}
