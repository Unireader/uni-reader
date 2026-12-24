import UIKit
import UniCore

/// 能写字的一块地方：书页（`ReaderView`）或草稿纸（`ScratchPadView`）。
@MainActor
protocol InkSurface: AnyObject {
    var tool: ReaderTool { get set }
    var pen: PenPreset { get set }
    var fingerDraws: Bool { get set }
    func undoStep(redo: Bool)
}

/// 写字时底部的工具条：笔、橡皮、框选、图层、撤销 / 重做。系统工具条，观感由系统给。书页与草稿纸共用。
/// 已经选中的笔 / 橡皮再点一下 = 调它（窄屏的笔收在菜单里，调整也在菜单里）。
@MainActor
final class InkToolbar {
    private unowned let host: UIViewController
    private let session: DocSession
    /// 图层只有书页有。
    private let layers: Bool
    /// 按钮要重画（换了笔、换了工具、改了颜色）。
    private let changed: () -> Void
    private(set) var pens = PenPresets.load()
    private(set) var penIndex = 0
    weak var surface: InkSurface? { didSet { surface?.pen = pens[penIndex]; surface?.fingerDraws = InkPrefs.fingerDraws } }

    init(host: UIViewController, session: DocSession, layers: Bool, changed: @escaping () -> Void) {
        self.host = host
        self.session = session
        self.layers = layers
        self.changed = changed
        reloadPens()
    }

    /// 笔可能在另一处改过（草稿纸 ↔ 书页）：露面时重读。
    func reloadPens() {
        pens = PenPresets.load()
        penIndex = min(max(0, InkPrefs.penIndex), pens.count - 1)
        surface?.pen = pens[penIndex]
    }

    func setTool(_ t: ReaderTool) { surface?.tool = t }   // 工具条跟着 `onToolChange` 重画

    func items() -> [UIBarButtonItem] {
        guard let surface else { return [] }
        var items = penItems(surface)
        let eraser = toolItem(L("Eraser"), "eraser", on: surface.tool == .erase) { [weak self] item in
            guard let self else { return }
            if self.surface?.tool == .erase { self.presentTool(EraserEditorViewController(), from: item) } else { self.setTool(.erase) }
        }
        let lasso = toolItem(L("Lasso Select"), "lasso", on: surface.tool == .lasso) { [weak self] _ in self?.setTool(.lasso) }
        items += [eraser, lasso, .flexibleSpace()]
        if layers {
            items.append(toolItem(L("Layers"), "square.3.layers.3d", on: false) { [weak self] item in
            guard let self else { return }
            self.presentTool(LayersViewController(session: self.session), from: item)
            })
        }
        if !isNarrow {
            items.append(toolItem(L("Draw with Finger"), "hand.draw", on: surface.fingerDraws) { [weak self] _ in self?.toggleFinger() })
        }
        items.append(.flexibleSpace())
        for (redo, name, symbol) in [(false, "Undo", "arrow.uturn.backward"), (true, "Redo", "arrow.uturn.forward")] {
            items.append(toolItem(L(name), symbol, on: false) { [weak self] _ in self?.surface?.undoStep(redo: redo) })
        }
        return items
    }

    private var isNarrow: Bool { host.traitCollection.horizontalSizeClass == .compact }

