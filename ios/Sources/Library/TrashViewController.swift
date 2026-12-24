import UIKit
import UniCore

/// 最近删除（`docs/BACKUP-PLAN.md §2.7`）：放回、彻底删除、清空、留多久。上面是工作区回收站里的（书、批注、画板、习题、日程、网页……），
/// 下面是删掉的 Markdown 笔记（它们是文件，另放一处，见 `NoteTrash`）。
@MainActor
final class TrashViewController: UITableViewController {
    private let workspace: WorkspaceManager
    private(set) var entries: [Trash.Entry] = []
    private(set) var notes: [WorkspaceManager.TrashedNote] = []

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
        super.init(style: .insetGrouped)
        title = L("Recently Deleted")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"),
                                                            menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.menu() ?? []) }]))
        reload()
    }

    func reload() {
        entries = workspace.trashEntries
        notes = workspace.trashedNotes()
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "trash")
        c.text = L("Nothing has been deleted recently.")
        contentUnavailableConfiguration = entries.isEmpty && notes.isEmpty ? c : nil
        tableView.reloadData()
    }

    private func menu() -> [UIMenuElement] {
        let keep = WorkspaceManager.trashRetention, n = entries.count + notes.count
        return [
            UIMenu(options: .displayInline, children: Trash.Retention.allCases.map { r in
                UIAction(title: r.title, state: r == keep ? .on : .off) { _ in WorkspaceManager.trashRetention = r }
            }),
            UIAction(title: L("Delete All"), image: UIImage(systemName: "trash"), attributes: n == 0 ? .disabled : .destructive) { [weak self] _ in
                Alerts.confirm(String(format: L("Delete all %d items permanently?"), n), message: L("This cannot be undone."), ok: L("Delete All"), in: self) {
                    guard let self else { return }
                    self.workspace.emptyTrash()
                    for x in self.notes { try? FileManager.default.removeItem(at: x.url) }
                    self.reload()
                }
            },
        ]
    }

    private func perform(_ f: () throws -> Void) {
        do { try f() } catch { Alerts.report(error, in: self) }
        reload()
    }

    func putBack(at ip: IndexPath) {
        if ip.section == 0 { let e = entries[ip.row]; perform { try workspace.restoreFromTrash(e) } } else { let n = notes[ip.row]; perform { try workspace.restore(n) } }
    }

    private func askPurge(at ip: IndexPath) {
        let name = ip.section == 0 ? entries[ip.row].manifest.title : notes[ip.row].title
        let e = ip.section == 0 ? entries[ip.row] : nil, n = ip.section == 1 ? notes[ip.row] : nil
        Alerts.confirm(String(format: L("Delete “%@” permanently?"), name), message: L("This cannot be undone."), ok: L("Delete Permanently"), in: self) { [weak self] in
            self?.perform {
                if let e { try self?.workspace.purgeTrash(e) }
                if let n { try FileManager.default.removeItem(at: n.url) }
            }
        }
    }

    // MARK: 表格

    override func numberOfSections(in t: UITableView) -> Int { 2 }
    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { s == 0 ? entries.count : notes.count }
    override func tableView(_ t: UITableView, titleForHeaderInSection s: Int) -> String? { s == 1 && !notes.isEmpty ? L("Notes") : nil }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        var c = UIListContentConfiguration.subtitleCell()
        func when(_ d: Date) -> String { d == .distantPast ? "—" : d.formatted(date: .abbreviated, time: .shortened) }
        if ip.section == 0 {
            let e = entries[ip.row]
            c.text = e.listTitle
            c.secondaryText = [e.manifest.kind.title, when(e.deletedAt)].joined(separator: " · ")
        } else {
            c.text = notes[ip.row].title
            c.secondaryText = when(notes[ip.row].deletedAt)
        }
        c.textProperties.numberOfLines = 2
        c.secondaryTextProperties.color = .label
        cell.contentConfiguration = c
        return cell
    }

    /// 里面有什么、放回去会不会并进现有的书，点开再说。
    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        let a = UIAlertController(title: ip.section == 0 ? entries[ip.row].listTitle : notes[ip.row].title,
                                  message: ip.section == 0 ? workspace.trashDetail(entries[ip.row]) : nil, preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: L("Put Back"), style: .default) { [weak self] _ in self?.putBack(at: ip) })
        a.addAction(UIAlertAction(title: L("Delete Permanently"), style: .destructive) { [weak self] _ in self?.askPurge(at: ip) })
        a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        a.popoverPresentationController?.sourceView = t.cellForRow(at: ip) ?? t
        present(a, animated: true)
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        let c = UISwipeActionsConfiguration(actions: [
            UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in self?.askPurge(at: ip); done(false) },
            UIContextualAction(style: .normal, title: L("Put Back")) { [weak self] _, _, done in self?.putBack(at: ip); done(true) },
        ])
        c.performsFirstActionWithFullSwipe = false
        return c
    }
}
