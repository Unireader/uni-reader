import UIKit
import UniCore

/// 选一个笔记目录：挪笔记、挪目录时用。按层级缩进列出这个笔记源里的目录，右上角新建一个（长按某一行 = 建在它里面）。
@MainActor
final class NoteFolderPicker: UITableViewController {
    private struct Row { let path: String, name: String, depth: Int }
    private let workspace: WorkspaceManager
    private let source: String
    private let current: String
    /// 正在挪的那个目录：它自己和它里面的不能选。
    private let moving: String?
    private let done: (String) -> Void
    private var rows: [Row] = []

    init(workspace: WorkspaceManager, source: String, current: String, moving: String? = nil, done: @escaping (String) -> Void) {
        self.workspace = workspace
        self.source = source
        self.current = current
        self.moving = moving
        self.done = done
        super.init(style: .insetGrouped)
        title = L("Move to Folder")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func present(from vc: UIViewController) {
        let nav = UINavigationController(rootViewController: self)
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        vc.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("New Folder"), image: UIImage(systemName: "folder.badge.plus"), primaryAction: UIAction { [weak self] _ in self?.askNew(in: "") })
        rows = Self.list(workspace, source: source, moving: moving)
    }

    /// 只放图片的目录（附件）不列。
    private static func list(_ ws: WorkspaceManager, source: String, moving: String?) -> [Row] {
        guard let root = ws.noteTrees.first(where: { $0.source.id == source })?.root else { return [Row(path: "", name: L("Notes"), depth: 0)] }
        var out = [Row(path: "", name: ws.noteSource(id: source).map { $0.kind == .reference ? $0.name : L("Notes") } ?? L("Notes"), depth: 0)]
        func picturesOnly(_ f: NoteFolder) -> Bool { f.noteCount == 0 && (!f.images.isEmpty || f.folders.contains(where: picturesOnly)) }
        func walk(_ f: NoteFolder, _ depth: Int) {
            for d in f.folders where d.path != moving && !picturesOnly(d) {
                out.append(Row(path: d.path, name: d.name, depth: depth))
                walk(d, depth + 1)
            }
        }
        walk(root, 1)
        return out
    }

    var paths: [String] { rows.map(\.path) }

    func choose(_ path: String) {
        let done = done
        dismiss(animated: true) { done(path) }
    }

    /// 建好就直接挪进去。
    private func askNew(in parent: String) {
        Alerts.ask(L("New Folder"), placeholder: L("Folder name"), ok: L("Create"), in: self) { [weak self] name in
            guard let self, !name.isEmpty else { return }
            do { self.choose(try self.workspace.createNoteFolder(named: name, in: self.source, parent: parent)) } catch { Alerts.report(error, in: self) }
        }
    }

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { rows.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip), r = rows[ip.row], here = r.path == current
        var c = UIListContentConfiguration.cell()
        c.text = r.name
        c.image = UIImage(systemName: r.path.isEmpty ? "tray.full" : "folder")
        cell.contentConfiguration = c
        cell.indentationLevel = r.depth
        cell.indentationWidth = 20
        cell.accessoryType = here ? .checkmark : .none
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        if rows[ip.row].path == current { dismiss(animated: true) } else { choose(rows[ip.row].path) }
    }

    override func tableView(_ t: UITableView, contextMenuConfigurationForRowAt ip: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let path = rows[ip.row].path
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [UIAction(title: L("New Folder Here…"), image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in self?.askNew(in: path) }])
        })
    }
}