    private func toolItem(_ title: String, _ symbol: String, on: Bool, action: @escaping (UIBarButtonItem?) -> Void) -> UIBarButtonItem {
        let b = UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) {
            action($0.sender as? UIBarButtonItem)
        })
        b.isSelected = on
        return b
    }

    /// 笔的图标，同 Mac 笔架：白底上铺墨色的圆，中间是笔形（按墨色深浅选黑 / 白）——深色界面上黑笔也看得见。
    static func image(_ p: PenPreset) -> UIImage {
        let side: CGFloat = 26, box = CGRect(x: 0, y: 0, width: side, height: side), c = p.color
        let light = (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) / 255 * c.a + (1 - c.a) > 0.62
        return UIGraphicsImageRenderer(bounds: box).image { _ in
            for fill in [UIColor.white, c.nsColor] { fill.setFill(); UIBezierPath(ovalIn: box).fill() }
            let glyph = UIImage(systemName: p.type.systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))?
                .withTintColor(light ? .black : .white, renderingMode: .alwaysOriginal)
            if let glyph { glyph.draw(at: CGPoint(x: (side - glyph.size.width) / 2, y: (side - glyph.size.height) / 2)) }
        }.withRenderingMode(.alwaysOriginal)
    }

    private func penItems(_ surface: InkSurface) -> [UIBarButtonItem] {
        let writing = surface.tool == .write
        guard isNarrow else {
            return pens.enumerated().map { i, p in
                let b = UIBarButtonItem(title: p.type.label, image: Self.image(p), primaryAction: UIAction(title: p.type.label, image: Self.image(p)) { [weak self] a in
                    guard let self else { return }
                    if self.surface?.tool == .write, self.penIndex == i { self.editPen(from: a.sender as? UIBarButtonItem) } else { self.pick(pen: i) }
                })
                b.isSelected = writing && i == penIndex
                return b
            }
        }
        // 窄屏放不下几支笔：收进一个菜单
        guard pens.indices.contains(penIndex) else { return [] }
        let picks = pens.enumerated().map { i, p in
            UIAction(title: p.type.label, image: Self.image(p), state: i == penIndex ? .on : .off) { [weak self] _ in self?.pick(pen: i) }
        }
        let more = [
            UIAction(title: L("Edit Pen…"), image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in self?.editPen(from: nil) },
            UIAction(title: L("Add Pen"), image: UIImage(systemName: "plus")) { [weak self] _ in self?.addPen() },
            UIAction(title: L("Draw with Finger"), image: UIImage(systemName: "hand.draw"), state: surface.fingerDraws ? .on : .off) { [weak self] _ in self?.toggleFinger() },
        ]
        let b = UIBarButtonItem(title: L("Pen"), image: Self.image(pens[penIndex]),
                                menu: UIMenu(children: [UIMenu(options: .displayInline, children: picks), UIMenu(options: .displayInline, children: more)]))
        b.isSelected = writing
        return [b]
    }

    func pick(pen i: Int) {
        guard pens.indices.contains(i) else { return }
        penIndex = i
        InkPrefs.penIndex = i
        surface?.pen = pens[i]
        setTool(.write)
        changed()
    }

    func toggleFinger() {
        guard let surface else { return }
        surface.fingerDraws.toggle()
        InkPrefs.fingerDraws = surface.fingerDraws
        changed()
    }

    func editPen(from item: UIBarButtonItem?) {
        guard pens.indices.contains(penIndex) else { return }
        let id = pens[penIndex].id
        presentTool(PenEditorViewController(pen: pens[penIndex], onChange: { [weak self] p in
            guard let self, let i = self.pens.firstIndex(where: { $0.id == id }) else { return }
            self.pens[i] = p
            PenPresets.save(self.pens)
            if i == self.penIndex { self.surface?.pen = p }
            self.changed()
        }, onDelete: pens.count > 1 ? { [weak self] in
            guard let self, let i = self.pens.firstIndex(where: { $0.id == id }) else { return }
            self.pens.remove(at: i)
            PenPresets.save(self.pens)
            self.pick(pen: min(self.penIndex, self.pens.count - 1))
        } : nil), from: item)
    }

    /// 新笔照眼下这支复制一份，接着就调它。
    private func addPen() {
        guard pens.indices.contains(penIndex) else { return }
        var p = pens[penIndex]
        p.id = UUID()
        pens.append(p)
        PenPresets.save(pens)
        pick(pen: pens.count - 1)
        editPen(from: nil)
    }

    /// iPad 上从按钮弹气泡；手机（或说不出从哪个按钮弹）用底部面板，留着上半屏看效果。
    func presentTool(_ vc: UIViewController, from item: UIBarButtonItem?) {
        let nav = UINavigationController(rootViewController: vc)
        if let item, !isNarrow {
            nav.modalPresentationStyle = .popover
            nav.popoverPresentationController?.sourceItem = item
        } else {
            nav.modalPresentationStyle = .pageSheet
            nav.sheetPresentationController?.detents = [.medium()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
        }
        host.present(nav, animated: true)
    }
}
