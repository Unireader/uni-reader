import Combine
import UIKit
import UniCore

/// 图层：点一行设为当前作画图层，右边的眼睛显示 / 隐藏，按住拖动排序，长按改名 / 改色 / 删除，左滑删除。
/// 数据操作和 Mac 同一份（`DocSession+Layers`）。
@MainActor
final class LayersViewController: UITableViewController, UITableViewDragDelegate {
    private let session: DocSession
    private var layers: [InkLayer] = []
    private var bag = Set<AnyCancellable>()

    init(session: DocSession) {
        self.session = session
        super.init(style: .insetGrouped)
        title = L("Layers")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        tableView.dragInteractionEnabled = true
        tableView.dragDelegate = self
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L("New Layer"), image: UIImage(systemName: "plus"),
                                                           primaryAction: UIAction { [weak self] _ in self?.session.addInkLayer() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        session.$inkLayers.map { _ in }.merge(with: session.$activeLayerID.map { _ in })
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.reload() }.store(in: &bag)
    }

    private func reload() {
        layers = session.inkLayers
        tableView.reloadData()
    }

    // MARK: 表格

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { layers.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip), l = layers[ip.row]
        var c = cell.defaultContentConfiguration()
        c.text = l.name
        c.image = Self.swatch(l.nsColor)
        cell.contentConfiguration = c
        var bg = UIBackgroundConfiguration.listCell()
        if l.id == session.activeLayerID {
            bg.backgroundColorTransformer = UIConfigurationColorTransformer { _ in UIColor.tintColor.withAlphaComponent(0.18) }
            cell.accessibilityTraits.insert(.selected)
        } else {
            cell.accessibilityTraits.remove(.selected)
        }
        cell.backgroundConfiguration = bg
        let eye = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: l.visible ? "eye" : "eye.slash")) { [weak self] _ in
            self?.session.toggleInkLayer(l.id)
        })
        eye.tintColor = .label
        eye.accessibilityLabel = l.visible ? L("Hide Layer") : L("Show Layer")
        eye.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        cell.accessoryView = eye
        return cell
    }

    private static func swatch(_ c: UIColor) -> UIImage? {
        UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))?
            .withTintColor(c, renderingMode: .alwaysOriginal)
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        session.activeLayerID = layers[ip.row].id
    }

    // MARK: 改名 / 改色 / 删除

    override func tableView(_ t: UITableView, contextMenuConfigurationForRowAt ip: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let l = layers[ip.row]
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            let colors = UIMenu(title: L("Color"), image: UIImage(systemName: "paintpalette"), options: .displayAsPalette,
                                children: NoteType.palette.map { p in
                UIAction(image: UIImage(systemName: "circle.fill")?.withTintColor(UIColor(red: p.r / 255, green: p.g / 255, blue: p.b / 255, alpha: 1), renderingMode: .alwaysOriginal),
                         state: p.key == l.colorKey ? .on : .off) { [weak self] _ in
                    self?.session.updateInkLayer(l.id, name: l.name, colorKey: p.key)
                }
            })
            let delete = UIAction(title: L("Delete"), image: UIImage(systemName: "trash"),
                                  attributes: self.layers.count > 1 ? .destructive : .disabled) { [weak self] _ in self?.confirmDelete(l) }
            return UIMenu(children: [
                UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in self?.rename(l) },
                colors, delete,
            ])
        })
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard layers.count > 1 else { return nil }
        let l = layers[ip.row]
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in
            self?.confirmDelete(l)
            done(false)
        }])
    }

    private func rename(_ l: InkLayer) {
        Alerts.ask(L("Rename Layer"), text: l.name, placeholder: L("Layer Name"), ok: L("Save"), in: self) { [weak self] name in
            guard let self, let now = self.session.inkLayers.first(where: { $0.id == l.id }) else { return }
            self.session.updateInkLayer(l.id, name: name, colorKey: now.colorKey)
        }
    }

    /// 笔数问库（内存里只有附近几页）。
    private func confirmDelete(_ l: InkLayer) {
        let n = session.inkStrokeCount(layerId: l.id)
        Alerts.confirm(String(format: L("Delete layer “%@”?"), l.name),
                       message: n > 0 ? String(format: L("%d stroke(s) on this layer will be deleted too."), n) : nil,
                       ok: L("Delete"), in: self) { [weak self] in
            do { try self?.session.removeInkLayer(l) } catch { Alerts.report(error, in: self) }
        }
    }

    // MARK: 拖动排序（只在本表内）

    func tableView(_ t: UITableView, itemsForBeginning s: UIDragSession, at ip: IndexPath) -> [UIDragItem] {
        s.localContext = t
        return [UIDragItem(itemProvider: NSItemProvider())]
    }

    override func tableView(_ t: UITableView, moveRowAt from: IndexPath, to: IndexPath) {
        layers.insert(layers.remove(at: from.row), at: to.row)
        // 系统给的是挪完之后的位置；`moveInkLayer` 要的是挪之前的空位
        session.moveInkLayer(from: from.row, toOffset: to.row > from.row ? to.row + 1 : to.row)
    }
}
