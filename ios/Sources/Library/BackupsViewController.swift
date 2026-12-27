import UIKit
import UniCore

/// 工作区的备份（`docs/BACKUP-PLAN.md §3.5`）：资料库的快照，自动做的和手动做的都在这里。立即备份、还原、导出、删除。
/// 快照怎么做、留几份、还原怎么换文件都在共用的 `BackupService`。
@MainActor
final class BackupsViewController: UITableViewController {
    private let workspace: WorkspaceManager
    /// 还原这一份（要先关掉开着的书、换完再重开工作区，由 `WorkspaceSplitController` 做）。
    private let restore: (BackupService.Item) -> Void
    private(set) var items: [BackupService.Item] = []
    private var running = false

    init(workspace: WorkspaceManager, restore: @escaping (BackupService.Item) -> Void) {
        self.workspace = workspace
        self.restore = restore
        super.init(style: .insetGrouped)
        title = L("Backups")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("Back Up Now"), primaryAction: UIAction { [weak self] _ in self?.backUp() })
        reload()
    }

    private func reload() {
        items = workspace.folder.map { BackupService.items(in: $0) } ?? []
        navigationItem.rightBarButtonItem?.isEnabled = !running
        navigationItem.subtitle = running ? L("Backing up…") : nil
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "clock.arrow.circlepath")
        c.text = L("No backups yet.")
        contentUnavailableConfiguration = items.isEmpty ? c : nil
        tableView.reloadData()
    }

    func backUp() {
        running = true
        reload()
        // 界面上还没落库的先写下去，这份快照才是眼下的样子
        for s in workspace.readers.all { s.settle() }
        BackupService.shared.runInBackground(workspace, force: true) { [weak self] out in
            guard let self else { return }
            self.running = false
            self.reload()
            if case .failed(let e) = out { Alerts.report(e, in: self) }
        }
    }

    private func when(_ i: BackupService.Item) -> String { i.date.formatted(date: .abbreviated, time: .shortened) }

    private func askRestore(_ i: BackupService.Item) {
        Alerts.confirm(String(format: L("Restore the library to %@?"), when(i)),
                       message: L("Everything written since then goes back to how it was. The current library is kept as a restore point."),
                       ok: L("Restore"), in: self) { [weak self] in
            guard let self else { return }
            let restore = self.restore
            self.dismiss(animated: true) { restore(i) }
        }
    }

    private func askDelete(_ i: BackupService.Item) {
        Alerts.confirm(String(format: L("Delete the backup from %@?"), when(i)), message: L("This cannot be undone."), ok: L("Delete"), in: self) { [weak self] in
            do { try FileManager.default.removeItem(at: i.url) } catch { Alerts.report(error, in: self) }
            self?.reload()
        }
    }

    private func export(_ i: BackupService.Item, from cell: UIView) {
        let vc = UIActivityViewController(activityItems: [i.url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = cell
        present(vc, animated: true)
    }

    // MARK: 表格

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { items.count }

    override func tableView(_ t: UITableView, titleForFooterInSection s: Int) -> String? {
        items.isEmpty ? nil : L("Backups hold annotations, handwriting, exercises and schedules, not PDF or Markdown files.")
    }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip), i = items[ip.row]
        var c = UIListContentConfiguration.subtitleCell()
        c.text = when(i)
        c.secondaryText = [ByteCountFormatter.string(fromByteCount: i.bytes, countStyle: .file), i.isRestorePoint ? L("Restore point") : nil].compactMap { $0 }.joined(separator: " · ")
        c.secondaryTextProperties.color = .label
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        let i = items[ip.row], cell = t.cellForRow(at: ip) ?? t
        let a = UIAlertController(title: when(i), message: nil, preferredStyle: .actionSheet)
        // 服务器工作区以服务器上的为准：退回旧的，下次同步又被盖回来
        if !workspace.isServerWorkspace { a.addAction(UIAlertAction(title: L("Restore…"), style: .default) { [weak self] _ in self?.askRestore(i) }) }
        a.addAction(UIAlertAction(title: L("Export…"), style: .default) { [weak self] _ in self?.export(i, from: cell) })
        a.addAction(UIAlertAction(title: L("Delete"), style: .destructive) { [weak self] _ in self?.askDelete(i) })
        a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        a.popoverPresentationController?.sourceView = cell
        present(a, animated: true)
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        let i = items[ip.row]
        let c = UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in self?.askDelete(i); done(false) }])
        c.performsFirstActionWithFullSwipe = false
        return c
    }
}
